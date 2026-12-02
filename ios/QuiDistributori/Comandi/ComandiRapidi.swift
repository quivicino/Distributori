import AppIntents
import CoreLocation

// Azioni per Comandi Rapidi e Siri: "Distributore più economico" e "Distributore più vicino".
// Usano la posizione attuale, le scelte dell'app (carburante, self/servito, raggio) e gli
// stessi prezzi della web app, e rispondono con una frase che Siri legge ad alta voce.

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

struct DistributorePiuEconomico: AppIntent {
    static var title: LocalizedStringResource = "Distributore più economico"
    static var description = IntentDescription("Trova il distributore più economico vicino a te, con prezzo e distanza.")

    @Parameter(title: "Carburante")
    var carburante: CarburanteComando?

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let frase = try await RicercaComando.esegui(carburante: carburante?.carburante, piuVicino: false)
        return .result(value: frase, dialog: IntentDialog(stringLiteral: frase))
    }
}

struct DistributorePiuVicino: AppIntent {
    static var title: LocalizedStringResource = "Distributore più vicino"
    static var description = IntentDescription("Trova il distributore più vicino a te che ha il prezzo del carburante scelto.")

    @Parameter(title: "Carburante")
    var carburante: CarburanteComando?

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let frase = try await RicercaComando.esegui(carburante: carburante?.carburante, piuVicino: true)
        return .result(value: frase, dialog: IntentDialog(stringLiteral: frase))
    }
}

/// Le frasi per Siri e i comandi che compaiono da soli nell'app Comandi Rapidi.
struct ComandiQuiCar: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: DistributorePiuEconomico(),
            phrases: [
                "Distributore più economico con \(.applicationName)",
                "Benzina più economica con \(.applicationName)",
                "Dove costa meno con \(.applicationName)",
                "\(.applicationName) più economico"
            ]
        )
        AppShortcut(
            intent: DistributorePiuVicino(),
            phrases: [
                "Distributore più vicino con \(.applicationName)",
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
    static func esegui(carburante: Carburante?, piuVicino: Bool) async throws -> String {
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
            let scelto = piuVicino ? Logica.piuVicino(lista) : Logica.piuEconomico(lista)
            if let scelto {
                return Logica.fraseComando(scelto, preferenze: pref, piuVicino: piuVicino)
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
