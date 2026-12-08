import UIKit

/// Punct de intrare — decide ecranul pornit:
/// - dacă există token (salvat în Keychain dintr-un login anterior, sau token din config.json)
///   pornește direct ecranul CLIENT;
/// - altfel afișează ecranul de LOGIN (user + parolă → POST /api/nfc/app/login → Keychain).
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
            let login = LoginViewController(config: cfg) { [weak self] tok, _, user, owner in
                self?.showClient(config: cfg, token: tok, username: user, ownerName: owner)
            }
            win.rootViewController = login
        } else {
            win.rootViewController = ClientViewController(config: cfg, token: token,
                                                          username: "", ownerName: cfg.ownerName)
        }
        win.makeKeyAndVisible()
        return true
    }

    private func showClient(config: AppConfig, token: String, username: String, ownerName: String) {
        guard let win = window else { return }
        UIView.transition(with: win, duration: 0.25, options: .transitionCrossDissolve, animations: {
            win.rootViewController = ClientViewController(config: config, token: token,
                                                          username: username, ownerName: ownerName)
        }, completion: nil)
    }
}
