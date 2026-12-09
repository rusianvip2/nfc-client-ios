import Foundation
import Security
import CryptoKit

/// TLS cu pin SHA-256 (model: TlsPin.java din aplicația Android):
/// acceptă DOAR certificatul a cărui amprentă SHA-256 (peste DER) este
/// cea așteptată, fără verificare de nume/SAN — pin-ul pe certificat e mai
/// strict și funcționează cu orice IP sau domeniu.
enum TlsPin {

    /// SHA-256 (hex) al certificatului frunza din C:\ssl\panel\fullchain.pem.
    static let sha256Hex = "85048db9aa8c398e6262b7cde756000b03af95d4f5255f4f72a3474662e4a10d"

    /// Sesiune partajată pentru request-urile HTTP, cu delegate-ul care face pin-ul.
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        return URLSession(configuration: cfg, delegate: PinnedTrustDelegate(), delegateQueue: nil)
    }()

    /// Tratează orice challenge de autentificare:
    /// - server-trust → verifică pin-ul (match = useCredential, altfel cancel);
    /// - alte tipuri → comportamentul implicit (.performDefaultHandling).
    static func handle(_ challenge: URLAuthenticationChallenge,
                       completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        if matchesPin(trust) {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    /// true dacă lanțul conține certificatul cu pinul cunoscut (SHA-256 pe DER).
    static func matchesPin(_ trust: SecTrust) -> Bool {
        var certs: [SecCertificate] = []
        if let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] {
            certs = chain
        } else {
            // fallback pentru SDK-uri fără SecTrustCopyCertificateChain
            let n = SecTrustGetCertificateCount(trust)
            for i in 0..<n {
                if let c = SecTrustGetCertificateAtIndex(trust, i) { certs.append(c) }
            }
        }
        for cert in certs {
            let der = SecCertificateCopyData(cert) as Data
            let digest = SHA256.hash(data: der)
            let hex = digest.map { String(format: "%02x", $0) }.joined()
            if hex.caseInsensitiveCompare(sha256Hex) == .orderedSame {
                return true
            }
        }
        return false
    }
}

/// Delegate pentru sesiunile URLSession fără alt delegate (request-urile HTTP).
final class PinnedTrustDelegate: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        TlsPin.handle(challenge, completionHandler: completionHandler)
    }
}
