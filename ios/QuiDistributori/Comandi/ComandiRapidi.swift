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

    /// Tempo per guardare lo schermo tra la lettura del distributore e la domanda "Ti porto lì?".
    /// Vuoto: la stessa pausa scelta nell'app (menu «Ti porto lì?»).
    @Parameter(title: "Pausa prima della domanda (secondi)", description: "Vuoto: la pausa scelta nell'app Qui Car")
    var pausa: Int?

    @Parameter(title: "Navigatore", default: .automatico)
    var navigatore: NavigatoreComando

    init() {}

    init(leggi: Bool) { self.leggi = leggi }

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> & OpensIntent {
        try await RicercaComando.trovaEPorta(carburante: carburante?.carburante, piuVicino: false, leggi: leggi, pausa: RicercaComando.pausa(pausa), navigatore: navigatore) { dialogo in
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

    /// Tempo per guardare lo schermo tra la lettura del distributore e la domanda "Ti porto lì?".
    /// Vuoto: la stessa pausa scelta nell'app (menu «Ti porto lì?»).
    @Parameter(title: "Pausa prima della domanda (secondi)", description: "Vuoto: la pausa scelta nell'app Qui Car")
    var pausa: Int?

    @Parameter(title: "Navigatore", default: .automatico)
    var navigatore: NavigatoreComando

    init() {}

    init(leggi: Bool) { self.leggi = leggi }

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> & OpensIntent {
        try await RicercaComando.trovaEPorta(carburante: carburante?.carburante, piuVicino: true, leggi: leggi, pausa: RicercaComando.pausa(pausa), navigatore: navigatore) { dialogo in
            try await requestConfirmation(result: .result(dialog: dialogo), confirmationActionName: .go)
        }
    }
}

/// Distributore più economico lungo la strada verso una destinazione, partendo da dove sei.
/// Stessa idea del pulsante "Percorso" della web app.
struct DistributoreSulPercorso: AppIntent {
    static var title: LocalizedStringResource = "Distributore sul percorso"
    static var description = IntentDescription("Apre Qui Car, ti chiede a voce dove vai, mostra il percorso con i distributori lungo la strada, ti legge il più economico e, se rispondi sì, ti porta lì con una tappa prima della destinazione.")
    /// Si apre l'app: sullo schermo si vede il percorso con i distributori, come con il pulsante Percorso.
    static var openAppWhenRun = true

    /// Se manca, «Dove vai?» lo chiede l'app, a voce, dopo essersi aperta. Lasciarlo chiedere a Siri non va:
    /// quando l'app si apre Siri smette di ascoltare la risposta e prende «Milano» come una nuova richiesta
    /// (la sua scheda di Mappe «Milano, Italia · Indicazioni») e il comando non prosegue.
    @Parameter(title: "Destinazione", description: "Vuota: Qui Car ti chiede a voce dove vai")
    var destinazione: String?

    @Parameter(title: "Carburante")
    var carburante: CarburanteComando?

    /// Vuoto: la distanza scelta nel modulo Percorso dell'app.
    @Parameter(title: "Distanza massima dalla strada", description: "Vuoto: quella scelta nel Percorso dell'app Qui Car")
    var fascia: FasciaComando?

    @Parameter(title: "Leggi ad alta voce", default: true)
    var leggi: Bool

    /// Tempo per guardare lo schermo tra la lettura del distributore e la domanda "Ti porto lì?".
    /// Vuoto: la stessa pausa scelta nell'app (menu «Ti porto lì?»).
    @Parameter(title: "Pausa prima della domanda (secondi)", description: "Vuoto: la pausa scelta nell'app Qui Car")
    var pausa: Int?

    @Parameter(title: "Navigatore", default: .automatico)
    var navigatore: NavigatoreComando

    init() {}

    init(leggi: Bool) { self.leggi = leggi }

    /// Il comando apre Qui Car e passa la mano all'app, che fa tutto a voce senza Siri (PercorsoInApp):
    /// domanda «Dove vai?», percorso con i distributori sullo schermo, lettura, pausa, «Ti porto lì e poi
    /// a destinazione?», ascolto del sì e navigatore. Così Siri non si mette in mezzo alle risposte.
    @MainActor
    func perform() async throws -> some IntentResult {
        PercorsoInApp.avvia(destinazione: destinazione, carburante: carburante?.carburante,
                            fascia: fascia?.metri ?? Preferenze.fasciaPercorso,
                            pausa: RicercaComando.pausa(pausa), navigatore: navigatore)
        return .result()
    }
}

/// «Distributore sul percorso» dentro l'app aperta: parla con la voce dell'app e ascolta con il microfono.
@MainActor
enum PercorsoInApp {
    private static var inCorso: Task<Void, Never>?

    static func avvia(destinazione: String?, carburante: Carburante?, fascia: Double, pausa: Int, navigatore: NavigatoreComando) {
        inCorso?.cancel()
        inCorso = Task { @MainActor in
            // Lascia a Siri il tempo di chiudersi e di liberare il microfono
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            let voce = VoceComandi.condivisa
            var dove = (destinazione ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var tentativi = 0
            while dove.isEmpty && tentativi < 2 && !Task.isCancelled {
                tentativi += 1
                await voce.leggiEAspetta(tentativi == 1 ? "Dove vai?" : "Non ho capito. Dove vai?")
                dove = await AscoltoVocale.condiviso.ascoltaUnaVolta().trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !Task.isCancelled else { return }
            guard !dove.isEmpty else { return await voce.leggiEAspetta("Non ho capito dove vai. Riprova.") }
            do {
                let trovato = try await RicercaComando.sulPercorso(verso: dove, carburante: carburante, fascia: fascia)
                guard !Task.isCancelled else { return }
                // Sullo schermo lo stesso percorso del pulsante Percorso, con il riquadro del distributore scelto
                // (si aspetta che la pagina abbia finito: i suoi suoni interromperebbero voce e microfono)
                await PonteWebApp.condiviso.mostraPercorso(
                    lat: trovato.coordinateArrivo.latitude, lon: trovato.coordinateArrivo.longitude, nome: trovato.nomeArrivo,
                    fascia: fascia, carburante: (carburante ?? Preferenze.attuali.carburante).rawValue,
                    idDistributore: trovato.d.impianto.id)
                guard !Task.isCancelled else { return }
                await voce.leggiEAspetta(trovato.frase, poi: Logica.domandaTappa, dopo: pausa)
                guard !Task.isCancelled else { return }
                var risposta = await AscoltoVocale.condiviso.ascoltaUnaVolta()
                if risposta.trimmingCharacters(in: .whitespaces).isEmpty && !Task.isCancelled {
                    // Non ha sentito niente: chiede ancora una volta
                    await voce.leggiEAspetta("Non ho sentito. Rispondi: sì, portami. Oppure: no. " + Logica.domandaTappa)
                    risposta = await AscoltoVocale.condiviso.ascoltaUnaVolta()
                }
                guard Logica.rispostaSi(risposta), !Task.isCancelled else { return }
                await voce.leggiEAspetta(Logica.rispostaTappa)
                await Navigazione.apri(latitudine: trovato.d.impianto.lat, longitudine: trovato.d.impianto.lon,
                                       arrivo: trovato.arrivo, navigatore: navigatore)
            } catch let errore as ErroreComando {
                await voce.leggiEAspetta(errore.messaggio)
            } catch {
                await voce.leggiEAspetta("Non riesco a trovare il percorso. Riprova tra poco.")
            }
        }
    }
}

/// Quanto lontano dalla strada si può andare a fare benzina.
enum FasciaComando: String, AppEnum {
    case mezzoKm, unKm, dueKm, cinqueKm

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Distanza dalla strada"
    static var caseDisplayRepresentations: [FasciaComando: DisplayRepresentation] = [
        .mezzoKm: "500 m", .unKm: "1 km", .dueKm: "2 km", .cinqueKm: "5 km"
    ]

    var metri: Double {
        switch self {
        case .mezzoKm: return 500
        case .unKm: return 1000
        case .dueKm: return 2000
        case .cinqueKm: return 5000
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

    /// Destinazione finale, se il distributore è una tappa lungo il percorso ("lat,lon").
    @Parameter(title: "Destinazione dopo il distributore")
    var arrivo: String?

    init(latitudine: Double, longitudine: Double, navigatore: NavigatoreComando, arrivo: String? = nil) {
        self.latitudine = latitudine
        self.longitudine = longitudine
        self.navigatore = navigatore
        self.arrivo = arrivo
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await Navigazione.apri(latitudine: latitudine, longitudine: longitudine, arrivo: arrivo, navigatore: navigatore)
        return .result()
    }
}

/// Apre il navigatore. È lo stesso codice per Siri e Comandi Rapidi (NavigaAlDistributore) e per i pulsanti
/// «Portami qui» e «Fermati qui e prosegui» della web app nell'iPhone (WebAppViewController).
enum Navigazione {
    @MainActor
    static func apri(latitudine: Double, longitudine: Double, arrivo: String?, navigatore: NavigatoreComando) async {
        let coordinate = "\(latitudine),\(longitudine)"
        let haGoogle = UIApplication.shared.canOpenURL(URL(string: "comgooglemaps://")!)
        if navigatore != .mappe && haGoogle {
            // Link di Google Maps con dir_action=navigate: parte subito la navigazione dalla
            // posizione attuale, senza dover toccare "Avvia". Lo schema comgooglemaps:// apre
            // solo l'anteprima del percorso, quindi resta come riserva.
            // Con una destinazione finale il distributore diventa una tappa (waypoints), come nella web app.
            if await UIApplication.shared.open(linkGoogle(distributore: coordinate, arrivo: arrivo), options: [.universalLinksOnly: true]) { return }
            await UIApplication.shared.open(URL(string: "comgooglemaps://?daddr=\(coordinate)&directionsmode=driving")!)
            return
        }
        if navigatore == .googleMaps {
            // Google Maps scelto ma non installato: si apre nel browser
            await UIApplication.shared.open(linkGoogle(distributore: coordinate, arrivo: arrivo))
            return
        }
        // Mappe di Apple: si va al distributore (Mappe non accetta tappe da un'altra app).
        let punto = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: latitudine, longitude: longitudine)))
        punto.name = "Distributore"
        punto.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }

    /// Lo stesso link di linkNavigazione e linkTappa in app.js.
    static func linkGoogle(distributore: String, arrivo: String?) -> URL {
        let percorso = arrivo.map { "destination=\($0)&waypoints=\(distributore)" } ?? "destination=\(distributore)"
        return URL(string: "https://www.google.com/maps/dir/?api=1&\(percorso)&travelmode=driving&dir_action=navigate")!
    }

    /// Riconosce un link del navigatore della web app e lo apre con `apri`. Restituisce false se non lo è.
    @MainActor
    static func apriLinkWebApp(_ url: URL) -> Bool {
        guard url.host?.hasSuffix("google.com") == true, url.path.hasPrefix("/maps/dir"),
              let voci = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        func valore(_ nome: String) -> String? { voci.first { $0.name == nome }?.value }
        func punto(_ s: String?) -> (Double, Double)? {
            let p = (s ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return p.count == 2 ? (p[0], p[1]) : nil
        }
        guard let destinazione = valore("destination") else { return false }
        let tappa = valore("waypoints")
        guard let distributore = punto(tappa ?? destinazione) else { return false }
        Task { await apri(latitudine: distributore.0, longitudine: distributore.1, arrivo: tappa == nil ? nil : destinazione, navigatore: .automatico) }
        return true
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
        AppShortcut(
            intent: DistributoreSulPercorso(leggi: false),
            phrases: [
                "Distributore sul percorso con \(.applicationName)",
                "Mostra distributore sul percorso con \(.applicationName)",
                "\(.applicationName) distributore sul percorso",
                "Benzina lungo la strada con \(.applicationName)"
            ]
        )
    }
}

struct ErroreComando: Error, CustomLocalizedStringResourceConvertible {
    let messaggio: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: messaggio) }
}

enum RicercaComando {
    /// Pausa del comando: quella indicata, oppure quella scelta nell'app; tra 0 e 30 secondi.
    static func pausa(_ indicata: Int?) -> Int { min(max(indicata ?? Preferenze.pausaDomanda, 0), 30) }

    /// Trova il distributore, chiede "Ti porto lì?" con `chiedi` e, se la risposta è sì,
    /// passa a NavigaAlDistributore. Se la risposta è no, `chiedi` lancia un errore e Siri si ferma.
    static func trovaEPorta(
        carburante: Carburante?, piuVicino: Bool, leggi: Bool, pausa: Int, navigatore: NavigatoreComando,
        chiedi: (IntentDialog) async throws -> Void
    ) async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> & OpensIntent {
        let (d, frase) = try await cerca(carburante: carburante, piuVicino: piuVicino)
        let domanda = frase + " " + Logica.domanda
        if leggi { await VoceComandi.condivisa.leggi(frase, poi: Logica.domanda, dopo: pausa) }
        do {
            try await chiedi(IntentDialog(stringLiteral: domanda))
        } catch {
            await VoceComandi.condivisa.ferma()
            throw error
        }
        await VoceComandi.condivisa.ferma()
        let nav = NavigaAlDistributore(latitudine: d.impianto.lat, longitudine: d.impianto.lon, navigatore: navigatore)
        return .result(value: frase, opensIntent: nav, dialog: IntentDialog(stringLiteral: Logica.risposta))
    }

    struct SulPercorso {
        let d: Distributore
        let frase: String
        let arrivo: String       // "lat,lon" della destinazione
        let nomeArrivo: String
        let coordinateArrivo: CLLocationCoordinate2D
    }

    static func sulPercorso(verso testo: String, carburante: Carburante?, fascia: Double) async throws -> SulPercorso {
        var pref = Preferenze.attuali
        if let carburante { pref.carburante = carburante }
        let qui = try await PosizioneUnaVolta.leggi()

        // Destinazione: cercata con le mappe di Apple, preferendo i posti vicini a te.
        let luoghi: [CLPlacemark]
        do {
            let zona = CLCircularRegion(center: qui.coordinate, radius: 200_000, identifier: "vicino")
            luoghi = try await CLGeocoder().geocodeAddressString(testo, in: zona, preferredLocale: Locale(identifier: "it_IT"))
        } catch {
            luoghi = []
        }
        guard let luogo = luoghi.first, let arrivo = luogo.location else {
            throw ErroreComando(messaggio: "Non trovo \(testo). Prova ad aggiungere la città.")
        }
        let nomeArrivo = luogo.name ?? luogo.locality ?? testo

        // Percorso in auto calcolato da Apple.
        let richiesta = MKDirections.Request()
        richiesta.source = MKMapItem(placemark: MKPlacemark(coordinate: qui.coordinate))
        richiesta.destination = MKMapItem(placemark: MKPlacemark(coordinate: arrivo.coordinate))
        richiesta.transportType = .automobile
        if Preferenze.evitaAutostrade { richiesta.highwayPreference = .avoid }   // come «Evita autostrade» nell'app
        let strada: MKRoute
        do {
            guard let r = try await MKDirections(request: richiesta).calculate().routes.first else { throw ErroreComando(messaggio: "") }
            strada = r
        } catch {
            throw ErroreComando(messaggio: "Non riesco a calcolare il percorso verso \(nomeArrivo).")
        }
        let linea = strada.polyline
        var coordinate = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: linea.pointCount)
        linea.getCoordinates(&coordinate, range: NSRange(location: 0, length: linea.pointCount))
        let percorso = Percorso(coordinate.map { Percorso.Punto(lat: $0.latitude, lon: $0.longitude) })

        // Prima entro la distanza scelta dalla strada; se non c'è niente si allarga fino a 5 km.
        for f in [fascia, 2000, 5000].filter({ $0 >= fascia }) {
            let impianti: [Impianto]
            do {
                impianti = try await ArchivioPrezzi.condiviso.impianti { passo in percorso.tessere(fascia: f, passo: passo) }
            } catch {
                throw ErroreComando(messaggio: "Non riesco a scaricare i prezzi. Controlla la connessione a internet.")
            }
            let marchi = Preferenze.marchi
            let lungo = percorso.distributori(impianti, fascia: f, carburante: pref.carburante, modo: pref.modo)
                .filter { marchi == nil || marchi!.contains(Logica.gruppoMarchio($0.d.impianto.bandiera)) }
            // Stessa scelta del pulsante «Prezzo più basso» con il percorso impostato
            if let migliore = Logica.piuEconomico(lungo.map({ $0.d })), let scelto = lungo.first(where: { $0.d.id == migliore.id }) {
                let frase = Logica.fraseSulPercorso(scelto.d, km: scelto.km, verso: nomeArrivo, preferenze: pref)
                return SulPercorso(d: scelto.d, frase: frase,
                                   arrivo: "\(arrivo.coordinate.latitude),\(arrivo.coordinate.longitude)", nomeArrivo: nomeArrivo,
                                   coordinateArrivo: arrivo.coordinate)
            }
        }
        throw ErroreComando(messaggio: "Lungo la strada verso \(nomeArrivo) non trovo distributori con il prezzo \(pref.descrizione.lowercased()).")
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
            let lista = Logica.soloMarchi(Logica.prepara(impianti, lat: lat, lon: lon, raggio: raggio,
                                                         carburante: pref.carburante, modo: pref.modo), Preferenze.marchi)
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

    private var ultima: AVSpeechUtterance?

    func leggi(_ testo: String) { leggi(testo, poi: nil, dopo: 0) }

    private var attesa: CheckedContinuation<Void, Never>?

    /// Come `leggi`, ma torna solo quando ha finito di parlare (per poi ascoltare la risposta).
    func leggiEAspetta(_ testo: String, poi: String? = nil, dopo pausa: Int = 0) async {
        finisciAttesa()
        giroAttesa += 1
        let giro = giroAttesa
        // Riserva: se la voce non parte o non avvisa della fine, non si resta fermi per sempre
        let secondi = Double(testo.count + (poi?.count ?? 0)) * 0.12 + Double(pausa) + 6
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(secondi * 1_000_000_000))
            if self.giroAttesa == giro { self.finisciAttesa() }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            leggi(testo, poi: poi, dopo: pausa)
            attesa = c
        }
    }
    private var giroAttesa = 0

    private func finisciAttesa() {
        let c = attesa
        attesa = nil
        c?.resume()
    }

    /// Legge `testo` e, dopo `dopo` secondi di silenzio, `poi` (per esempio la domanda "Ti porto lì?").
    func leggi(_ testo: String, poi: String?, dopo pausa: Int) {
        let sessione = AVAudioSession.sharedInstance()
        try? sessione.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? sessione.setActive(true)
        sintesi.stopSpeaking(at: .immediate)
        let voce = Self.voceItaliana()
        let frase = AVSpeechUtterance(string: testo)
        frase.voice = voce
        sintesi.speak(frase)
        ultima = frase
        if let poi {
            let domanda = AVSpeechUtterance(string: poi)
            domanda.voice = voce
            domanda.preUtteranceDelay = TimeInterval(max(0, pausa))
            sintesi.speak(domanda)
            ultima = domanda
        }
    }

    /// Interrompe la lettura (per esempio se hai già toccato Vai) e ridà l'audio alle altre app.
    func ferma() {
        if sintesi.isSpeaking { sintesi.stopSpeaking(at: .immediate) }
        rilasciaAudio()
        finisciAttesa()
    }

    private func rilasciaAudio() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if utterance === self.ultima { self.rilasciaAudio(); self.finisciAttesa() }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if utterance === self.ultima { self.finisciAttesa() }
        }
    }

    private static func voceItaliana() -> AVSpeechSynthesisVoice? {
        let voci = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "it-IT" }
        return voci.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "it-IT")
    }
}
