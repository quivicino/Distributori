import AppIntents
import AVFoundation
import CoreLocation
import MapKit
import UIKit

// Azioni per Comandi Rapidi e Siri: "Distributore più economico" e "Distributore più vicino".
// Usano la posizione attuale, le scelte dell'app (carburante, self/servito, raggio) e gli
// stessi prezzi della web app. Siri legge nome, indirizzo, prezzo e distanza, chiede
// "Ti porto lì?" e, se rispondi sì, apre il navigatore (Google Maps se c'è, altrimenti Mappe).

/// Carburante scelto nel comando; se manca si usa quello impostato nell'app.
enum CarburanteComando: String, AppEnum {
    case benzina, gasolio, gpl, metano

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Carburante"
    static var caseDisplayRepresentations: [CarburanteComando: DisplayRepresentation] = [
        .benzina: "Benzina", .gasolio: "Gasolio", .gpl: "GPL", .metano: "Metano"
    ]

    var carburante: Carburante {
        switch self {
        case .benzina: return .benzina
        case .gasolio: return .gasolio
        case .gpl: return .gpl
        case .metano: return .metano
        }
    }
}

/// Quale navigatore aprire dopo il "sì".
enum NavigatoreComando: String, AppEnum {
    case automatico, googleMaps, mappe

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Navigatore"
    static var caseDisplayRepresentations: [NavigatoreComando: DisplayRepresentation] = [
        .automatico: "Google Maps se c'è, altrimenti Mappe",
        .googleMaps: "Google Maps",
        .mappe: "Mappe di Apple"
    ]
}

struct DistributorePiuEconomico: AppIntent {
    static var title: LocalizedStringResource = "Distributore più economico"
    static var description = IntentDescription("Trova il distributore più economico vicino a te, ti dice prezzo e distanza e ti chiede se portarti lì.")

    @Parameter(title: "Carburante")
    var carburante: CarburanteComando?

    /// Siri legge da sola le risposte solo quando la chiami con la voce: lanciato da Comandi Rapidi
    /// o da un tocco, il comando resta muto. Con questa opzione l'app legge lei frase e domanda.
    @Parameter(title: "Leggi ad alta voce", default: true)
    var leggi: Bool

    @Parameter(title: "Navigatore", default: .automatico)
    var navigatore: NavigatoreComando

    init() {}

    init(leggi: Bool) { self.leggi = leggi }

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> & OpensIntent {
        try await RicercaComando.trovaEPorta(carburante: carburante?.carburante, piuVicino: false, leggi: leggi, navigatore: navigatore) { dialogo in
            try await requestConfirmation(result: .result(dialog: dialogo), confirmationActionName: .go)
        }
    }
}

struct DistributorePiuVicino: AppIntent {
    static var title: LocalizedStringResource = "Distributore più vicino"
    static var description = IntentDescription("Trova il distributore più vicino a te che ha il prezzo del carburante scelto e ti chiede se portarti lì.")

    @Parameter(title: "Carburante")
    var carburante: CarburanteComando?

    /// Siri legge da sola le risposte solo quando la chiami con la voce: lanciato da Comandi Rapidi
    /// o da un tocco, il comando resta muto. Con questa opzione l'app legge lei frase e domanda.
    @Parameter(title: "Leggi ad alta voce", default: true)
    var leggi: Bool

    @Parameter(title: "Navigatore", default: .automatico)
    var navigatore: NavigatoreComando

    init() {}

    init(leggi: Bool) { self.leggi = leggi }

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> & OpensIntent {
        try await RicercaComando.trovaEPorta(carburante: carburante?.carburante, piuVicino: true, leggi: leggi, navigatore: navigatore) { dialogo in
            try await requestConfirmation(result: .result(dialog: dialogo), confirmationActionName: .go)
        }
    }
}

/// Apre il navigatore verso un punto. Lo usano le due azioni dopo il "sì" a "Ti porto lì?".
struct NavigaAlDistributore: AppIntent {
    static var title: LocalizedStringResource = "Naviga al distributore"
    static var description = IntentDescription("Apre Google Maps (se c'è) o Mappe con il percorso in auto.")
    static var openAppWhenRun = true

    @Parameter(title: "Latitudine")
    var latitudine: Double

    @Parameter(title: "Longitudine")
    var longitudine: Double

    init() {}

    @Parameter(title: "Navigatore", default: .automatico)
    var navigatore: NavigatoreComando

    init(latitudine: Double, longitudine: Double, navigatore: NavigatoreComando) {
        self.latitudine = latitudine
        self.longitudine = longitudine
        self.navigatore = navigatore
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let coordinate = "\(latitudine),\(longitudine)"
        let haGoogle = UIApplication.shared.canOpenURL(URL(string: "comgooglemaps://")!)
        if navigatore != .mappe && haGoogle {
            // Link di Google Maps con dir_action=navigate: parte subito la navigazione dalla
            // posizione attuale, senza dover toccare "Avvia". Lo schema comgooglemaps:// apre
            // solo l'anteprima del percorso, quindi resta come riserva.
            let naviga = URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(coordinate)&travelmode=driving&dir_action=navigate")!
            if await UIApplication.shared.open(naviga, options: [.universalLinksOnly: true]) { return .result() }
            await UIApplication.shared.open(URL(string: "comgooglemaps://?daddr=\(coordinate)&directionsmode=driving")!)
            return .result()
        }
        // Senza Google Maps: Mappe di Apple con il percorso in auto.
        let arrivo = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: latitudine, longitude: longitudine)))
        arrivo.name = "Distributore"
        arrivo.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
        return .result()
    }
}

/// Le frasi per Siri e i comandi che compaiono da soli nell'app Comandi Rapidi.
struct ComandiQuiCar: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: DistributorePiuEconomico(leggi: false),
            phrases: [
                "Distributore economico con \(.applicationName)",
                "Distributore più economico con \(.applicationName)",
                "\(.applicationName) distributore economico",
                "Benzina più economica con \(.applicationName)",
                "Dove costa meno con \(.applicationName)",
                "\(.applicationName) più economico"
            ]
        )
        AppShortcut(
            intent: DistributorePiuVicino(leggi: false),
            phrases: [
                "Distributore vicino con \(.applicationName)",
                "Distributore più vicino con \(.applicationName)",
                "\(.applicationName) distributore vicino",
                "Trova un distributore con \(.applicationName)",
                "\(.applicationName) più vicino"
            ]
        )
    }
}

struct ErroreComando: Error, CustomLocalizedStringResourceConvertible {
    let messaggio: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: messaggio) }
}

enum RicercaComando {
    /// Trova il distributore, chiede "Ti porto lì?" con `chiedi` e, se la risposta è sì,
    /// passa a NavigaAlDistributore. Se la risposta è no, `chiedi` lancia un errore e Siri si ferma.
    static func trovaEPorta(
        carburante: Carburante?, piuVicino: Bool, leggi: Bool, navigatore: NavigatoreComando,
        chiedi: (IntentDialog) async throws -> Void
    ) async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> & OpensIntent {
        let (d, frase) = try await cerca(carburante: carburante, piuVicino: piuVicino)
        let domanda = frase + " Ti porto lì?"
        if leggi { await VoceComandi.condivisa.leggi(domanda) }
        do {
            try await chiedi(IntentDialog(stringLiteral: domanda))
        } catch {
            await VoceComandi.condivisa.ferma()
            throw error
        }
        await VoceComandi.condivisa.ferma()
        let nav = NavigaAlDistributore(latitudine: d.impianto.lat, longitudine: d.impianto.lon, navigatore: navigatore)
        return .result(value: frase, opensIntent: nav, dialog: IntentDialog(stringLiteral: "Ti porto da \(Logica.titolo(d.impianto))."))
    }

    static func cerca(carburante: Carburante?, piuVicino: Bool) async throws -> (Distributore, String) {
        var pref = Preferenze.attuali
        if let carburante { pref.carburante = carburante }
        let posizione = try await PosizioneUnaVolta.leggi()
        let lat = posizione.coordinate.latitude, lon = posizione.coordinate.longitude

        // Prima nel raggio scelto nell'app; se lì non c'è niente, si allarga fino a 20 km.
        let raggi = [pref.raggioMetri] + Preferenze.raggiDisponibili.filter { $0 > pref.raggioMetri }
        for raggio in raggi {
            let impianti: [Impianto]
            do {
                impianti = try await ArchivioPrezzi.condiviso.impianti(lat: lat, lon: lon, raggio: raggio)
            } catch {
                throw ErroreComando(messaggio: "Non riesco a scaricare i prezzi. Controlla la connessione a internet.")
            }
            let lista = Logica.prepara(impianti, lat: lat, lon: lon, raggio: raggio,
                                       carburante: pref.carburante, modo: pref.modo)
            if let scelto = piuVicino ? Logica.piuVicino(lista) : Logica.piuEconomico(lista) {
                return (scelto, Logica.fraseComando(scelto, preferenze: pref, piuVicino: piuVicino))
            }
        }
        throw ErroreComando(messaggio: "Entro 20 km non trovo distributori con il prezzo \(pref.descrizione.lowercased()).")
    }
}

/// Legge la posizione una volta sola, per i comandi (che girano anche con l'app chiusa).
@MainActor
final class PosizioneUnaVolta: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var attesa: CheckedContinuation<CLLocation, Error>?
    private static var inCorso: PosizioneUnaVolta?

    static func leggi() async throws -> CLLocation {
        let lettore = PosizioneUnaVolta()
        inCorso = lettore
        defer { inCorso = nil }
        return try await lettore.avvia()
    }

    private func avvia() async throws -> CLLocation {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        switch manager.authorizationStatus {
        case .denied, .restricted:
            throw ErroreComando(messaggio: "Qui Car non può usare la posizione. Sull'iPhone vai in Impostazioni › Qui Car › Posizione e scegli Mentre usi l'app.")
        case .notDetermined:
            throw ErroreComando(messaggio: "Apri Qui Car una volta e consenti l'accesso alla posizione.")
        default:
            break
        }
        if let recente = manager.location, Date().timeIntervalSince(recente.timestamp) < 120 { return recente }
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<CLLocation, Error>) in
            attesa = c
            manager.requestLocation()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                self.finisci(.failure(ErroreComando(messaggio: "Il GPS non risponde. Riprova tra poco.")))
            }
        }
    }

    private func finisci(_ esito: Result<CLLocation, Error>) {
        guard let c = attesa else { return }
        attesa = nil
        c.resume(with: esito)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in self.finisci(.success(l)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finisci(.failure(ErroreComando(messaggio: "Il GPS non risponde. Riprova tra poco."))) }
    }
}

/// Legge ad alta voce le risposte dei comandi con la voce italiana migliore installata.
@MainActor
final class VoceComandi: NSObject, AVSpeechSynthesizerDelegate {
    static let condivisa = VoceComandi()
    private let sintesi = AVSpeechSynthesizer()

    override init() {
        super.init()
        sintesi.delegate = self
    }

    func leggi(_ testo: String) {
        let sessione = AVAudioSession.sharedInstance()
        try? sessione.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? sessione.setActive(true)
        let frase = AVSpeechUtterance(string: testo)
        frase.voice = Self.voceItaliana()
        sintesi.stopSpeaking(at: .immediate)
        sintesi.speak(frase)
    }

    /// Interrompe la lettura (per esempio se hai già toccato Vai) e ridà l'audio alle altre app.
    func ferma() {
        if sintesi.isSpeaking { sintesi.stopSpeaking(at: .immediate) }
        rilasciaAudio()
    }

    private func rilasciaAudio() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.rilasciaAudio() }
    }

    private static func voceItaliana() -> AVSpeechSynthesisVoice? {
        let voci = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "it-IT" }
        return voci.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "it-IT")
    }
}
