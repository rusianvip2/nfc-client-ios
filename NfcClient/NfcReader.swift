import CoreNFC
import Foundation

protocol NfcReaderDelegate: AnyObject {
    /// Card detectat și conectat — cardId e UID-ul în hex (orice tip de card).
    func nfcReader(_ reader: NfcReader, didDetectCard cardId: String, atr: String)
    /// Cardul a părăsit câmpul (confirmat: re-polling fără re-detectie a aceluiași UID).
    func nfcReader(_ reader: NfcReader, cardDidLeave cardId: String)
    func nfcReader(_ reader: NfcReader, didFailWithError message: String)
}

/// Cititor NFC generic (CoreNFC — NFCTagReaderSession), echivalentul reader-mode-ului
/// din Android: ISO14443 (NFCMiFare / NFCISO7816), ISO15693 și FeliCa.
///
/// Pe iPhone NU există cititor extern — telefonul citește UID-ul cardurilor fizice
/// pe care utilizatorul le apropie de spate. Prezența cardului e monitorizată printr-un
/// watchdog: comenzi ușoare periodice pe tag-ul conectat; la eroare se dă o a doua șansă
/// (re-polling 2,5 s) — dacă același UID nu revine, se anunță plecarea cardului.
final class NfcReader: NSObject, NFCTagReaderSessionDelegate {

    weak var delegate: NfcReaderDelegate?

    /// Mesajul afișat în sheet-ul de sistem NFC.
    var alertMessage = "Țineți cardul lângă telefon" {
        didSet { session?.alertMessage = alertMessage }
    }

    private var session: NFCTagReaderSession?
    private var connectedTag: NFCTag?
    private var currentCardId: String?
    private var pollingWanted = false
    private var pingTimer: DispatchSourceTimer?
    private var graceItem: DispatchWorkItem?

    private static let pingInterval: Double = 0.7
    private static let graceSeconds: Double = 2.5

    // MARK: - control polling

    func setPolling(_ on: Bool) {
        pollingWanted = on
        if on { startSession() } else { stopSession() }
    }

    private func startSession() {
        guard pollingWanted, session == nil, NFCTagReaderSession.readingAvailable,
              let s = NFCTagReaderSession(pollingOption: [.iso14443, .iso15693], delegate: self, queue: nil) else { return }
        s.alertMessage = alertMessage
        session = s
        s.begin()
    }

    private func stopSession() {
        session?.invalidate()
        session = nil
        connectedTag = nil
        stopPing()
        cancelGrace()
    }

    // MARK: - NFCTagReaderSession.Delegate

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let tag = tags.first else { return }
        session.connect(to: tag) { [weak self] error in
            guard let self = self else { return }
            if error != nil {
                session.restartPolling()
                return
            }
            var uid: Data?
            var atr = ""
            switch tag {
            case let t as NFCMiFareTag:
                uid = t.identifier
                atr = Self.hex(t.historicalBytes ?? Data())
            case let t as NFCISO7816Tag:
                uid = t.identifier
                atr = Self.hex(t.historicalBytes ?? Data())
            case let t as NFCISO15693Tag:
                uid = t.identifier
            case let t as NFCFeliCaTag:
                uid = t.currentIDm
            default:
                session.restartPolling()
                return
            }
            let cardId = Self.hex(uid ?? Data())
            guard !cardId.isEmpty else {
                session.restartPolling()
                return
            }
            let same = (cardId == self.currentCardId)
            self.connectedTag = tag
            self.currentCardId = cardId
            self.cancelGrace()
            if !same {
                self.delegate?.nfcReader(self, didDetectCard: cardId, atr: atr)
            }
            self.startPing()
        }
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: any Error) {
        self.session = nil
        connectedTag = nil
        stopPing()
        let code = (error as? NFCReaderError)?.code
        let benign = code == .readerErrorUnsupportedFeature
            || code == .readerSessionInvalidationErrorSessionTimeout
            || code == .readerSessionInvalidationErrorUserCanceled
        if !benign {
            delegate?.nfcReader(self, didFailWithError: error.localizedDescription)
        }
        guard pollingWanted else { return }
        // sesiunea se închide automat după o eroare — o repornim
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.startSession()
        }
    }

    // MARK: - watchdog prezență card

    private func startPing() {
        stopPing()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + Self.pingInterval, repeating: Self.pingInterval)
        t.setEventHandler { [weak self] in self?.ping() }
        pingTimer = t
        t.resume()
    }

    private func stopPing() {
        pingTimer?.cancel()
        pingTimer = nil
    }

    private func ping() {
        guard let tag = connectedTag else { return }
        switch tag {
        case let t as NFCMiFareTag:
            // GET_VERSION (0x60) — răspuns pe DESFire/Ultralight; pe Classic poate da eroare,
            // dar „a doua șansă” prin re-polling acoperă cazul.
            t.sendMiFareCommand(commandPacket: Data([0x60])) { [weak self] _, error in self?.pingFailed(error) }
        case let t as NFCISO7816Tag:
            guard let apdu = NFCISO7816APDU(data: Data([0x00, 0xA4, 0x00, 0x00, 0x00])) else { return }
            t.sendCommand(apdu: apdu) { [weak self] _, _, _, error in self?.pingFailed(error) }
        case let t as NFCISO15693Tag:
            t.readSingleBlock(requestFlags: .highDataRate, blockNumber: 0) { [weak self] _, error in self?.pingFailed(error) }
        default:
            break
        }
    }

    /// Ping-ul a eșuat — cardul e posibil plecat. Repornim polling-ul și așteptăm:
    /// dacă același card e re-detectat în perioada de grație, rămâne „prezent”.
    private func pingFailed(_ error: Error?) {
        guard error != nil, connectedTag != nil, graceItem == nil else { return }
        beginGrace()
    }

    private func beginGrace() {
        stopPing()
        session?.restartPolling()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let gone = self.currentCardId
            self.currentCardId = nil
            self.connectedTag = nil
            self.graceItem = nil
            if let gone = gone {
                self.delegate?.nfcReader(self, cardDidLeave: gone)
            }
        }
        graceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.graceSeconds, execute: item)
    }

    private func cancelGrace() {
        graceItem?.cancel()
        graceItem = nil
    }

    // MARK: - utilitare

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }
}
