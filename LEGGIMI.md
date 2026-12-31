# Aeriva Neo per iPhone, iPad e Mac

Qui c'è il progetto delle app. GitHub le compila su un suo Mac: a te non serve averne uno per crearle.

## 1. Carica il progetto su GitHub
1. Apri **GitHub Desktop** ed entra con il tuo account GitHub.
2. **File > Add local repository** e scegli questa cartella (`Aeriva-Apple`).
3. Ti dirà che non è ancora un repository: clicca **create a repository**, poi **Create repository**.
4. Clicca **Publish repository** e lascia attivo **Keep this code private**.

## 2. Scarica le app
1. Sul sito di GitHub apri il repository, scheda **Actions**, voce **Crea app iPhone e Mac**.
2. Aspetta il segno verde.
3. In fondo alla pagina, sotto **Artifacts**, scarica **Aeriva-Neo-iPhone** (iPhone e iPad) e **Aeriva-Neo-Mac**.
4. In **prova-iphone** e **prova-mac** ci sono le foto e il registro delle prove automatiche.

Se il segno è rosso, o in un registro leggi ERRORE, copia il messaggio e mandalo a Claude.

## 3. Installa sull'iPhone (da Windows)
1. Installa **iTunes** e **iCloud** dal sito Apple, non dal Microsoft Store.
2. Installa **Sideloadly** da https://sideloadly.io
3. Collega l'iPhone con il cavo e tocca **Autorizza**.
4. Trascina `Aeriva-Neo.ipa` in Sideloadly, scrivi il tuo Apple ID e premi **Start**. Sideloadly non è un programma Apple: se preferisci, usa un Apple ID secondario.
5. Sull'iPhone: **Impostazioni > Privacy e sicurezza > Modalità sviluppatore**, attivala e riavvia.
6. Poi **Impostazioni > Generali > VPN e gestione dispositivo**, tocca il tuo Apple ID e **Autorizza**.

## 4. Apri sul Mac
1. Estrai lo zip finché vedi **Aeriva**, poi trascinala nella cartella **Applicazioni**.
2. Aprila. Il Mac la blocca, perché non arriva dall'App Store.
3. Vai in **Impostazioni di Sistema > Privacy e sicurezza**, scorri in basso e clicca **Apri comunque** accanto ad Aeriva. Si fa una volta sola.

## Giocare in Wi-Fi
- Da Mac, iPhone e iPad si possono creare le partite, non solo entrarci. Quando il sistema chiede il permesso per la **rete locale**, scegli **Consenti**.
- Se crei la partita su iPhone o iPad, tieni l'app aperta: se passi a un'altra app la partita si chiude.
- Il telefono può fare da telecomando per il gioco sul Mac.

## Da sapere
- Serve iOS 16 o successivo, oppure macOS 13 o successivo.
- Con un Apple ID gratuito l'app per iPhone dura 7 giorni: poi ripeti il punto 3 con lo stesso Apple ID.
- Il radiocomando via USB non funziona su iPhone. Touch e gamepad Bluetooth sì.
- Per aggiornare il gioco: `python ios/crea_ios.py` dalla cartella Aeriva, poi in GitHub Desktop **Commit** e **Push**.
