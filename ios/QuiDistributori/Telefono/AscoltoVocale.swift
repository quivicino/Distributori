import AVFoundation
import Speech
import WebKit

/// Riconoscimento vocale per la web app: dopo «Ti porto lì?» la pagina chiama
/// `window.webkit.messageHandlers.quiCarAscolta.postMessage("ascolta")` e riceve il testo
/// ascoltato (vuoto se non ha sentito niente o se manca il permesso).
/// Serve perché dentro un'app iOS la pagina non ha il riconoscimento vocale del browser.
final class AscoltoVocale: NSObject, WKScriptMessageHandlerWithReply {
    /// Uno solo per tutta l'app: lo usano la web app e i comandi (PercorsoInApp).
    static let condiviso = AscoltoVocale()

    /// Ascolta una risposta e restituisce il testo (vuoto se non ha sentito niente o manca il permesso).
    @MainActor
    func ascoltaUnaVolta() async -> String {
        await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            autorizza { ok in
                guard ok else { return c.resume(returning: "") }
                self.ascolta { testo in c.resume(returning: testo) }
            }
        }
    }

    private var motore: AVAudioEngine?
    private var richiesta: SFSpeechAudioBufferRecognitionRequest?
    private var compito: SFSpeechRecognitionTask?
    private var risposta: ((String) -> Void)?
    private var ultimo = ""
    private var timerFine: Timer?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        autorizza { ok in
            guard ok else { return replyHandler("", nil) }
            self.ascolta { testo in replyHandler(testo, nil) }
        }
    }

    private func autorizza(_ fatto: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { stato in
            guard stato == .authorized else { return DispatchQueue.main.async { fatto(false) } }
            AVAudioSession.sharedInstance().requestRecordPermission { ok in
                DispatchQueue.main.async { fatto(ok) }
            }
        }
    }

    private func ascolta(_ fine: @escaping (String) -> Void) {
        finisci()   // un ascolto alla volta
        guard let riconoscitore = SFSpeechRecognizer(locale: Locale(identifier: "it-IT")), riconoscitore.isAvailable else {
            return fine("")
        }
        let sessione = AVAudioSession.sharedInstance()
        let motore = AVAudioEngine()
        let richiesta = SFSpeechAudioBufferRecognitionRequest()
        richiesta.shouldReportPartialResults = true
        do {
            try sessione.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try sessione.setActive(true)
            let ingresso = motore.inputNode
            ingresso.installTap(onBus: 0, bufferSize: 1024, format: ingresso.outputFormat(forBus: 0)) { buffer, _ in
                richiesta.append(buffer)
            }
            motore.prepare()
            try motore.start()
        } catch {
            return fine("")
        }
        self.motore = motore
        self.richiesta = richiesta
        self.risposta = fine
        self.ultimo = ""
        compito = riconoscitore.recognitionTask(with: richiesta) { [weak self] risultato, errore in
            DispatchQueue.main.async {
                guard let self else { return }
                if let risultato {
                    self.ultimo = risultato.bestTranscription.formattedString
                    // appena hai detto qualcosa, si chiude dopo un attimo di silenzio
                    self.programmaFine(dopo: risultato.isFinal ? 0 : 1.2)
                }
                if errore != nil { self.finisci() }
            }
        }
        programmaFine(dopo: 6)   // nessuna risposta: si smette di ascoltare
    }

    private func programmaFine(dopo secondi: TimeInterval) {
        timerFine?.invalidate()
        timerFine = Timer.scheduledTimer(withTimeInterval: secondi, repeats: false) { [weak self] _ in self?.finisci() }
    }

    private func finisci() {
        timerFine?.invalidate()
        timerFine = nil
        if let motore {
            motore.stop()
            motore.inputNode.removeTap(onBus: 0)
        }
        richiesta?.endAudio()
        compito?.cancel()
        motore = nil
        richiesta = nil
        compito = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let r = risposta
        risposta = nil
        r?(ultimo)
    }
}
