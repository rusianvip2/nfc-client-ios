import UIKit

/// Punct de intrare — decide ecranul pornit după rolul din config.json:
/// - dacă există token (salvat în Keychain dintr-un login anterior, sau token din config.json)
///   pornește direct ecranul rolului (CLIENT sau ADMIN);
/// - altfel afișează ecranul de LOGIN (user + parolă → POST /api/nfc/app/login → Keychain),
///   iar rolul primit de la server decide ecranul următor.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let cfg = AppConfig.load()

        let win = UIWindow(frame: UIScreen.main.bounds)
        win.backgroundColor = UIColor(red: 0x0f / 255.0, green: 0x17 / 255.0, blue: 0x2a / 255.0, alpha: 1)
        window = win

        // tokenul din login (Keychain) are prioritate; altfel tokenul din config.json
        let saved = KeychainStore.loadToken()
        let token = saved.isEmpty ? cfg.token : saved

        if token.isEmpty {
            win.rootViewController = makeLogin(config: cfg)
        } else {
            win.rootViewController = makeRoot(config: cfg, token: token, role: cfg.role,
                                              username: "", ownerName: cfg.ownerName)
        }
        win.makeKeyAndVisible()
        return true
    }

    private func makeLogin(config: AppConfig) -> LoginViewController {
        return LoginViewController(config: config) { [weak self] tok, role, user, owner in
            guard let self = self, let win = self.window else { return }
            let effective = role.isEmpty ? config.role : role
            UIView.transition(with: win, duration: 0.25, options: .transitionCrossDissolve, animations: {
                win.rootViewController = self.makeRoot(config: config, token: tok, role: effective,
                                                       username: user, ownerName: owner)
            }, completion: nil)
        }
    }

    /// Ecranul rolului: ADMIN → lista de carduri + plată manuală, altfel CLIENT.
    private func makeRoot(config: AppConfig, token: String, role: String,
                          username: String, ownerName: String) -> UIViewController {
        if role.lowercased() == "admin" {
            let admin = AdminViewController(config: config, token: token,
                                            username: username, ownerName: ownerName)
            admin.onSessionLost = { [weak self] in
                guard let self = self, let win = self.window else { return }
                UIView.transition(with: win, duration: 0.25, options: .transitionCrossDissolve, animations: {
                    win.rootViewController = self.makeLogin(config: config)
                }, completion: nil)
            }
            return admin
        }
        return ClientViewController(config: config, token: token,
                                    username: username, ownerName: ownerName)
    }
}
