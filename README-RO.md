# NfcClient (iOS / iPhone) — partea de CLIENT a sistemului NFC

Echivalentul iOS al APK1 (client) din Android: grafică HTML completă (WKWebView cu
contractul `NfcUI` / `NfcBridge`) sau UI nativ fallback + cititor NFC **generic** prin
CoreNFC, conectat la server prin WebSocket cu același protocol JSON.

**Important:** pe această mașină nu există Mac, deci proiectul NU a fost compilat local.
Compilarea se poate face (a) pe un Mac cu Xcode sau (b) în cloud, prin workflow-ul
GitHub Actions inclus, care produce un `.ipa` **nesemnat**.

---

## 1. Structura proiectului

```
NfcClient/
├── NfcClient.xcodeproj/          # proiect Xcode (project.pbxproj scris manual, iOS 15+, Swift 5)
├── NfcClient/                    # sursele (target-ul aplicației)
│   ├── AppDelegate.swift         # punct de intrare: login sau client, în funcție de token
│   ├── LoginViewController.swift # login user/parolă → POST /api/nfc/app/login → Keychain
│   ├── ClientViewController.swift# ecranul client: stări idle/card/pin/active/paid + WS + NFC
│   ├── WsClient.swift            # URLSessionWebSocketTask, reconectare 5 s, heartbeat 20 s
│   ├── NfcReader.swift           # CoreNFC NFCTagReaderSession (ISO14443/ISO15693/FeliCa)
│   ├── GraphicsWebView.swift     # WKWebView + injectare NfcBridge + apelare NfcUI.onState
│   ├── Config.swift              # citește config.json din bundle (clar sau AES-256-GCM)
│   ├── KeychainStore.swift       # tokenul de sesiune salvat în Keychain
│   ├── Info.plist                # NFCReaderUsageDescription, ATS permisiv etc.
│   ├── NfcClient.entitlements    # com.apple.developer.nfc.readersession.formats = TAG
│   └── config.json               # configurația inclusă în bundle (editați înainte de build)
├── config.example.json           # exemplu de configurare
├── README-RO.md                  # acest fișier
└── .github/workflows/build-ios.yml  # build în cloud → .ipa nesemnat (artifact)
```

## 2. Configurare (`config.json` din bundle)

```json
{
  "serverUrl": "https://floppy-pianos-happen.loca.lt",
  "token": "",
  "role": "client",
  "ownerName": "",
  "graphicsHtml": "",
  "language": "IT",
  "appName": "NFC Client"
}
```

- **serverUrl** — adresa serverului. `http://`, `https://`, `ws://` sau `wss://` (se
  convertește automat pentru WebSocket: `https://…` → `wss://…/ws/nfc?token=…`).
  Pentru acces prin tunel (localtunnel etc.) folosiți adresa `https://…loca.lt`.
- **token** — token NFC pentru WebSocket (dacă e gol, se folosește tokenul obținut din
  ecranul de login; tokenul din login are prioritate).
- **graphicsHtml** — grafica HTML completă (ex. Nexi Pay IT). Dacă e gol, se folosește
  grafica implicită + fallback nativ pentru PIN.
- **language** — `IT` (implicit) sau `RO` pentru mesajele native.
- **appName** — numele afișat.

Fișierul poate fi JSON clar sau criptat AES-256-GCM codat base64 peste formatul combined
(`nonce 12B || ciphertext || tag 16B`), cheie derivată SHA-256 din constanta
`moviper-nfc-config`. Aplicația încearcă clar mai întâi, apoi decriptarea.

**Cum schimbi serverUrl fără Mac:** editează `NfcClient/config.json` înainte de build
(local sau în repo-ul GitHub), sau după build înlocuiește `Payload/NfcClient.app/config.json`
în interiorul `.ipa`-ului (arhiva `.ipa` e un zip obișnuit) și re-semnează.

## 3. Cum funcționează fluxul

1. **Login** (doar dacă config.json nu are token): `POST /api/nfc/app/login` cu
   `{"username","password"}` → `{ok,token,role,username,ownerName}`; tokenul se salvează
   în Keychain. Cererea trimite headerul `bypass-tunnel-reminder: 1` (necesar prin tunel).
2. **WebSocket**: `ws(s)://<server>/ws/nfc?token=<token>`; la deschidere trimite
   `hello {type,role,user,device}`, apoi heartbeat la 20 s; reconectare automată la 5 s.
   Handshake-ul WebSocket trimite și el `bypass-tunnel-reminder: 1`.
3. **NFC (CoreNFC)**: la starea idle pornește `NFCTagReaderSession` (ISO14443 + ISO15693).
   La detectie se conectează la tag, extrage UID-ul (MiFare / ISO7816 / ISO15693 / FeliCa)
   și trimite `card_present {cardId, maskedPan:"****", label, atr}`.
   Un watchdog (comenzi ușoare la 700 ms + perioadă de grație 2,5 s cu re-polling)
   detectează plecarea cardului → `card_removed`.
4. **Server → client**: `activate_card` → dacă PIN-ul cardului e cunoscut trimite direct
   `card_active`, altfel cere PIN (grafică sau tastatură nativă). PIN-ul introdus trimite
   `pin {cardId,pin}` + `card_active {cardId}`. La `payment_done {cardId,amount}` arată
   starea `paid` 6 s, apoi revine la idle/card. `deactivate_card` eliberează cardul.
5. **Grafică**: stările `idle/card/pin/active/paid` ajung în pagină prin
   `window.NfcUI.onState(state, data)`; pagina trimite PIN-ul prin
   `window.NfcBridge.submitPin(pin)` (implementat prin `WKScriptMessageHandler`
   `nfcBridge` + script injectat `window.NfcBridge`).

## 4. Compilare — UN SINGUR FIȘIER: `NfcClient.ipa`

### Varianta A — build în cloud (GitHub Actions), fără Mac (RECOMANDAT)
1. Pune acest folder într-un repo GitHub (workflow-ul e deja la
   `.github/workflows/build-ios.yml`).
2. Din tab-ul *Actions* → **build-ios** → *Run workflow* (sau automat la orice push).
3. La final descarci artifactul **NfcClient-iphone** care conține DOAR:
   - `NfcClient.ipa` — aplicația iPhone (un singur fișier, gata de pus pe site)
   - `manifest.plist` — fișierul pentru instalare directă din Safari

### Varianta B — Mac cu Xcode
1. Deschide `NfcClient.xcodeproj` în Xcode 15+.
2. Signing & Capabilities: „Automatically manage signing" + echipa ta.
3. Conectează iPhone-ul și apasă Run.

## 5. Instalare pe iPhone

⚠️ **Spre deosebire de Android, Apple NU permite instalarea aplicațiilor nesemnate.**
IPA-ul trebuie semnat, iar modalitatea de instalare depinde de cont:

### Varianta 1 — Gratuit (Apple ID normal, fără plată)
- Pe un PC cu **AltStore** sau **Sideloadly**: semnezi `NfcClient.ipa` cu Apple ID-ul
  tău și o instalezi pe iPhone prin cablu/Wi-Fi.
- Limitare Apple: certificatul gratuit expiră la **7 zile** (se reînnoiește din AltStore).

### Varianta 2 — Apple Developer (99 €/an) — instalare DIRECTĂ de pe site
1. Semnezi `NfcClient.ipa` cu certificatul (.p12 + .mobileprovision) — cu Xcode sau
   **zsign** (merge și pe Windows).
2. Pui pe site: `NfcClient.ipa` + `manifest.plist` (editează în el URL-ul unde e IPA-ul).
3. Persoana cu iPhone deschide în Safari linkul:
   `itms-services://?action=download-manifest&url=https://SITE-UL-TAU/manifest.plist`
   → iPhone-ul întreabă „Instalezi aplicația?" → gata, se instalează singură.
   (pe același site poți pune și un buton normal care trimite către acest link)
- Avantaj: fără reînnoire, fără PC — exact ca un link de descărcare APK.

## 6. Limitări cunoscute

- **Nu există Mac local** → compilarea locală nu e posibilă; testabil fără Mac este
  doar build-ul prin GitHub Actions (verifică că se compilează curat). Testul NFC real
  necesită un iPhone fizic (simulatorul iOS nu are NFC).
- **CoreNFC cere prim-plan**: sheet-ul de sistem „Hold near reader” apare la polling;
  nu există citire în fundal (limitare iOS).
- **Watchdog-ul de plecare a cardului** e heuristic (comenzi ping pe tag + grație);
  pe unele tipuri de card (ex. MIFARE Classic) ping-ul poate eșua fals — perioada de
  grație cu re-polling corectează acest caz.
- **IPA nesemnat** nu se instalează direct — trebuie semnat (AltStore/Sideloadly/Xcode).
- **Free provisioning**: entitlement-ul NFC e suportat, dar dacă signing-ul eșuează pe
  cont gratuit, elimină referința la `NfcClient.entitlements` din build settings și
  semnează fără el (NFC-ul nu va funcționa fără entitlement pe build-urile semnate).
- **ATS permisiv** (`NSAllowsArbitraryLoads`) — necesar pentru servere `http://` pe LAN.
- **App Store nu e obligatoriu** — aplicația e gândită pentru distribuire sideload/MDM.
- Tokenul din Keychain nu expiră local; dacă serverul îl invalidează, reconectarea
  WebSocket eșuează periodic — șterge aplicația sau fă un nou login (un buton de logout
  poate fi adăugat ulterior).
