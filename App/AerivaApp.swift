import SwiftUI
import WebKit

@main
struct AerivaApp: App {
#if os(macOS)
    @NSApplicationDelegateAdaptor(Delegato.self) var delegato

    var body: some Scene {
        WindowGroup {
            Gioco()
                .frame(minWidth: 900, minHeight: 560)
                .background(Color.black)
        }
        .commands { CommandGroup(replacing: .newItem) {} }
    }
#else
    var body: some Scene {
        WindowGroup {
            Gioco()
                .ignoresSafeArea()
                .background(Color.black)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .defersSystemGestures(on: .all)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }
#endif
}

#if os(macOS)
final class Delegato: NSObject, NSApplicationDelegate {
    private var attivo: NSObjectProtocol?

    func applicationDidFinishLaunching(_ n: Notification) {
        // Il Mac non deve rallentare il gioco mentre si pilota dal telefono.
        attivo = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Partita in corso")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}
#endif

/// Mostra il gioco, che è contenuto per intero nella cartella Web dell'app.
@MainActor
struct Gioco {
    func makeCoordinator() -> Regista { Regista() }

    func crea(_ regista: Regista) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(FileLocali(), forURLScheme: "aeriva")
        c.mediaTypesRequiringUserActionForPlayback = []
        c.userContentController.add(regista, name: "log")
        c.userContentController.addUserScript(WKUserScript(source: """
            window.addEventListener('error', e => window.webkit.messageHandlers.log.postMessage('ERRORE ' + e.message + ' @' + e.lineno));
            window.addEventListener('unhandledrejection', e => window.webkit.messageHandlers.log.postMessage('ERRORE ' + e.reason));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
#if os(macOS)
        c.preferences.isElementFullscreenEnabled = true
        // Senza questo il Mac emette un suono a ogni tasto premuto in volo.
        c.userContentController.addUserScript(WKUserScript(source: """
            window.addEventListener('keydown', e => { if (!e.metaKey && !e.ctrlKey && !/INPUT|SELECT|TEXTAREA|BUTTON|SUMMARY/.test(e.target.tagName)) e.preventDefault(); });
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let su = "mac"
#else
        c.allowsInlineMediaPlayback = true
        let su = "iphone"
#endif
        let w = WKWebView(frame: .zero, configuration: c)
#if os(iOS)
        w.isOpaque = false
        w.backgroundColor = .black
        w.scrollView.backgroundColor = .black
        w.scrollView.isScrollEnabled = false
        w.scrollView.bounces = false
        w.scrollView.contentInsetAdjustmentBehavior = .never
#endif
        w.navigationDelegate = regista
        // Il gioco riceve porta e chiave del piccolo server interno, che serve per creare le partite Wi-Fi.
        var aperto = false
        let apri: (UInt16?) -> Void = { porta in
            if aperto { return }
            aperto = true
            if let n = porta, let u = URL(string: "aeriva://app/index.html#pc=\(n).\(Rete.sola.token)&su=\(su)") { regista.indirizzo = u }
            w.load(URLRequest(url: regista.indirizzo))
        }
        Rete.sola.avvia(apri)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { apri(nil) }
        return w
    }
}

#if os(macOS)
extension Gioco: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { crea(context.coordinator) }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
#else
extension Gioco: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { crea(context.coordinator) }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
#endif

final class Regista: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    var indirizzo = URL(string: "aeriva://app/index.html")!
    private var memoriaFinita = false
    private var provaFatta = false

    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        print("[gioco] \(m.body)")
        fflush(stdout)
    }

    /// Se il sistema chiude il gioco per poca memoria, lo riapre con la grafica leggera.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        print("[gioco] ERRORE memoria esaurita")
        fflush(stdout)
        memoriaFinita = true
        webView.load(URLRequest(url: indirizzo))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if memoriaFinita {
            memoriaFinita = false
            webView.evaluateJavaScript("localStorage.setItem('aeriva.qual','1');location.reload()", completionHandler: nil)
            return
        }
        guard ProcessInfo.processInfo.arguments.contains("-prova"), !provaFatta else { return }
        provaFatta = true
        // Solo per la prova automatica su GitHub: apre una mappa, fa partire un Dronie e crea una partita Wi-Fi.
        webView.callAsyncJavaScript("""
            const a = window.__aeriva;
            await a.buildWorld('savana'); a.closePlace();
            document.querySelector('#start').hidden = true;
            a.setView('fpv'); a.neoGo('dronie');
            await new Promise(r => setTimeout(r, 12000));
            const volo = a.S.auto, q = s => document.querySelector(s);
            q('#reteB').click(); q('#reteLc').click();
            for (let i = 0; i < 40 && !a.RETE.on; i++) await new Promise(r => setTimeout(r, 250));
            const rete = a.RETE.on ? 'RETE OK' : 'ERRORE rete: ' + q('#reteS').textContent;
            return rete + ' MAPPA OK quota ' + a.S.pos.y.toFixed(1) + ' stato ' + volo + ' webgl2 ' + a.renderer.capabilities.isWebGL2;
            """, arguments: [:], in: nil, in: .page) { r in
            switch r {
            case .success(let v): print("[gioco] \(v)")
            case .failure(let e): print("[gioco] ERRORE \(e)")
            }
            fflush(stdout)
        }
    }
}

/// Serve i file della cartella Web all'indirizzo aeriva://app/
final class FileLocali: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let base = Bundle.main.resourceURL?.appendingPathComponent("Web") else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let nome = url.lastPathComponent.isEmpty || url.lastPathComponent == "/" ? "index.html" : url.lastPathComponent
        guard let dati = try? Data(contentsOf: base.appendingPathComponent(nome)) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let tipo = nome.hasSuffix(".html") ? "text/html; charset=utf-8" : nome.hasSuffix(".js") ? "text/javascript; charset=utf-8" : "application/octet-stream"
        let r = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                headerFields: ["Content-Type": tipo, "Content-Length": String(dati.count)])!
        task.didReceive(r)
        task.didReceive(dati)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
