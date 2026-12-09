import UIKit

/// Cardul afișat în lista adminului (câmpurile primite de la server în `cards`).
private struct AdminCard {
    var cardId = ""
    var maskedPan = ""
    var label = ""
    var owner = ""
    var pin = ""
    var present = false
    var inUse = false

    static func from(_ o: [String: Any]) -> AdminCard {
        var c = AdminCard()
        c.cardId = str(o, "cardId", alt: "id")
        c.maskedPan = str(o, "maskedPan", alt: "pan")
        c.label = str(o, "label")
        // serverul trimite titularul în clientUsername
        c.owner = str(o, "clientUsername", alt: "owner")
        c.pin = str(o, "pin")
        c.present = (o["present"] as? Bool) ?? false
        c.inUse = (o["inUse"] as? Bool) ?? false
        return c
    }

    var last4: String {
        let digits = maskedPan.filter { $0.isNumber }
        if digits.count >= 4 { return String(digits.suffix(4)) }
        if cardId.count >= 4 { return String(cardId.suffix(4)) }
        return "0000"
    }

    private static func str(_ o: [String: Any], _ key: String, alt: String? = nil) -> String {
        if let s = o[key] as? String { return s }
        if let n = o[key] as? NSNumber { return n.stringValue }
        if let alt = alt, let s = o[alt] as? String { return s }
        return ""
    }
}

/// Ecranul ADMIN (echivalentul APK2 din Android): listă live de carduri ale
/// ownerului + plată manuală. iOS NU are HCE — după `use_card` serverul trimite
/// `card_data`, iar adminul marchează plata manual cu `payment_done` (sumă introdusă).
/// Flux: cards (listă) → PLĂTEȘTE (sumă) → use_card → card_data → CARD ACTIV →
/// „Plata efectuata” (payment_done) sau „Anuleaza” (release_card).
final class AdminViewController: UIViewController {

    private let cfg: AppConfig
    private let wsToken: String
    private let username: String
    private let ownerName: String

    /// Apelat când serverul respinge sesiunea (token invalid / abonament expirat).
    var onSessionLost: (() -> Void)?

    private var ws: WsClient?
    private var cards: [AdminCard] = []
    private var activeCardId: String?
    private var pendingAmount = ""
    private var history: [String] = []

    private let banner = UILabel()
    private let payControls = UIStackView()
    private let listHost = UIStackView()
    private let historyHost = UIStackView()
    private let scroll = UIScrollView()

    init(config: AppConfig, token: String, username: String, ownerName: String) {
        self.cfg = config
        self.wsToken = token
        self.username = username
        self.ownerName = ownerName
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) nu este folosit") }

    deinit {
        ws?.stop()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0x0f / 255.0, green: 0x17 / 255.0, blue: 0x2a / 255.0, alpha: 1)
        buildUi()
        connectWs()
    }

    // MARK: - UI

    private func buildUi() {
        let title = UILabel()
        title.text = "Carduri active"
        title.textColor = .white
        title.font = .boldSystemFont(ofSize: 26)
        title.translatesAutoresizingMaskIntoConstraints = false

        banner.numberOfLines = 0
        banner.textAlignment = .center
        banner.textColor = .white
        banner.font = .boldSystemFont(ofSize: 17)
        banner.backgroundColor = UIColor(red: 0x1e / 255.0, green: 0x29 / 255.0, blue: 0x3b / 255.0, alpha: 1)
        banner.layer.cornerRadius = 10
        banner.layer.masksToBounds = true
        banner.isHidden = true
        banner.translatesAutoresizingMaskIntoConstraints = false

        payControls.axis = .horizontal
        payControls.spacing = 12
        payControls.distribution = .fillEqually
        payControls.isHidden = true
        payControls.translatesAutoresizingMaskIntoConstraints = false
        payControls.addArrangedSubview(actionButton("Plata efectuata",
                                                    color: UIColor(red: 0x16 / 255.0, green: 0xa3 / 255.0, blue: 0x4a / 255.0, alpha: 1)) { [weak self] in
            self?.confirmPayment()
        })
        payControls.addArrangedSubview(actionButton("Anuleaza",
                                                    color: UIColor(red: 0xb9 / 255.0, green: 0x1c / 255.0, blue: 0x1c / 255.0, alpha: 1)) { [weak self] in
            self?.cancelPayment()
        })

        listHost.axis = .vertical
        listHost.spacing = 10
        listHost.translatesAutoresizingMaskIntoConstraints = false

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(listHost)

        let histTitle = UILabel()
        histTitle.text = "Istoric plăți (sesiune)"
        histTitle.textColor = UIColor(red: 0x94 / 255.0, green: 0xa3 / 255.0, blue: 0xb8 / 255.0, alpha: 1)
        histTitle.font = .boldSystemFont(ofSize: 14)
        histTitle.translatesAutoresizingMaskIntoConstraints = false

        historyHost.axis = .vertical
        historyHost.spacing = 2
        historyHost.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(title)
        view.addSubview(banner)
        view.addSubview(payControls)
        view.addSubview(scroll)
        view.addSubview(histTitle)
        view.addSubview(historyHost)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            title.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            banner.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            banner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            banner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            payControls.topAnchor.constraint(equalTo: banner.bottomAnchor, constant: 10),
            payControls.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            payControls.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            payControls.heightAnchor.constraint(equalToConstant: 48),

            scroll.topAnchor.constraint(equalTo: payControls.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            listHost.topAnchor.constraint(equalTo: scroll.topAnchor),
            listHost.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 16),
            listHost.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -16),
            listHost.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            listHost.widthAnchor.constraint(equalTo: scroll.widthAnchor, constant: -32),

            histTitle.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 6),
            histTitle.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            histTitle.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            historyHost.topAnchor.constraint(equalTo: histTitle.bottomAnchor, constant: 4),
            historyHost.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            historyHost.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            historyHost.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
        ])

        renderCards()
        renderHistory()
    }

    private func actionButton(_ title: String, color: UIColor, action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = .boldSystemFont(ofSize: 16)
        b.backgroundColor = color
        b.layer.cornerRadius = 12
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    // MARK: - listă carduri

    private func renderCards() {
        listHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if cards.isEmpty {
            let empty = UILabel()
            empty.text = "Nu există carduri active.\nAșteptăm clienți să se conecteze…"
            empty.numberOfLines = 0
            empty.textAlignment = .center
            empty.textColor = UIColor(red: 0x94 / 255.0, green: 0xa3 / 255.0, blue: 0xb8 / 255.0, alpha: 1)
            empty.font = .systemFont(ofSize: 16)
            listHost.addArrangedSubview(empty)
            return
        }
        for c in cards {
            listHost.addArrangedSubview(buildCardRow(c))
        }
    }

    private func buildCardRow(_ c: AdminCard) -> UIView {
        let wrap = UIView()
        wrap.translatesAutoresizingMaskIntoConstraints = false

        let card = GradientCardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer.cornerRadius = 18
        card.layer.masksToBounds = true
        card.layer.borderWidth = (c.inUse || c.cardId == activeCardId) ? 2 : 1
        card.layer.borderColor = (c.inUse || c.cardId == activeCardId)
            ? UIColor(red: 0x38 / 255.0, green: 0xbd / 255.0, blue: 0xf8 / 255.0, alpha: 1).cgColor
            : UIColor.white.withAlphaComponent(0.2).cgColor
        wrap.addSubview(card)

        let brand = UILabel()
        brand.text = c.label.isEmpty ? "NEXI SISTEMI" : c.label
        brand.textColor = .white
        brand.font = .boldSystemFont(ofSize: 13)
        brand.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(brand)

        let pan = UILabel()
        pan.text = "•••• •••• •••• " + c.last4
        pan.textColor = .white
        pan.font = .monospacedDigitSystemFont(ofSize: 24, weight: .semibold)
        pan.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(pan)

        let holder = UILabel()
        holder.text = (c.owner.isEmpty ? "CARD NFC" : c.owner).uppercased()
        holder.textColor = .white
        holder.font = .boldSystemFont(ofSize: 14)
        holder.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(holder)

        var badgeText = c.present ? "PREZENT" : "ABSENT"
        if c.inUse { badgeText += " · IN UZ" }
        let badge = UILabel()
        badge.text = badgeText
        badge.textColor = c.present ? UIColor(red: 0x0f / 255.0, green: 0x17 / 255.0, blue: 0x2a / 255.0, alpha: 1)
            : UIColor.white.withAlphaComponent(0.85)
        badge.font = .boldSystemFont(ofSize: 10)
        badge.backgroundColor = c.present ? UIColor(red: 0xa7 / 255.0, green: 0xf3 / 255.0, blue: 0xd0 / 255.0, alpha: 1)
            : UIColor.white.withAlphaComponent(0.15)
        badge.textAlignment = .center
        badge.layer.cornerRadius = 8
        badge.layer.masksToBounds = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(badge)

        let under = UIView()
        under.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(under)

        let pin = UILabel()
        pin.text = "PIN " + (c.pin.isEmpty ? "••••" : c.pin)
        pin.textColor = UIColor(red: 0x38 / 255.0, green: 0xbd / 255.0, blue: 0xf8 / 255.0, alpha: 1)
        pin.font = .monospacedDigitSystemFont(ofSize: 16, weight: .bold)
        pin.translatesAutoresizingMaskIntoConstraints = false
        under.addSubview(pin)

        let pay = actionButton("PLĂTEȘTE",
                               color: UIColor(red: 0x16 / 255.0, green: 0xa3 / 255.0, blue: 0x4a / 255.0, alpha: 1)) { [weak self] in
            self?.startPayment(c)
        }
        pay.translatesAutoresizingMaskIntoConstraints = false
        under.addSubview(pay)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: wrap.topAnchor),
            card.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
            card.heightAnchor.constraint(equalToConstant: 150),

            brand.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            brand.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),

            badge.centerYAnchor.constraint(equalTo: brand.centerYAnchor),
            badge.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            badge.widthAnchor.constraint(equalToConstant: 118),
            badge.heightAnchor.constraint(equalToConstant: 20),

            pan.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            pan.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            pan.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -18),

            holder.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            holder.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),

            under.topAnchor.constraint(equalTo: card.bottomAnchor, constant: 6),
            under.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
            under.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
            under.heightAnchor.constraint(equalToConstant: 44),
            under.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),

            pin.centerYAnchor.constraint(equalTo: under.centerYAnchor),
            pin.leadingAnchor.constraint(equalTo: under.leadingAnchor, constant: 6),

            pay.centerYAnchor.constraint(equalTo: under.centerYAnchor),
            pay.trailingAnchor.constraint(equalTo: under.trailingAnchor, constant: -6),
            pay.widthAnchor.constraint(equalToConstant: 130),
            pay.heightAnchor.constraint(equalToConstant: 40),
        ])
        return wrap
    }

    // MARK: - WebSocket

    private func connectWs() {
        guard let url = URL(string: cfg.wsUrl(token: wsToken)) else { return }
        let client = WsClient(url: url)
        ws = client
        client.onEvent = { [weak self] ev in
            guard let self = self else { return }
            switch ev {
            case .open:
                let who = self.username.isEmpty ? self.ownerName : self.username
                self.ws?.send([
                    "type": "hello",
                    "role": "admin",
                    "user": who,
                    "device": UIDevice.current.name
                ])
            case .down:
                break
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
        case "error":
            // token invalid / abonament expirat — ștergem sesiunea și revenim la login
            KeychainStore.deleteToken()
            ws?.stop()
            ws = nil
            onSessionLost?()
        case "cards":
            let arr = (o["cards"] as? [[String: Any]]) ?? []
            cards = arr.map { AdminCard.from($0) }
            renderCards()
        case "card_data":
            activateCard(cardId)
        case "pos_amount":
            showBanner("POS în curs — suma cerută: " + Self.str(o, "amount") + " €")
        case "pos_paid":
            let amount = Self.str(o, "amount")
            addHistory(amount, card: cardFor(activeCardId)?.maskedPan ?? "card")
            showBanner("Plată la POS: " + amount + " €")
            resetActive()
        case "deactivate_card":
            if activeCardId == nil || activeCardId == cardId { resetActive() }
        default:
            break
        }
    }

    private static func str(_ o: [String: Any], _ key: String) -> String {
        if let s = o[key] as? String { return s }
        if let n = o[key] as? NSNumber { return n.stringValue }
        return ""
    }

    private func cardFor(_ cardId: String?) -> AdminCard? {
        guard let cardId = cardId else { return nil }
        return cards.first { $0.cardId == cardId }
    }

    // MARK: - plată

    /// PLĂTEȘTE: mai întâi cerem SUMA, apoi cerem cardul (use_card).
    private func startPayment(_ c: AdminCard) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let alert = UIAlertController(title: "Suma de plată (EUR)",
                                      message: "Card: " + (c.maskedPan.isEmpty ? c.cardId : c.maskedPan)
                                        + "\nIntroduceți suma afișată de POS:",
                                      preferredStyle: .alert)
        alert.addTextField { f in
            f.keyboardType = .decimalPad
            f.placeholder = "ex. 25.50"
        }
        alert.addAction(UIAlertAction(title: "Continuă", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let raw = alert?.textFields?.first?.text ?? ""
            guard let amount = Self.normalizeAmount(raw) else {
                self.showBanner("Sumă invalidă — încercați din nou")
                return
            }
            self.pendingAmount = amount
            self.ws?.send(["type": "use_card", "cardId": c.cardId])
            self.showBanner("Se pregătește… apropiați cardul de POS.\nSuma: " + amount + " €")
        })
        alert.addAction(UIAlertAction(title: "Renunță", style: .cancel))
        present(alert, animated: true)
    }

    /// „25.50” / „25,50” / „25” → „25,50” (format afișat și trimis clientului).
    private static func normalizeAmount(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let v = Double(s), v >= 0, v <= 999_999 else { return nil }
        return String(format: "%.2f", v).replacingOccurrences(of: ".", with: ",")
    }

    private func activateCard(_ cardId: String) {
        activeCardId = cardId
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        var text = "CARD ACTIV — apropiați cardul de POS"
        if !pendingAmount.isEmpty { text += "\nSuma: " + pendingAmount + " €" }
        showBanner(text)
        payControls.isHidden = false
        renderCards()
    }

    /// „Plata efectuata”: anunțăm serverul cu payment_done {cardId, amount}.
    private func confirmPayment() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if let cardId = activeCardId {
            ws?.send(["type": "payment_done", "cardId": cardId, "amount": pendingAmount])
            addHistory(pendingAmount, card: cardFor(cardId)?.maskedPan ?? cardId)
        }
        resetActive()
    }

    /// „Anuleaza”: eliberăm cardul fără plată.
    private func cancelPayment() {
        if let cardId = activeCardId {
            ws?.send(["type": "release_card", "cardId": cardId])
        }
        resetActive()
    }

    private func resetActive() {
        activeCardId = nil
        pendingAmount = ""
        payControls.isHidden = true
        hideBanner()
        renderCards()
    }

    private func showBanner(_ text: String) {
        banner.text = text
        banner.isHidden = false
    }

    private func hideBanner() {
        banner.isHidden = true
        banner.text = ""
    }

    // MARK: - istoric plăți

    private func addHistory(_ amount: String, card: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let line = f.string(from: Date()) + "  •  " + amount + " €  •  " + card
        history.insert(line, at: 0)
        if history.count > 8 { history.removeLast() }
        renderHistory()
    }

    private func renderHistory() {
        historyHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if history.isEmpty {
            let empty = UILabel()
            empty.text = "—"
            empty.textColor = UIColor(red: 0x47 / 255.0, green: 0x55 / 255.0, blue: 0x69 / 255.0, alpha: 1)
            empty.font = .systemFont(ofSize: 14)
            historyHost.addArrangedSubview(empty)
            return
        }
        for line in history {
            let row = UILabel()
            row.text = line
            row.textColor = UIColor(red: 0xa7 / 255.0, green: 0xf3 / 255.0, blue: 0xd0 / 255.0, alpha: 1)
            row.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
            historyHost.addArrangedSubview(row)
        }
    }
}

/// Card cu gradient (stil card bancar) — gradientul se redimensionează la layout.
private final class GradientCardView: UIView {

    private static let palettes: [[UIColor]] = [
        [UIColor(red: 0x1e / 255.0, green: 0x3a / 255.0, blue: 0x8a / 255.0, alpha: 1),
         UIColor(red: 0x0e / 255.0, green: 0xa5 / 255.0, blue: 0xe9 / 255.0, alpha: 1)],
        [UIColor(red: 0x31 / 255.0, green: 0x2e / 255.0, blue: 0x81 / 255.0, alpha: 1),
         UIColor(red: 0x7c / 255.0, green: 0x3a / 255.0, blue: 0xed / 255.0, alpha: 1)],
        [UIColor(red: 0x06 / 255.0, green: 0x4e / 255.0, blue: 0x3b / 255.0, alpha: 1),
         UIColor(red: 0x10 / 255.0, green: 0xb9 / 255.0, blue: 0x81 / 255.0, alpha: 1)],
        [UIColor(red: 0x7c / 255.0, green: 0x2d / 255.0, blue: 0x12 / 255.0, alpha: 1),
         UIColor(red: 0xf5 / 255.0, green: 0x9e / 255.0, blue: 0x0b / 255.0, alpha: 1)],
        [UIColor(red: 0x83 / 255.0, green: 0x18 / 255.0, blue: 0x43 / 255.0, alpha: 1),
         UIColor(red: 0xec / 255.0, green: 0x48 / 255.0, blue: 0x99 / 255.0, alpha: 1)],
    ]

    private let gradient = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let p = GradientCardView.palettes[Int.random(in: 0..<GradientCardView.palettes.count)]
        gradient.colors = p.map { $0.cgColor }
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.insertSublayer(gradient, at: 0)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) nu este folosit") }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
    }
}
