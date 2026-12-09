import Foundation

/// Client WebSocket (URLSessionWebSocketTask) cu reconectare automată la 5 s
/// și heartbeat la 20 s — același protocol JSON ca pe Android.
/// Callback-urile sosesc pe main queue.
///
/// Headerul `bypass-tunnel-reminder: 1` e trimis la handshake, pentru compatibilitate
/// cu tuneluri (localtunnel / ngrok / cloudflared) care altfel afișează pagina de reminder.
final class WsClient: NSObject, URLSessionWebSocketDelegate {

    enum Event { case open, down, message(String) }
    var onEvent: ((Event) -> Void)?

    private let url: URL
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var want = false
    private var downFired = false
    private var retryItem: DispatchWorkItem?
    private var heartbeatItem: DispatchWorkItem?

    private static let retrySeconds: Double = 5
    private static let heartbeatSeconds: Double = 20

    init(url: URL) {
        self.url = url
        super.init()
    }

    func start() {
        want = true
        connect()
    }

    func stop() {
        want = false
        retryItem?.cancel()
        heartbeatItem?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    var isOpen: Bool { task?.state == .running }

    func send(_ json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let text = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(text)) { _ in }
    }

    // MARK: - intern

    private func connect() {
        guard want else { return }
        downFired = false
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        session = s
        var request = URLRequest(url: url)
        request.setValue("1", forHTTPHeaderField: "bypass-tunnel-reminder")
        let t = s.webSocketTask(with: request)
        task = t
        t.resume()
        receive(t)
    }

    private func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            guard let self = self, self.task === t else { return }
            switch result {
            case .success(let msg):
                if let text = Self.text(of: msg) {
                    DispatchQueue.main.async {
                        guard self.want else { return }
                        self.onEvent?(.message(text))
                    }
                }
                self.receive(t)
            case .failure:
                break // didCompleteWithError / didClose urmează
            }
        }
    }

    private static func text(of msg: URLSessionWebSocketTask.Message) -> String? {
        switch msg {
        case .string(let s): return s
        case .data(let d): return String(data: d, encoding: .utf8)
        @unknown default: return nil
        }
    }

    private func handleDown() {
        guard want, !downFired else { return }
        downFired = true
        heartbeatItem?.cancel()
        task = nil
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.want else { return }
            self.onEvent?(.down)
        }
        scheduleRetry()
    }

    private func scheduleRetry() {
        retryItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.connect() }
        retryItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retrySeconds, execute: item)
    }

    private func scheduleHeartbeat() {
        heartbeatItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.want, self.isOpen else { return }
            self.send(["type": "heartbeat"])
            self.scheduleHeartbeat()
        }
        heartbeatItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.heartbeatSeconds, execute: item)
    }

    // MARK: - URLSessionDelegate (TLS pin — model TlsPin.java din Android)

    /// Handshake-ul WebSocket trece prin același pin SHA-256: se acceptă doar
    /// certificatul panoului, indiferent de IP/domeniu (SAN-ul nu e verificat).
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        TlsPin.handle(challenge, completionHandler: completionHandler)
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol protocol: String?) {
        guard want, webSocketTask === task else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.want else { return }
            self.scheduleHeartbeat()
            self.onEvent?(.open)
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        guard webSocketTask === task else { return }
        handleDown()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let t = task as? URLSessionWebSocketTask, t === self.task else { return }
        handleDown()
    }
}
