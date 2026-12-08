import WebKit

/// WKWebView cu contractul de grafică NfcUI / NfcBridge (identic cu cel din Android):
/// - injectează `window.NfcBridge = { submitPin(pin), ready() }` prin WKUserScript;
///   pagina le apelează direct sau prin `window.webkit.messageHandlers.nfcBridge`;
/// - trimite stările către pagină prin `window.NfcUI.onState(state, data)`.
final class GraphicsWebView: NSObject {

    let webView: WKWebView
    var onSubmitPin: ((String) -> Void)?
    var onReady: (() -> Void)?

    private var lastState = "idle"
    private var lastData = "null"
    private let userContentController = WKUserContentController()

    override init() {
        let script = WKUserScript(source: GraphicsWebView.bridgeScript,
                                  injectionTime: .atDocumentStart,
                                  forMainFrameOnly: true)
        userContentController.addUserScript(script)
        let cfg = WKWebViewConfiguration()
        cfg.userContentController = userContentController
        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        userContentController.add(self, name: "nfcBridge")
        webView.navigationDelegate = self
    }

    deinit {
        userContentController.removeScriptMessageHandler(forName: "nfcBridge")
    }

    func load(html: String) {
        webView.loadHTMLString(html, baseURL: nil)
    }

    /// Trimite starea către grafica HTML (dacă pagina implementează NfcUI.onState).
    func pushState(_ state: String, dataJson: String) {
        lastState = state
        lastData = dataJson.isEmpty ? "null" : dataJson
        let js = "if(window.NfcUI&&window.NfcUI.onState)NfcUI.onState(\(Self.jsQuote(lastState)),\(lastData));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Ghilimelează un string pentru JS (echivalentul JSONObject.quote din Android).
    static func jsQuote(_ s: String) -> String {
        var out = "\""
        for ch in s {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.append(ch)
            }
        }
        return out + "\""
    }

    private static let bridgeScript = """
    window.NfcBridge = {
      submitPin: function(pin) {
        try { window.webkit.messageHandlers.nfcBridge.postMessage({ type: 'submitPin', pin: String(pin) }); } catch (e) {}
      },
      ready: function() {
        try { window.webkit.messageHandlers.nfcBridge.postMessage({ type: 'ready' }); } catch (e) {}
      }
    };
    """
}

extension GraphicsWebView: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        switch body["type"] as? String {
        case "submitPin":
            let pin = (body["pin"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard pin.count >= 3 else { return }
            onSubmitPin?(pin)
        case "ready":
            onReady?()
        default:
            break
        }
    }
}

extension GraphicsWebView: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // pagina e gata — sincronizăm starea curentă (echivalentul onPageFinished din Android)
        pushState(lastState, dataJson: lastData)
    }
}
