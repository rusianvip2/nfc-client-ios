import Foundation
import CryptoKit

/// Configurația aplicației — citită din `config.json` din bundle.
/// Acceptă JSON clar (ca pe Android) sau, dacă fișierul e criptat,
/// AES-256-GCM codat base64 peste formatul combined (nonce 12B || ciphertext || tag 16B),
/// cu cheia derivată SHA-256 din constanta "moviper-nfc-config".
struct AppConfig {

    var serverUrl = ""
    var token = ""
    var role = "client"
    var ownerName = ""
    var graphicsHtml = ""
    /// Limba pentru mesajele native (fallback când nu există grafică HTML). Default: IT.
    var language = "IT"
    var appName = "NFC Client"

    static func load() -> AppConfig {
        guard let url = Bundle.main.url(forResource: "config", withExtension: "json"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else { return AppConfig() }
        return parse(raw)
    }

    static func parse(_ raw: String) -> AppConfig {
        var c = AppConfig()
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.hasPrefix("{") {
            guard let dec = decrypt(text) else { return c }
            text = dec.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = text.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return c }

        c.serverUrl = str(o, "serverUrl").trimmingCharacters(in: .whitespaces)
        c.token = str(o, "token").trimmingCharacters(in: .whitespaces)
        let r = str(o, "role").trimmingCharacters(in: .whitespaces)
        c.role = r.isEmpty ? "client" : r
        c.ownerName = str(o, "ownerName").trimmingCharacters(in: .whitespaces)
        c.graphicsHtml = str(o, "graphicsHtml")
        let lang = str(o, "language").trimmingCharacters(in: .whitespaces)
        c.language = lang.isEmpty ? "IT" : lang.uppercased()
        let name = str(o, "appName").trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { c.appName = name }
        return c
    }

    private static func str(_ o: [String: Any], _ key: String) -> String {
        if let s = o[key] as? String { return s }
        if let n = o[key] as? NSNumber { return n.stringValue }
        return ""
    }

    /// Decriptare AES-256-GCM (CryptoKit) — fallback pentru config criptat.
    static func decrypt(_ b64: String) -> String? {
        let compact = b64
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard let data = Data(base64Encoded: compact), data.count > 28,
              let sealed = try? AES.GCM.SealedBox(combined: data) else { return nil }
        let key = SymmetricKey(data: SHA256.hash(data: Data("moviper-nfc-config".utf8)))
        guard let plain = try? AES.GCM.open(sealed, using: key) else { return nil }
        return String(data: plain, encoding: .utf8)
    }

    /// true dacă mesajele native trebuie afișate în română (altfel italiană — default).
    func isRomanian() -> Bool { language.uppercased() == "RO" }

    /// Transformă http(s)://host în ws(s)://host/ws/nfc?token=...
    func wsUrl(token: String) -> String {
        var u = serverUrl
        if u.hasPrefix("https://") {
            u = "wss://" + u.dropFirst(8)
        } else if u.hasPrefix("http://") {
            u = "ws://" + u.dropFirst(7)
        } else if !u.hasPrefix("ws://") && !u.hasPrefix("wss://") {
            u = "ws://" + u
        }
        while u.hasSuffix("/") { u.removeLast() }
        return u + "/ws/nfc?token=" + token
    }
}
