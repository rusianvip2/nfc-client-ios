import UIKit

/// Ecran de LOGIN (user + parolă) — dark, gradient, câmpuri rotunjite.
/// POST <serverUrl>/api/nfc/app/login  body {"username","password"} →
///   200 {ok,token,role,username,ownerName} | {error}.
/// La succes tokenul se salvează în Keychain și se apelează onSuccess.
final class LoginViewController: UIViewController {

    private let cfg: AppConfig
    /// (token, role, username, ownerName)
    private let onSuccess: (String, String, String, String) -> Void

    private var userField: UITextField!
    private var passField: UITextField!
    private var errorLabel: UILabel!
    private var loginButton: UIButton!
    private var spinner: UIActivityIndicatorView!
    private var busy = false

    init(config: AppConfig, onSuccess: @escaping (String, String, String, String) -> Void) {
        self.cfg = config
        self.onSuccess = onSuccess
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) nu este folosit") }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildUi()
    }

    // MARK: - limba telefonului (ro/it/es/en, fallback it)

    private func lang() -> String {
        let p = Locale.preferredLanguages.first ?? "it"
        let l = String(p.prefix(2)).lowercased()
        return ["ro", "it", "es", "en"].contains(l) ? l : "it"
    }

    private func t(_ key: String) -> String {
        switch (key, lang()) {
        case ("subtitle", "ro"): return "Autentificare utilizator"
        case ("subtitle", "es"): return "Autenticación de usuario"
        case ("subtitle", "en"): return "User authentication"
        case ("subtitle", _): return "Autenticazione utente"
        case ("user", "ro"): return "Utilizator"
        case ("user", "es"): return "Usuario"
        case ("user", "en"): return "User"
        case ("user", _): return "Utente"
        case ("pass", "ro"): return "Parolă"
        case ("pass", "es"): return "Contraseña"
        case ("pass", "en"): return "Password"
        case ("pass", _): return "Password"
        case ("btn", "ro"): return "CONECTARE"
        case ("btn", "es"): return "CONECTAR"
        case ("btn", "en"): return "CONNECT"
        case ("btn", _): return "CONNETTI"
        case ("errEmpty", "ro"): return "Introduceți utilizatorul și parola."
        case ("errEmpty", "es"): return "Introduce el usuario y la contraseña."
        case ("errEmpty", "en"): return "Enter username and password."
        case ("errEmpty", _): return "Inserisci utente e password."
        case ("errServer", "ro"): return "Server inaccesibil. Verificați conexiunea."
        case ("errServer", "es"): return "Servidor inaccesible. Comprueba la conexión."
        case ("errServer", "en"): return "Server unreachable. Check your connection."
        case ("errServer", _): return "Server non raggiungibile. Controlla la connessione."
        case ("errInvalid", "ro"): return "Răspuns server invalid."
        case ("errInvalid", "es"): return "Respuesta del servidor no válida."
        case ("errInvalid", "en"): return "Invalid server response."
        case ("errInvalid", _): return "Risposta del server non valida."
        case ("errAuth", "ro"): return "Autentificare eșuată."
        case ("errAuth", "es"): return "Autenticación fallida."
        case ("errAuth", "en"): return "Authentication failed."
        case ("errAuth", _): return "Autenticazione fallita."
        case ("errSub", "ro"): return "Abonament expirat sau dezactivat."
        case ("errSub", "es"): return "Suscripción caducada o desactivada."
        case ("errSub", "en"): return "Subscription expired or deactivated."
        case ("errSub", _): return "Abbonamento scaduto o disattivato."
        case ("footer", "ro"): return "Sistem de plată NFC"
        case ("footer", "es"): return "Sistema de pago NFC"
        case ("footer", "en"): return "NFC Payment System"
        case ("footer", _): return "Sistema di pagamento NFC"
        default: return key
        }
    }

    // MARK: - UI

    private func buildUi() {
        let gradient = CAGradientLayer()
        gradient.colors = [
            UIColor(red: 0x0b / 255.0, green: 0x10 / 255.0, blue: 0x20 / 255.0, alpha: 1).cgColor,
            UIColor(red: 0x0f / 255.0, green: 0x17 / 255.0, blue: 0x2a / 255.0, alpha: 1).cgColor,
            UIColor(red: 0x02 / 255.0, green: 0x06 / 255.0, blue: 0x17 / 255.0, alpha: 1).cgColor
        ]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        view.layer.insertSublayer(gradient, at: 0)
        gradient.frame = view.bounds
        gradient.frame.origin = .zero
        DispatchQueue.main.async { gradient.frame = self.view.layer.bounds }

        // ── logo: iconul REAL al aplicatiei (setat la build), colturi rotunjite ──
        let logo = UIImageView()
        var icon = UIImage(named: "appicon")
        if icon == nil, let p = Bundle.main.path(forResource: "appicon", ofType: "png"),
           let im = UIImage(contentsOfFile: p) { icon = im }
        if let im = icon {
            logo.image = im
            logo.contentMode = .scaleAspectFit
        } else {
            // fallback: cerc cu initiala numelui aplicatiei
            let letter = UILabel()
            letter.text = String(cfg.appName.prefix(1)).uppercased()
            letter.textColor = .white
            letter.font = .boldSystemFont(ofSize: 34)
            letter.textAlignment = .center
            letter.frame = CGRect(x: 0, y: 0, width: 84, height: 84)
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 84, height: 84))
            logo.image = renderer.image { ctx in
                UIColor(red: 0x0a / 255.0, green: 0xa2 / 255.0, blue: 0xc0 / 255.0, alpha: 1).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 84, height: 84))
                letter.draw(CGRect(x: 0, y: 0, width: 84, height: 84))
            }
        }
        logo.layer.cornerRadius = 20
        logo.layer.masksToBounds = true
        logo.backgroundColor = UIColor(red: 0x0f / 255.0, green: 0x17 / 255.0, blue: 0x2a / 255.0, alpha: 1)
        logo.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(logo)

        let title = UILabel()
        title.text = cfg.appName
        title.textColor = .white
        title.font = .boldSystemFont(ofSize: 24)
        title.textAlignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(title)

        let subtitle = UILabel()
        subtitle.text = t("subtitle")
        subtitle.textColor = UIColor(red: 0x94 / 255.0, green: 0xa3 / 255.0, blue: 0xb8 / 255.0, alpha: 1)
        subtitle.font = .systemFont(ofSize: 14)
        subtitle.textAlignment = .center
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(subtitle)

        userField = field(placeholder: t("user"), secure: false)
        passField = field(placeholder: t("pass"), secure: true)
        view.addSubview(userField)
        view.addSubview(passField)

        errorLabel = UILabel()
        errorLabel.textColor = UIColor(red: 0xf8 / 255.0, green: 0x71 / 255.0, blue: 0x71 / 255.0, alpha: 1)
        errorLabel.font = .systemFont(ofSize: 14)
        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 2
        errorLabel.isHidden = true
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(errorLabel)

        loginButton = UIButton(type: .system)
        loginButton.setTitle(t("btn"), for: .normal)
        loginButton.setTitleColor(.white, for: .normal)
        loginButton.titleLabel?.font = .boldSystemFont(ofSize: 16)
        loginButton.backgroundColor = UIColor(red: 0x0a / 255.0, green: 0xa2 / 255.0, blue: 0xc0 / 255.0, alpha: 1)
        loginButton.layer.cornerRadius = 14
        loginButton.translatesAutoresizingMaskIntoConstraints = false
        loginButton.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        view.addSubview(loginButton)

        spinner = UIActivityIndicatorView(style: .medium)
        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        let footer = UILabel()
        footer.text = t("footer")
        footer.textColor = UIColor(red: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8b / 255.0, alpha: 1)
        footer.font = .systemFont(ofSize: 13)
        footer.textAlignment = .center
        footer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footer)

        NSLayoutConstraint.activate([
            logo.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 64),
            logo.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            logo.widthAnchor.constraint(equalToConstant: 84),
            logo.heightAnchor.constraint(equalToConstant: 84),

            title.topAnchor.constraint(equalTo: logo.bottomAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            title.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),

            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(equalTo: title.trailingAnchor),

            userField.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 28),
            userField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            userField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            userField.heightAnchor.constraint(equalToConstant: 52),

            passField.topAnchor.constraint(equalTo: userField.bottomAnchor, constant: 10),
            passField.leadingAnchor.constraint(equalTo: userField.leadingAnchor),
            passField.trailingAnchor.constraint(equalTo: userField.trailingAnchor),
            passField.heightAnchor.constraint(equalToConstant: 52),

            errorLabel.topAnchor.constraint(equalTo: passField.bottomAnchor, constant: 10),
            errorLabel.leadingAnchor.constraint(equalTo: userField.leadingAnchor, constant: 8),
            errorLabel.trailingAnchor.constraint(equalTo: userField.trailingAnchor, constant: -8),

            loginButton.topAnchor.constraint(equalTo: errorLabel.bottomAnchor, constant: 8),
            loginButton.leadingAnchor.constraint(equalTo: userField.leadingAnchor),
            loginButton.trailingAnchor.constraint(equalTo: userField.trailingAnchor),
            loginButton.heightAnchor.constraint(equalToConstant: 52),

            spinner.topAnchor.constraint(equalTo: loginButton.bottomAnchor, constant: 16),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),

            footer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            footer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
    }

    private func field(placeholder: String, secure: Bool) -> UITextField {
        let f = UITextField()
        f.placeholder = placeholder
        f.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: UIColor(red: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8b / 255.0, alpha: 1)])
        f.textColor = .white
        f.font = .systemFont(ofSize: 16)
        f.backgroundColor = UIColor(red: 0x1e / 255.0, green: 0x29 / 255.0, blue: 0x3b / 255.0, alpha: 1)
        f.layer.cornerRadius = 14
        f.autocorrectionType = .no
        f.autocapitalizationType = .none
        f.isSecureTextEntry = secure
        f.returnKeyType = secure ? .done : .next
        f.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 18, height: 1))
        f.leftViewMode = .always
        f.translatesAutoresizingMaskIntoConstraints = false
        f.addAction(UIAction { [weak self] _ in
            if !secure { self?.passField.becomeFirstResponder() }
        }, for: .editingDidEndOnExit)
        if secure {
            f.addAction(UIAction { [weak self] _ in self?.submit() }, for: .editingDidEndOnExit)
        }
        return f
    }

    private func showError(_ msg: String) {
        errorLabel.text = msg
        errorLabel.isHidden = false
    }

    private func setBusy(_ b: Bool) {
        busy = b
        loginButton.isEnabled = !b
        loginButton.alpha = b ? 0.6 : 1
        if b { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    // MARK: - login

    private func submit() {
        guard !busy else { return }
        let u = (userField.text ?? "").trimmingCharacters(in: .whitespaces)
        let p = passField.text ?? ""
        if u.isEmpty || p.isEmpty {
            showError(t("errEmpty"))
            return
        }
        errorLabel.isHidden = true
        setBusy(true)
        login(username: u, password: p) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.setBusy(false)
                switch result {
                case .failure:
                    self.showError(self.t("errServer"))
                case .success(let o):
                    self.handleResponse(o, fallbackUser: u)
                }
            }
        }
    }

    private func handleResponse(_ o: [String: Any], fallbackUser: String) {
        if (o["ok"] as? Bool) == true {
            let token = Self.str(o, "token")
            guard !token.isEmpty else {
                showError(t("errInvalid"))
                return
            }
            let role = Self.str(o, "role")
            let name = Self.str(o, "username")
            let username = name.isEmpty ? fallbackUser : name
            let owner = Self.str(o, "ownerName")
            KeychainStore.saveToken(token)
            onSuccess(token, role, username, owner)
        } else {
            var err = Self.str(o, "error")
            if err.isEmpty { err = t("errAuth") }
            if err.contains("expirat") || err.contains("dezactivat") || err.contains("scaduto")
                || err.contains("caducada") || err.contains("expired") {
                err = t("errSub")
            }
            showError(err)
        }
    }

    private static func str(_ o: [String: Any], _ key: String) -> String {
        if let s = o[key] as? String { return s }
        if let n = o[key] as? NSNumber { return n.stringValue }
        return ""
    }

    /// POST /api/nfc/app/login — header `bypass-tunnel-reminder: 1` pentru tuneluri
    /// (localtunnel etc. care altfel răspund cu pagina de reminder).
    private func login(username: String, password: String,
                       completion: @escaping (Result<[String: Any], Error>) -> Void) {
        var base = cfg.serverUrl
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/api/nfc/app/login") else {
            completion(.failure(NSError(domain: "NfcLogin", code: -1,
                                        userInfo: [NSLocalizedDescriptionKey: "serverUrl invalid"])))
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "bypass-tunnel-reminder")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["username": username, "password": password])
        URLSession.shared.dataTask(with: req) { data, _, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            guard let data = data,
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                completion(.failure(NSError(domain: "NfcLogin", code: -2,
                                            userInfo: [NSLocalizedDescriptionKey: "răspuns invalid"])))
                return
            }
            completion(.success(o))
        }.resume()
    }
}
