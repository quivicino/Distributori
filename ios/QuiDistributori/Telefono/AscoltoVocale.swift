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
        chiudi()   // un ascolto alla volta
        guard let riconoscitore = SFSpeechRecognizer(locale: Locale(identifier: "it-IT")), riconoscitore.isAvailable else {
            return fine("")
        }
        let sessione = AVAudioSession.sharedInstance()
        let motore = AVAudioEngine()
        let richiesta = SFSpeechAudioBufferRecognitionRequest()
        richiesta.shouldReportPartialResults = true
        // Le risposte brevi («sì», «no») si perdono facilmente: le suggeriamo al riconoscitore
        richiesta.contextualStrings = ["sì", "si", "no", "certo", "ok", "vai", "portami"]
        richiesta.taskHint = .confirmation
        do {
            try sessione.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker])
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
                guard let self, self.richiesta === richiesta || self.inChiusura === richiesta else { return }
                if let risultato {
                    self.ultimo = risultato.bestTranscription.formattedString
                    if risultato.isFinal { return self.consegna() }
                    // appena hai detto qualcosa, si chiude dopo un attimo di silenzio
                    self.programmaFine(dopo: 1.2)
                }
                if errore != nil { self.consegna() }
            }
        }
        programmaFine(dopo: 8)   // nessuna risposta: si smette di ascoltare
    }

    private var inChiusura: SFSpeechAudioBufferRecognitionRequest?

    private func programmaFine(dopo secondi: TimeInterval) {
        timerFine?.invalidate()
        timerFine = Timer.scheduledTimer(withTimeInterval: secondi, repeats: false) { [weak self] _ in self?.smettiDiAscoltare() }
    }

    /// Spegne il microfono ma lascia al riconoscitore un secondo e mezzo per dare il risultato finale:
    /// con una parola corta come «sì» spesso arriva solo adesso (prima si buttava via e la risposta era vuota).
    private func smettiDiAscoltare() {
        timerFine?.invalidate()
        guard let richiesta else { return consegna() }
        spegniMicrofono()
        richiesta.endAudio()
        inChiusura = richiesta
        self.richiesta = nil
        timerFine = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in self?.consegna() }
    }

    private func spegniMicrofono() {
        if let motore {
            motore.stop()
            motore.inputNode.removeTap(onBus: 0)
        }
        motore = nil
    }

    /// Consegna quello che ha sentito e libera tutto.
    private func consegna() {
        timerFine?.invalidate()
        timerFine = nil
        spegniMicrofono()
        richiesta?.endAudio()
        compito?.cancel()
        richiesta = nil
        inChiusura = nil
        compito = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let r = risposta
        risposta = nil
        r?(ultimo)
    }

    /// Interrompe un ascolto ancora in corso (ne sta partendo un altro).
    private func chiudi() { if risposta != nil || compito != nil { consegna() } }
}
