// Server per le partite sulla stessa rete: stessa lingua del programma per Windows (pc/Rete.cs).
// Inoltra i messaggi fra i giocatori e non salva niente. La porta 47811 è aperta solo mentre c'è una partita o un telecomando.
import CryptoKit
import Foundation
import Network

final class Stanza {
    let pin: String
    let tel: Bool
    var prossimo = 1
    var giocatori: [Giocatore] = []
    init(pin: String, tel: Bool) {
        self.pin = pin
        self.tel = tel
    }
}

final class Giocatore {
    let c: NWConnection
    let locale: Bool
    var id = 0
    var capo = false
    var stanza: Stanza?
    var dati: [UInt8] = []
    var ws = false
    var ctl = false
    var risposto = false
    var chiuso = false
    var inCoda = 0
    var messaggi = 0
    var secondo = Date()
    var ultimo = Date()
    init(_ c: NWConnection, _ locale: Bool) {
        self.c = c
        self.locale = locale
    }
}

/// Tutto lo stato è usato solo dentro `coda`, quindi non servono lucchetti.
final class Rete {
    static let sola = Rete()
    static let porta: UInt16 = 47811
    let token: String = (0..<16).map { _ in String(format: "%02x", Int(UInt8.random(in: 0...255))) }.joined()

    private let coda = DispatchQueue(label: "aeriva.rete")
    private var ascoltoLocale: NWListener?
    private var lan: NWListener?
    private var portaLocale: UInt16?
    private var stanze: [Stanza] = []
    private var collegati: [ObjectIdentifier: Giocatore] = [:]
    private var errori = 0
    private var finestra = Date()
    private var orologio: DispatchSourceTimer?

    private func parametri() -> NWParameters {
        let t = NWProtocolTCP.Options()
        t.noDelay = true
        let p = NWParameters(tls: nil, tcp: t)
        p.allowLocalEndpointReuse = true
        return p
    }

    // MARK: ascolto

    /// Porta interna, raggiungibile solo da questo dispositivo e solo con il token.
    func avvia(_ pronta: @escaping (UInt16?) -> Void) {
        coda.async {
            let t = DispatchSource.makeTimerSource(queue: self.coda)
            t.schedule(deadline: .now() + 5, repeating: 5)
            t.setEventHandler { [weak self] in self?.controlla() }
            t.resume()
            self.orologio = t
            self.apriLocale(.any, pronta)
        }
    }

    private func apriLocale(_ porta: NWEndpoint.Port, _ pronta: ((UInt16?) -> Void)?) {
        let p = parametri()
        p.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: porta)
        guard let l = try? NWListener(using: p) else {
            DispatchQueue.main.async { pronta?(nil) }
            return
        }
        ascoltoLocale = l
        var detto = false
        l.newConnectionHandler = { [weak self] c in self?.nuovo(c, true) }
        l.stateUpdateHandler = { [weak self] s in
            guard let self = self else { return }
            switch s {
            case .ready:
                if detto { return }
                detto = true
                let n = l.port?.rawValue
                self.portaLocale = n
                DispatchQueue.main.async { pronta?(n) }
            case .failed:
                // iOS può chiudere la porta mentre l'app è in secondo piano: la riapre uguale.
                l.cancel()
                if !detto, let pronta = pronta {
                    detto = true
                    DispatchQueue.main.async { pronta(nil) }
                } else if let n = self.portaLocale, let q = NWEndpoint.Port(rawValue: n) {
                    self.coda.asyncAfter(deadline: .now() + 1.5) { self.apriLocale(q, nil) }
                }
            default:
                break
            }
        }
        l.start(queue: coda)
    }

    private func apriLan(_ fatto: @escaping (Bool) -> Void) {
        if lan != nil {
            fatto(true)
            return
        }
        guard let n = NWEndpoint.Port(rawValue: Rete.porta), let l = try? NWListener(using: parametri(), on: n) else {
            fatto(false)
            return
        }
        lan = l
        var detto = false
        l.newConnectionHandler = { [weak self] c in self?.nuovo(c, false) }
        l.stateUpdateHandler = { [weak self] s in
            guard let self = self else { return }
            switch s {
            case .ready:
                if !detto {
                    detto = true
                    fatto(true)
                }
            case .failed:
                l.cancel()
                if self.lan === l { self.lan = nil }
                if !detto {
                    detto = true
                    fatto(false)
                } else {
                    for z in self.stanze { if let g = z.giocatori.first(where: { $0.capo }) { self.chiudi(g) } }
                }
            default:
                break
            }
        }
        l.start(queue: coda)
    }

    private func controlla() {
        let ora = Date()
        for g in Array(collegati.values) where !g.ctl {
            if ora.timeIntervalSince(g.ultimo) > (g.ws ? 20 : g.risposto ? 90 : 15) { chiudi(g) }
        }
    }

    // MARK: collegamenti

    private func nuovo(_ c: NWConnection, _ locale: Bool) {
        if !locale && collegati.values.filter({ !$0.locale }).count >= 40 {
            c.cancel()
            return
        }
        let g = Giocatore(c, locale)
        collegati[ObjectIdentifier(g)] = g
        c.stateUpdateHandler = { [weak self, weak g] s in
            guard let self = self, let g = g else { return }
            switch s {
            case .failed, .cancelled: self.chiudi(g)
            default: break
            }
        }
        c.start(queue: coda)
        leggi(g)
    }

    private func leggi(_ g: Giocatore) {
        g.c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, fine, errore in
            guard let self = self, !g.chiuso else { return }
            if let d = d, !d.isEmpty {
                g.dati.append(contentsOf: [UInt8](d))
                if g.ws { self.messaggi(g) } else if !g.risposto { self.richiesta(g) }
            }
            if fine || errore != nil {
                self.chiudi(g)
                return
            }
            if !g.chiuso { self.leggi(g) }
        }
    }

    private func chiudi(_ g: Giocatore) {
        if g.chiuso { return }
        g.chiuso = true
        esci(g)
        collegati[ObjectIdentifier(g)] = nil
        g.c.cancel()
    }

    // MARK: HTTP

    private func http(_ g: Giocatore, _ stato: String, _ tipo: String, _ corpo: Data) {
        g.risposto = true
        var d = Data("HTTP/1.1 \(stato)\r\nContent-Type: \(tipo)\r\nContent-Length: \(corpo.count)\r\nCache-Control: no-cache\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n".utf8)
        d.append(corpo)
        g.c.send(content: d, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.coda.asyncAfter(deadline: .now() + 5) { self?.chiudi(g) }
        })
    }

    private func pagina(_ nome: String) -> Data? {
        guard let base = Bundle.main.resourceURL?.appendingPathComponent("Web") else { return nil }
        return try? Data(contentsOf: base.appendingPathComponent(nome))
    }

    private func richiesta(_ g: Giocatore) {
        let b = g.dati
        if b.count < 4 { return }
        var fine = -1
        for i in 0...(b.count - 4) where b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10 {
            fine = i
            break
        }
        if fine < 0 {
            if b.count > 8192 { chiudi(g) }
            return
        }
        g.dati = Array(b[(fine + 4)...])
        let righe = String(decoding: b[0..<fine], as: UTF8.self).components(separatedBy: "\r\n")
        let prima = righe[0].components(separatedBy: " ")
        guard prima.count >= 3, prima[0] == "GET" else {
            http(g, "400 Bad Request", "text/plain", Data())
            return
        }
        var campi: [String: String] = [:]
        for r in righe.dropFirst() {
            if let i = r.firstIndex(of: ":") {
                campi[r[..<i].lowercased()] = r[r.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
        }
        let pezzi = prima[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let via = pezzi[0]
        var p: [String: String] = [:]
        if pezzi.count > 1 {
            for x in pezzi[1].components(separatedBy: "&") {
                let kv = x.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                if kv.count == 2 { p[kv[0]] = kv[1].removingPercentEncoding ?? "" }
            }
        }
        guard via == "/ws", let chiave = campi["sec-websocket-key"] else {
            if !g.locale, via == "/" || via == "/index.html", let d = pagina("index.html") {
                http(g, "200 OK", "text/html; charset=utf-8", d)
            } else if !g.locale, via == "/three.min.js", let d = pagina("three.min.js") {
                http(g, "200 OK", "text/javascript; charset=utf-8", d)
            } else {
                http(g, "404 Not Found", "text/plain", Data("404".utf8))
            }
            return
        }
        if g.locale && p["k"] != token {
            http(g, "403 Forbidden", "text/plain", Data())
            return
        }
        let firma = Data(Insecure.SHA1.hash(data: Data((chiave + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        g.risposto = true
        g.ws = true
        g.ultimo = Date()
        g.c.send(content: Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(firma)\r\n\r\n".utf8), completion: .contentProcessed { _ in })
        if g.locale && p["ctl"] != nil {
            g.ctl = true
        } else {
            entra(g, p)
        }
        if !g.chiuso { messaggi(g) }
    }

    // MARK: WebSocket

    private func manda(_ g: Giocatore, _ op: UInt8, _ d: [UInt8]) {
        if g.chiuso { return }
        if g.inCoda > 300 {
            chiudi(g)
            return
        }
        var f: [UInt8] = [0x80 | op]
        if d.count < 126 {
            f.append(UInt8(d.count))
        } else {
            f.append(126)
            f.append(UInt8((d.count >> 8) & 255))
            f.append(UInt8(d.count & 255))
        }
        f.append(contentsOf: d)
        g.inCoda += 1
        g.c.send(content: Data(f), completion: .contentProcessed { [weak g] _ in g?.inCoda -= 1 })
    }

    private func testo(_ g: Giocatore, _ s: String) { manda(g, 1, Array(s.utf8)) }

    private func messaggi(_ g: Giocatore) {
        while !g.chiuso {
            let b = g.dati
            if b.count < 2 { return }
            let op = b[0] & 15
            var n = Int(b[1] & 127)
            var o = 2
            // solo messaggi interi e mascherati, come li mandano i browser
            if b[0] & 0x80 == 0 || b[1] & 0x80 == 0 || n == 127 {
                chiudi(g)
                return
            }
            if n == 126 {
                if b.count < 4 { return }
                n = Int(b[2]) << 8 | Int(b[3])
                o = 4
            }
            if n > 4096 {
                chiudi(g)
                return
            }
            if b.count < o + 4 + n { return }
            var d = Array(b[(o + 4)..<(o + 4 + n)])
            for i in 0..<n { d[i] ^= b[o + (i & 3)] }
            g.dati = Array(b[(o + 4 + n)...])
            g.ultimo = Date()
            if op == 8 {
                manda(g, 8, [])
                esci(g)
                coda.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.chiudi(g) }
                return
            }
            if op == 9 { manda(g, 10, d) } else if op == 1 { inoltra(g, d) }
        }
    }

    // MARK: stanze

    private func rifiuta(_ g: Giocatore, _ e: String) {
        testo(g, "{\"t\":\"err\",\"e\":\"\(e)\"}")
        coda.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.chiudi(g) }
    }

    private func entra(_ g: Giocatore, _ p: [String: String]) {
        let pin = p["stanza"] ?? ""
        if g.locale && p["crea"] != nil {
            let tel = p["tel"] != nil
            if pin.isEmpty || pin.count > 8 {
                rifiuta(g, "codice")
                return
            }
            if stanze.contains(where: { $0.tel == tel || $0.pin == pin }) {
                rifiuta(g, "occupata")
                return
            }
            let z = Stanza(pin: pin, tel: tel)
            stanze.append(z)
            g.capo = true
            g.stanza = z
            apriLan { [weak self] ok in
                guard let self = self, !g.chiuso else { return }
                if ok {
                    self.accogli(g, z)
                } else {
                    self.stanze.removeAll { $0 === z }
                    g.stanza = nil
                    self.rifiuta(g, "porta")
                }
            }
            return
        }
        if lan == nil {
            rifiuta(g, "niente")
            return
        }
        let ora = Date()
        if ora.timeIntervalSince(finestra) > 60 {
            finestra = ora
            errori = 0
        }
        if errori >= 20 {
            rifiuta(g, "attesa")
            return
        }
        guard let z = stanze.first(where: { $0.pin == pin && !$0.giocatori.isEmpty }) else {
            errori += 1
            rifiuta(g, "codice")
            return
        }
        if z.giocatori.count >= (z.tel ? 2 : 8) {
            rifiuta(g, z.tel ? "usato" : "piena")
            return
        }
        accogli(g, z)
    }

    private func accogli(_ g: Giocatore, _ z: Stanza) {
        g.stanza = z
        g.id = z.prossimo
        z.prossimo += 1
        let altri = z.giocatori.map { String($0.id) }.joined(separator: ",")
        let ip = g.capo ? Rete.indirizzi().map { "\"\($0)\"" }.joined(separator: ",") : ""
        testo(g, "{\"t\":\"hi\",\"id\":\(g.id),\"p\":[\(altri)],\"ip\":[\(ip)]\(z.tel ? ",\"tel\":1" : "")}")
        for x in z.giocatori { testo(x, "{\"t\":\"in\",\"id\":\(g.id)}") }
        z.giocatori.append(g)
    }

    private func inoltra(_ g: Giocatore, _ m: [UInt8]) {
        guard let z = g.stanza, g.id > 0 else { return }
        let ora = Date()
        if ora.timeIntervalSince(g.secondo) >= 1 {
            g.secondo = ora
            g.messaggi = 0
        }
        g.messaggi += 1
        if g.messaggi > 60 || m.count < 2 || m[0] != UInt8(ascii: "{") || m[m.count - 1] != UInt8(ascii: "}") { return }
        let t = Array("{\"f\":\(g.id),\"m\":".utf8) + m + [UInt8(ascii: "}")]
        for x in z.giocatori where x !== g { manda(x, 1, t) }
    }

    private func esci(_ g: Giocatore) {
        guard let z = g.stanza else { return }
        g.stanza = nil
        z.giocatori.removeAll { $0 === g }
        if g.capo {
            stanze.removeAll { $0 === z }
            let rimasti = z.giocatori
            z.giocatori = []
            for x in rimasti {
                x.stanza = nil
                testo(x, "{\"t\":\"fine\"}")
            }
            coda.asyncAfter(deadline: .now() + 0.4) { [weak self] in for x in rimasti { self?.chiudi(x) } }
            if stanze.isEmpty {
                lan?.cancel()
                lan = nil
            }
        } else {
            for x in z.giocatori { testo(x, "{\"t\":\"out\",\"id\":\(g.id)}") }
        }
    }

    /// Indirizzi di questo dispositivo: prima Wi-Fi e cavo, in fondo Tailscale. La rete cellulare è esclusa.
    static func indirizzi() -> [String] {
        var o: [(Int, String)] = []
        var lista: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&lista) == 0 else { return [] }
        defer { freeifaddrs(lista) }
        var q = lista
        while let i = q {
            q = i.pointee.ifa_next
            let accesa = Int32(bitPattern: i.pointee.ifa_flags) & (IFF_UP | IFF_LOOPBACK) == IFF_UP
            guard accesa, let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            let nome = String(cString: i.pointee.ifa_name)
            if nome.hasPrefix("pdp_ip") { continue }
            var h = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(a, socklen_t(a.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let s = String(cString: h)
            let n = s.components(separatedBy: ".").compactMap { Int($0) }
            if n.count != 4 { continue }
            let casa = n[0] == 10 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16..<32).contains(n[1]))
            let peso = nome == "en0" ? 0 : nome.hasPrefix("en") ? 1 : nome.hasPrefix("bridge") ? 2 : 4
            if casa {
                o.append((peso, s))
            } else if n[0] == 100 && (64..<128).contains(n[1]) {
                o.append((50, s))
            }
        }
        return o.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
}
