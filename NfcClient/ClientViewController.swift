import UIKit
import WebKit

/// Ecranul CLIENT — echivalentul APK1 din Android:
/// grafică HTML completă (WKWebView + contract NfcUI/NfcBridge) sau UI nativ fallback
/// + cititor NFC generic (CoreNFC).
///
/// Stări trimise graficii prin NfcUI.onState(state, data):
///   idle   — „apropie cardul”
///   card   — card detectat, data {"masked":"****"}
///   pin    — tastatura PIN a graficii (PIN-ul vine prin NfcBridge.submitPin)
///   active — card cerut de admin: „ține cardul lipit de telefon”
///   paid   — plata efectuată, data {"amount":"..."}
///
/// Flux: card_present → pin (cerut imediat după citire, dacă PIN-ul nu e deja
/// cunoscut în sesiune) → activate_card (de la admin) → card_active → payment_done → paid (6 s) → idle/card.
final class ClientViewController: UIViewController, NfcReaderDelegate {

    private let cfg: AppConfig
    private let wsToken: String
    private let username: String
    private let ownerName: String

    private var ws: WsClient?
    private let reader = NfcReader()
    private var graphics: GraphicsWebView?
    private var webView: WKWebView?

    private let statusLabel = UILabel()
    private var pinOverlay: UIView?
    private var pinDotsLabel: UILabel?
    private var pinBuf = ""

    // grafica HTML (contract NfcUI/NfcBridge) sau fallback nativ
    private var graphicsMode = false
    private var lastState = "idle"
    private var lastData = "null"

    // starea cardului curent
    private var currentCardId: String?
    /// PIN-ul trimis per cardId — cardurile cunoscute nu mai cer PIN la fiecare apropiere.
    private var pinByCard: [String: String] = [:]
    private var paidItem: DispatchWorkItem?

    init(config: AppConfig, token: String, username: String, ownerName: String) {
        self.cfg = config
        self.wsToken = token
        self.username = username
        self.ownerName = ownerName
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) nu este folosit") }

    deinit {
        NotificationCenter.default.removeObserver(self)
        ws?.stop()
        reader.setPolling(false)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0x0f / 255.0, green: 0x17 / 255.0, blue: 0x2a / 255.0, alpha: 1)
        buildUi()

        reader.delegate = self
        reader.alertMessage = idleText()

        connectWs()

        // CoreNFC funcționează doar în prim-plan — polling pornit/oprit cu ciclul de viață
        NotificationCenter.default.addObserver(self, selector: #selector(appActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appInactive),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }

    @objc private func appActive() { reader.setPolling(true) }
    @objc private func appInactive() { reader.setPolling(false) }

    // MARK: - UI

    private func buildUi() {
        graphicsMode = !cfg.graphicsHtml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let web = GraphicsWebView()
        graphics = web
        webView = web.webView
        web.onSubmitPin = { [weak self] pin in self?.submitPin(pin) }
        web.onReady = { [weak self] in
            guard let self = self else { return }
            self.graphics?.pushState(self.lastState, dataJson: self.lastData)
        }
        let html = graphicsMode ? cfg.graphicsHtml : Self.defaultGraphicsHtml(owner: cfg.ownerName)
        web.load(html: html)

        web.webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web.webView)

        statusLabel.numberOfLines = 2
        statusLabel.textAlignment = .center
        statusLabel.font = .boldSystemFont(ofSize: 18)
        statusLabel.textColor = .white
        statusLabel.backgroundColor = UIColor(red: 0x1e / 255.0, green: 0x29 / 255.0, blue: 0x3b / 255.0, alpha: 1)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)

        let pin = buildPinOverlay()
        pinOverlay = pin
        pin.isHidden = true
        view.addSubview(pin)

        NSLayoutConstraint.activate([
            web.webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.webView.bottomAnchor.constraint(equalTo: statusLabel.topAnchor),

            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            statusLabel.heightAnchor.constraint(equalToConstant: 64),

            pin.topAnchor.constraint(equalTo: view.topAnchor),
            pin.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pin.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pin.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        pushState("idle", dataJson: "null")
        setStatus(idleText())
    }

    /// Ecran PIN sigur — tastatură numerică proprie (fără tastatura sistem). Fallback nativ.
    private func buildPinOverlay() -> UIView {
        let overlay = UIView()
        overlay.backgroundColor = UIColor(red: 0x0f / 255.0, green: 0x17 / 255.0, blue: 0x2a / 255.0, alpha: 0.93)

        let title = UILabel()
        title.text = pinText()
        title.textColor = .white
        title.font = .boldSystemFont(ofSize: 22)
        title.textAlignment = .center
        title.numberOfLines = 2
        title.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(title)

        let dots = UILabel()
        dots.textColor = UIColor(red: 0x38 / 255.0, green: 0xbd / 255.0, blue: 0xf8 / 255.0, alpha: 1)
        dots.font = .monospacedDigitSystemFont(ofSize: 34, weight: .bold)
        dots.textAlignment = .center
        dots.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(dots)
        pinDotsLabel = dots

        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 10
        grid.distribution = .fillEqually
        grid.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(grid)

        let rows: [[String]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["⌫", "0", "OK"]]
        for row in rows {
            let rowStack = UIStackView(arrangedSubviews: row.map { pinButton($0) })
            rowStack.axis = .horizontal
            rowStack.spacing = 10
            rowStack.distribution = .fillEqually
            grid.addArrangedSubview(rowStack)
        }

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.topAnchor, constant: 48),
            title.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 24),
            title.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -24),

            dots.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 16),
            dots.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            dots.heightAnchor.constraint(equalToConstant: 48),

            grid.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            grid.topAnchor.constraint(equalTo: dots.bottomAnchor, constant: 24),
            grid.widthAnchor.constraint(equalToConstant: 300),
            grid.heightAnchor.constraint(equalToConstant: 320),
        ])
        return overlay
    }

    private func pinButton(_ key: String) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(key, for: .normal)
        b.titleLabel?.font = .boldSystemFont(ofSize: 24)
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = UIColor(red: 0x1e / 255.0, green: 0x29 / 255.0, blue: 0x3b / 255.0, alpha: 1)
        b.layer.cornerRadius = 12
        b.layer.borderWidth = 1
        b.layer.borderColor = UIColor(red: 0x33 / 255.0, green: 0x41 / 255.0, blue: 0x55 / 255.0, alpha: 1).cgColor
        b.addAction(UIAction { [weak self] _ in self?.onKey(key) }, for: .touchUpInside)
        return b
    }

    private func onKey(_ key: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if key == "⌫" {
            if !pinBuf.isEmpty { pinBuf.removeLast() }
        } else if key == "OK" {
            if pinBuf.count >= 3 { submitPin(pinBuf) }
            return
        } else {
            if pinBuf.count < 6 { pinBuf.append(key) }
        }
        pinDotsLabel?.text = String(repeating: "•", count: pinBuf.count)
    }

    // MARK: - contract grafică (NfcUI / NfcBridge)

    private func pushState(_ state: String, dataJson: String) {
        lastState = state
        lastData = dataJson.isEmpty ? "null" : dataJson
        graphics?.pushState(state, dataJson: lastData)
        applyNativeState(state)
    }

    /// Fallback nativ: overlay PIN (doar când NU există grafică HTML).
    private func applyNativeState(_ state: String) {
        if state == "pin" {
            if !graphicsMode { showPin() }
        } else {
            hidePin()
        }
    }

    // MARK: - texte native (RO / IT)

    private func idleText() -> String {
        cfg.isRomanian()
            ? "Atingeți cu cardul spatele telefonului și țineți-l până la confirmare"
            : "Avvicina la carta sul retro del telefono e tienila premuta"
    }

    private func pinText() -> String {
        cfg.isRomanian() ? "Introduceți PIN-ul cardului" : "Inserisci il PIN della carta"
    }

    private func activeText() -> String {
        cfg.isRomanian() ? "Card activ — țineți cardul lângă telefon" : "Tieni la carta vicina al telefono"
    }

    private func paidText(_ amount: String) -> String {
        cfg.isRomanian()
            ? "Plata de \(amount) € a fost blocată cu succes"
            : "Pagamento di \(amount) € è stato bloccato correttamente"
    }

    private func setStatus(_ text: String) {
        statusLabel.text = text
    }

    // MARK: - WebSocket

    private func connectWs() {
        guard let url = URL(string: cfg.wsUrl(token: wsToken)) else {
            setStatus("Eroare: serverUrl invalid în config.json")
            return
        }
        let client = WsClient(url: url)
        ws = client
        client.onEvent = { [weak self] ev in
            guard let self = self else { return }
            switch ev {
            case .open:
                let user = self.username.isEmpty ? self.ownerName : self.username
                self.ws?.send([
                    "type": "hello",
                    "role": self.cfg.role,
                    "user": user,
                    "device": UIDevice.current.name
                ])
                self.setStatus(self.idleText())
            case .down:
                self.setStatus(self.cfg.isRomanian()
                    ? "Se reconectează la server…"
                    : "Riconnessione al server…")
            case .message(let msg):
                self.handleServer(msg)
            }
        }
        client.start()
    }

    private func handleServer(_ msg: String) {
        guard let data = msg.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let type = o["type"] as? String ?? ""
        let cardId = o["cardId"] as? String ?? ""
        switch type {
        case "activate_card":
            if currentCardId == nil || currentCardId == cardId {
                onCardRequested(cardId)
            }
            // altfel: card cerut dar nu e prezent — așteptăm apropierea
        case "payment_done":
            onPaymentDone(cardId: cardId, amount: Self.str(o, "amount"))
        case "deactivate_card":
            if currentCardId == nil || currentCardId == cardId {
                // card eliberat de admin — înapoi la idle (sau card dacă e încă prezent)
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                let present = currentCardId != nil
                pushState(present ? "card" : "idle", dataJson: present ? Self.cardDataJson() : "null")
                setStatus(idleText())
            }
        default:
            break
        }
    }

    private static func str(_ o: [String: Any], _ key: String) -> String {
        if let s = o[key] as? String { return s }
        if let n = o[key] as? NSNumber { return n.stringValue }
        return ""
    }

    private static func jsonData(_ o: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o),
              let s = String(data: d, encoding: .utf8) else { return "null" }
        return s
    }

    private static func cardDataJson() -> String { jsonData(["masked": "****"]) }

    /// Adminul a cerut cardul: dacă PIN-ul e cunoscut trecem direct în active, altfel cerem PIN.
    private func onCardRequested(_ cardId: String) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if pinByCard[cardId] != nil {
            ws?.send(["type": "card_active", "cardId": cardId])
            pushState("active", dataJson: "null")
            setStatus(activeText())
        } else {
            pushState("pin", dataJson: "null")
            setStatus(pinText())
        }
    }

    /// PIN introdus (din grafică sau din overlay-ul nativ).
    private func submitPin(_ pin: String) {
        guard let cardId = currentCardId else { return }
        pinBuf = ""
        pinDotsLabel?.text = ""
        pinByCard[cardId] = pin
        ws?.send(["type": "pin", "cardId": cardId, "pin": pin])
        // cardul e cerut de admin (sau va fi) — confirmăm activarea cu PIN-ul inclus
        ws?.send(["type": "card_active", "cardId": cardId])
        hidePin()
        pushState("active", dataJson: "null")
        setStatus(activeText())
    }

    private func showPin() {
        pinBuf = ""
        pinDotsLabel?.text = ""
        pinOverlay?.isHidden = false
    }

    private func hidePin() {
        pinOverlay?.isHidden = true
    }

    /// Serverul confirmă plata: grafica arată starea paid (sau mesaj nativ), apoi înapoi la idle.
    private func onPaymentDone(cardId: String, amount: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        pushState("paid", dataJson: Self.jsonData(["amount": amount]))
        setStatus(paidText(amount))
        paidItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            // cardul e încă prezent? -> card, altfel idle
            let present = self.currentCardId != nil
            self.pushState(present ? "card" : "idle", dataJson: present ? Self.cardDataJson() : "null")
            self.setStatus(self.idleText())
        }
        paidItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: item)
    }

    // MARK: - NFC cititor (generic, CoreNFC)

    func nfcReader(_ reader: NfcReader, didDetectCard cardId: String, atr: String) {
        currentCardId = cardId
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        var msg: [String: Any] = [
            "type": "card_present",
            "cardId": cardId,
            "maskedPan": "****",
            "label": "Card NFC"
        ]
        if !atr.isEmpty { msg["atr"] = atr }
        ws?.send(msg)

        pushState("card", dataJson: Self.cardDataJson())
        setStatus("Card citit: " + cardId)

        // PIN-ul se cere IMEDIAT după citire (nu așteptăm ca adminul să ceară
        // cardul): astfel clientul vede mereu ecranul PIN după ce citește cardul.
        // Dacă PIN-ul cardului e deja cunoscut în această sesiune, nu-l mai cerem.
        if pinByCard[cardId] == nil {
            pushState("pin", dataJson: "null")
            setStatus(pinText())
        }
    }

    func nfcReader(_ reader: NfcReader, cardDidLeave cardId: String) {
        ws?.send(["type": "card_removed", "cardId": cardId])
        if currentCardId == cardId { currentCardId = nil }
        if !graphicsMode && pinByCard[cardId] == nil { hidePin() }
        pushState("idle", dataJson: "null")
        setStatus(idleText())
    }

    func nfcReader(_ reader: NfcReader, didFailWithError message: String) {
        // erorile NFC nu blochează fluxul — polling-ul se repornește singur
    }

    // MARK: - grafica implicită „Nexi sistemi” — card virtual, CSS modern

    private static func defaultGraphicsHtml(owner: String) -> String {
        var safe = owner
        safe = safe.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return """
        <!DOCTYPE html><html><head><meta charset='utf-8'>
        <meta name='viewport' content='width=device-width,initial-scale=1'>
        <style>
        body{margin:0;height:100vh;display:flex;flex-direction:column;align-items:center;justify-content:center;background:radial-gradient(1200px 600px at 50% -10%,#1e3a8a 0%,#0f172a 60%);font-family:-apple-system,'Segoe UI',sans-serif;color:#fff}
        .card{width:86%;max-width:400px;aspect-ratio:1.586;border-radius:22px;padding:26px;box-sizing:border-box;position:relative;overflow:hidden;background:linear-gradient(135deg,#0ea5e9 0%,#1d4ed8 45%,#1e1b4b 100%);box-shadow:0 24px 60px rgba(0,0,0,.55),inset 0 1px 0 rgba(255,255,255,.25)}
        .card:before{content:'';position:absolute;width:260px;height:260px;border-radius:50%;background:rgba(255,255,255,.08);top:-120px;right:-80px}
        .brand{font-weight:800;letter-spacing:3px;font-size:15px;opacity:.95}
        .chip{width:54px;height:40px;border-radius:9px;margin-top:26px;background:linear-gradient(135deg,#fde68a,#f59e0b);box-shadow:inset 0 0 0 2px rgba(0,0,0,.15)}
        .name{position:absolute;bottom:26px;left:26px;font-size:19px;letter-spacing:2px;text-transform:uppercase;font-weight:600}
        .wave{position:absolute;bottom:26px;right:26px;width:34px;height:34px;opacity:.9}
        .hint{margin-top:34px;font-size:15px;opacity:.75;text-align:center;max-width:320px;line-height:1.5}
        </style></head><body>
        <div class='card'>
        <div class='brand'>NEXI SISTEMI</div>
        <div class='chip'></div>
        <div class='name'>\(safe)</div>
        <svg class='wave' viewBox='0 0 24 24' fill='none'><path d='M4 8a12 12 0 0 1 0 8M8 6a16 16 0 0 1 0 12M12 4a20 20 0 0 1 0 16' stroke='#fff' stroke-width='1.6' stroke-linecap='round'/></svg>
        </div>
        <p class='hint'>Atingeți cu cardul spatele telefonului și țineți-l până la confirmare</p>
        </body></html>
        """
    }
}
