import CarPlay
import CoreLocation
import MapKit

/// La sezione Distributori di Qui Car su CarPlay (si apre da «Cosa cerchi?», vedi SceltaCarPlay).
///
/// Una sola schermata, aperta sopra «Cosa cerchi?» (la freccia ‹ di CarPlay riporta lì). Niente schede:
/// con iOS 26 le schede vanno in alto e nascondono i pulsanti in testata.
///  - Mappa con i distributori più economici e pannello ordinato per prezzo (pochi, così non si raggruppano).
///  - In testata: «Carburante» (carburante, self/servito, raggio, lettura vocale), «€ Più basso» e
///    «Più vicino», come i pulsanti in basso a sinistra dell'app: scelgono il distributore, leggono la
///    scheda ad alta voce e chiedono «Ti porto lì?» (Sì apre Mappe con il percorso).
@MainActor
final class InterfacciaCarPlay: NSObject, SezioneCarPlayAttiva, CPPointOfInterestTemplateDelegate {
    private let scena: CPTemplateApplicationScene
    private let controller: CPInterfaceController

    private(set) var mappa: CPPointOfInterestTemplate!
    private var impostazioni: CPListTemplate!
    private var puntiMostrati: [Distributore] = []
    private var lettura: Task<Void, Never>?
    private var ignoraSelezioneFinoA = Date.distantPast

    private var osservatore: UUID?
    private var caricamento: Task<Void, Never>?
    private var attesaRegione: Task<Void, Never>?

    /// true: la ricerca segue il GPS. false: l'utente ha spostato la mappa altrove.
    private var seguiPosizione = true
    private var centroRicerca: CLLocation?
    private var ignoraRegioneFinoA = Date.distantPast
    private var avvisoPosizioneMostrato = false
    private var distributori: [Distributore] = []

    /// Ricarica quando ti sposti di più di questi metri (ricaricaDopoMetri in config.js)
    private let ricaricaDopoMetri = 300.0
    /// Distributori sulla mappa: pochi, perché CarPlay raggruppa quelli vicini in cerchi numerati.
    private let puntiSullaMappa = 6
    /// Il distributore scelto con «€ Più basso» o «Più vicino»: in cima all'elenco, segnaposto evidenziato.
    private var scelto: String?

    init(scena: CPTemplateApplicationScene, controller: CPInterfaceController) {
        self.scena = scena
        self.controller = controller
        super.init()
    }

    // MARK: Avvio e chiusura

    func avvia() {
        mappa = CPPointOfInterestTemplate(title: titoloMappa(), pointsOfInterest: [], selectedIndex: NSNotFound)
        mappa.pointOfInterestDelegate = self
        mappa.leadingNavigationBarButtons = [CPBarButton(title: "Carburante") { [weak self] _ in
            Task { @MainActor in self?.apriImpostazioni() }
        }]
        mappa.trailingNavigationBarButtons = [
            CPBarButton(title: "€ Più basso") { [weak self] _ in
                Task { @MainActor in self?.scegli(piuVicino: false) }
            },
            CPBarButton(title: "Più vicino") { [weak self] _ in
                Task { @MainActor in self?.scegli(piuVicino: true) }
            }
        ]

        impostazioni = CPListTemplate(title: "Carburante", sections: [])
        aggiornaImpostazioni()

        controller.pushTemplate(mappa, animated: true, completion: nil)

        osservatore = Posizione.condivisa.osserva { [weak self] in self?.posizioneCambiata() }
        Posizione.condivisa.avvia()
        posizioneCambiata()
    }

    func ferma() {
        if let osservatore { Posizione.condivisa.smetti(osservatore) }
        osservatore = nil
        caricamento?.cancel()
        attesaRegione?.cancel()
        lettura?.cancel()
        VoceComandi.condivisa.ferma()
    }

    /// «Distributori · Benzina self»: il titolo della sezione, come la testata dell'app.
    private func titoloMappa() -> String { "Distributori · \(Preferenze.attuali.descrizione)" }

    // MARK: Posizione e mappa

    private func posizioneCambiata() {
        let pos = Posizione.condivisa
        if pos.negata {
            mostraMessaggio("Posizione non disponibile",
                            "Sull'iPhone: Impostazioni › Qui Car › Posizione › Mentre usi l'app.")
            avvisaPosizione()
            return
        }
        guard seguiPosizione, let qui = pos.ultima else {
            if pos.ultima == nil && !pos.autorizzata {
                mostraMessaggio("Apri Qui Car sull'iPhone", "e consenti l'accesso alla posizione.")
            }
            return
        }
        if let centro = centroRicerca, centro.distance(from: qui) < ricaricaDopoMetri { return }
        carica(attorno: qui, raggio: Preferenze.attuali.raggioMetri)
    }

    nonisolated func pointOfInterestTemplate(_ pointOfInterestTemplate: CPPointOfInterestTemplate,
                                             didChangeMapRegion region: MKCoordinateRegion) {
        let centro = CLLocation(latitude: region.center.latitude, longitude: region.center.longitude)
        // Metà della diagonale della zona visibile, in metri
        let metaDiagonale = hypot(region.span.latitudeDelta * 111_320,
                                  region.span.longitudeDelta * 111_320 * cos(region.center.latitude * .pi / 180)) / 2
        Task { @MainActor in self.regioneCambiata(centro: centro, metaDiagonale: metaDiagonale) }
    }

    /// Tocchi un distributore: come aprire il riquadro nell'app, ne legge il testo (se la lettura è attiva).
    nonisolated func pointOfInterestTemplate(_ pointOfInterestTemplate: CPPointOfInterestTemplate,
                                             didSelectPointOfInterest pointOfInterest: CPPointOfInterest) {
        let lat = pointOfInterest.location.placemark.coordinate.latitude
        let lon = pointOfInterest.location.placemark.coordinate.longitude
        Task { @MainActor in self.puntoToccato(lat: lat, lon: lon) }
    }

    private func puntoToccato(lat: Double, lon: Double) {
        // La scelta fatta da «€ Più basso» o «Più vicino» si legge già da sola
        guard Preferenze.letturaCarPlay, Date() > ignoraSelezioneFinoA,
              let d = puntiMostrati.first(where: { $0.impianto.lat == lat && $0.impianto.lon == lon }) else { return }
        lettura?.cancel()
        VoceComandi.condivisa.leggi(Logica.voceRiquadro(d, preferenze: Preferenze.attuali))
    }

    /// L'utente ha spostato o zoomato la mappa: cerca nella nuova zona (con un attimo di attesa).
    private func regioneCambiata(centro: CLLocation, metaDiagonale: Double) {
        // La mappa si sposta da sola quando mostriamo i nuovi distributori: quello non conta.
        guard Date() > ignoraRegioneFinoA else { return }
        let raggio = min(max(Preferenze.attuali.raggioMetri, metaDiagonale), 25_000)
        if let vecchio = centroRicerca, vecchio.distance(from: centro) < max(1_000, raggio * 0.4) { return }
        attesaRegione?.cancel()
        attesaRegione = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled else { return }
            // Se la mappa torna sulla tua posizione (tasto di CarPlay), la ricerca riprende a seguirti
            if let qui = Posizione.condivisa.ultima, qui.distance(from: centro) < max(self.ricaricaDopoMetri, raggio * 0.25) {
                self.seguiPosizione = true
                self.carica(attorno: qui, raggio: Preferenze.attuali.raggioMetri)
                return
            }
            self.seguiPosizione = false
            self.carica(attorno: centro, raggio: raggio)
        }
    }

    // MARK: Dati

    private func carica(attorno centro: CLLocation, raggio: Double, forza: Bool = false) {
        centroRicerca = centro
        caricamento?.cancel()
        let lat = centro.coordinate.latitude, lon = centro.coordinate.longitude
        caricamento = Task { [weak self] in
            do {
                let impianti = try await ArchivioPrezzi.condiviso.impianti(lat: lat, lon: lon, raggio: raggio, forza: forza)
                guard let self, !Task.isCancelled else { return }
                let pref = Preferenze.attuali
                // Filtro MARCHI della web app dopo le fasce: i colori restano quelli di tutta la zona
                let lista = Logica.soloMarchi(Logica.prepara(impianti, lat: lat, lon: lon, raggio: raggio,
                                                             carburante: pref.carburante, modo: pref.modo), Preferenze.marchi)
                self.mostra(Logica.ordinaPerPrezzo(lista), raggio: raggio)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.centroRicerca = nil   // al prossimo spostamento si riprova
                self.mostraMessaggio("Prezzi non raggiungibili", "Controlla la connessione dell'iPhone e riprova.")
            }
        }
    }

    private func mostra(_ lista: [Distributore], raggio: Double) {
        distributori = lista
        let conPrezzo = lista.filter { $0.prezzo != nil }
        if conPrezzo.isEmpty {
            mostraMessaggio("Nessun prezzo \(Preferenze.attuali.descrizione.lowercased()) entro \(Logica.formattaDistanza(raggio))", "")
            mostraPunti([], selezionato: nil)
            return
        }
        mappa.title = titoloMappa()
        scelto = nil
        mostraPunti(Array(conPrezzo.prefix(puntiSullaMappa)), selezionato: nil)
    }

    private func mostraPunti(_ lista: [Distributore], selezionato: Int?) {
        puntiMostrati = lista
        ignoraRegioneFinoA = Date().addingTimeInterval(2)
        mappa.setPointsOfInterest(lista.map { puntoDiInteresse($0, evidenziato: $0.impianto.id == scelto) },
                                  selectedIndex: selezionato ?? NSNotFound)
    }

    /// Senza l'elenco, i messaggi vanno nel titolo della mappa.
    private func mostraMessaggio(_ titolo: String, _ sottotitolo: String) {
        mappa?.title = titolo
    }

    // MARK: € Più basso e Più vicino

    /// Come i pulsanti in basso a sinistra dell'app: sceglie il distributore, apre la sua scheda,
    /// la legge ad alta voce e chiede «Ti porto lì?».
    private func scegli(piuVicino: Bool) {
        guard let d = piuVicino ? Logica.piuVicino(distributori) : Logica.piuEconomico(distributori) else {
            avviso("Nessun prezzo recente \(Preferenze.attuali.descrizione.lowercased()) qui vicino")
            return
        }
        // La scheda non si apre da sola (copre metà schermo): il distributore va in cima all'elenco
        // con il segnaposto evidenziato, la voce lo legge e poi chiede «Ti porto lì?».
        var lista = puntiMostrati.filter { $0.impianto.id != d.impianto.id }
        lista.insert(d, at: 0)
        if lista.count > puntiSullaMappa { lista.removeLast() }
        scelto = d.impianto.id
        ignoraSelezioneFinoA = Date().addingTimeInterval(1.5)
        mostraPunti(lista, selezionato: nil)

        lettura?.cancel()
        VoceComandi.condivisa.ferma()
        guard Preferenze.letturaCarPlay else {
            chiediSeNavigare(d)
            return
        }
        let frase = Logica.fraseComando(d, preferenze: Preferenze.attuali, piuVicino: piuVicino)
        lettura = Task { [weak self] in
            await VoceComandi.condivisa.leggiEAspetta(frase, poi: Logica.domanda, dopo: Preferenze.pausaDomanda)
            guard let self, !Task.isCancelled else { return }
            self.chiediSeNavigare(d)
        }
    }

    private func chiediSeNavigare(_ d: Distributore) {
        let mostra = { [weak self] in
            guard let self else { return }
            let si = CPAlertAction(title: "Sì", style: .default) { [weak self] _ in
                Task { @MainActor in
                    self?.controller.dismissTemplate(animated: true, completion: nil)
                    self?.naviga(verso: d)
                }
            }
            let no = CPAlertAction(title: "No", style: .cancel) { [weak self] _ in
                Task { @MainActor in self?.controller.dismissTemplate(animated: true, completion: nil) }
            }
            let titolo = "\(Logica.titolo(d.impianto)) \(Logica.formattaPrezzo(d.prezzo)) €"
            self.controller.presentTemplate(
                CPAlertTemplate(titleVariants: ["Ti porto lì? \(titolo)", "Ti porto lì?"], actions: [si, no]),
                animated: true, completion: nil)
        }
        if controller.presentedTemplate != nil {
            controller.dismissTemplate(animated: false) { _, _ in Task { @MainActor in mostra() } }
        } else {
            mostra()
        }
    }

    private func avviso(_ testo: String) {
        guard controller.presentedTemplate == nil else { return }
        let ok = CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
            Task { @MainActor in self?.controller.dismissTemplate(animated: true, completion: nil) }
        }
        controller.presentTemplate(CPAlertTemplate(titleVariants: [testo], actions: [ok]), animated: true, completion: nil)
    }

    private func avvisaPosizione() {
        guard !avvisoPosizioneMostrato, controller.presentedTemplate == nil else { return }
        avvisoPosizioneMostrato = true
        let ok = CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
            Task { @MainActor in self?.controller.dismissTemplate(animated: true, completion: nil) }
        }
        let avviso = CPAlertTemplate(titleVariants: ["Consenti la posizione sull'iPhone per vedere i distributori vicini"],
                                     actions: [ok])
        controller.presentTemplate(avviso, animated: true, completion: nil)
    }

    // MARK: Elementi delle schermate

    private func testoPrezzo(_ d: Distributore) -> String {
        "\(Logica.formattaPrezzo(d.prezzo)) €/\(Preferenze.attuali.carburante.unita)"
    }

    /// «IP · Stazione Cava Manara»: marchio e nome dell'impianto, se il nome dice qualcosa in più.
    private func titoloScheda(_ imp: Impianto) -> String {
        let marchio = Logica.titolo(imp)
        let nome = Logica.capitalizza(imp.nomeImpianto.trimmingCharacters(in: .whitespaces))
        if nome.isEmpty || marchio.lowercased().contains(nome.lowercased()) || nome.lowercased().contains(marchio.lowercased()) {
            return nome.count > marchio.count ? nome : marchio
        }
        return "\(marchio) · \(nome)"
    }

    private func testoFascia(_ d: Distributore) -> String? {
        switch d.fascia {
        case .economico: return "Tra i più economici"
        case .caro: return "Tra i più cari"
        case .medio: return "Prezzo nella media"
        case .nd: return nil
        }
    }

    /// Con iOS 26 la scheda mostra titolo e sottotitolo, ma non un riassunto su più righe:
    /// ogni informazione va in una riga sola.
    private func puntoDiInteresse(_ d: Distributore, evidenziato: Bool = false) -> CPPointOfInterest {
        let imp = d.impianto
        let luogo = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: imp.lat, longitude: imp.lon)))
        let titolo = titoloScheda(imp)
        luogo.name = titolo
        let distanza = "\(Logica.formattaDistanza(d.distanza)) · circa \(Logica.minutiInAuto(d.distanza)) min"
        let prezzo = "\(testoPrezzo(d)) · \(Preferenze.attuali.descrizione)"
        let quando = [testoFascia(d), "prezzo \(Logica.quando(d.dataPrezzo))"].compactMap { $0 }.joined(separator: " · ")
        let punto = CPPointOfInterest(
            location: luogo,
            title: titolo,
            subtitle: "\(testoPrezzo(d)) · \(Logica.formattaDistanza(d.distanza))",
            summary: Logica.indirizzo(imp),
            detailTitle: titolo,
            detailSubtitle: "\(prezzo) · \(distanza)",
            detailSummary: "\(Logica.indirizzo(imp)) · \(quando)",
            pinImage: Disegni.spillo(prezzo: Logica.formattaPrezzo(d.prezzo), fascia: d.fascia, selezionato: evidenziato)
        )
        punto.selectedPinImage = Disegni.spillo(prezzo: Logica.formattaPrezzo(d.prezzo), fascia: d.fascia, selezionato: true)
        punto.primaryButton = CPTextButton(title: "Naviga", textStyle: .confirm) { [weak self] _ in
            Task { @MainActor in self?.naviga(verso: d) }
        }
        punto.secondaryButton = CPTextButton(title: "Tutti i prezzi", textStyle: .normal) { [weak self] _ in
            Task { @MainActor in self?.mostraDettagli(d) }
        }
        return punto
    }

    private func mostraDettagli(_ d: Distributore) {
        let imp = d.impianto
        var righe: [CPInformationItem] = [
            CPInformationItem(title: "Distanza",
                              detail: "\(Logica.formattaDistanza(d.distanza)) · circa \(Logica.minutiInAuto(d.distanza)) min in auto"),
            CPInformationItem(title: "Indirizzo", detail: Logica.indirizzo(imp) + (imp.autostrada ? " · Autostrada" : ""))
        ]
        for riga in Logica.tabellaPrezzi(imp) {
            var parti: [String] = []
            if let p = riga.prezzoSelf { parti.append("self \(Logica.formattaPrezzo(p))") }
            if let p = riga.prezzoServito { parti.append("servito \(Logica.formattaPrezzo(p))") }
            righe.append(CPInformationItem(title: riga.nome, detail: parti.joined(separator: " · ")))
        }
        righe.append(CPInformationItem(title: "Prezzo comunicato", detail: Logica.quando(d.dataPrezzo)))

        let naviga = CPTextButton(title: "Naviga", textStyle: .confirm) { [weak self] _ in
            Task { @MainActor in self?.naviga(verso: d) }
        }
        let dettagli = CPInformationTemplate(title: Logica.titolo(imp), layout: .leading,
                                             items: Array(righe.prefix(10)), actions: [naviga])
        controller.pushTemplate(dettagli, animated: true, completion: nil)
    }

    /// Apre Mappe di Apple sul cruscotto con il percorso verso il distributore.
    private func naviga(verso d: Distributore) {
        lettura?.cancel()
        VoceComandi.condivisa.ferma()
        guard let url = URL(string: "maps://?daddr=\(d.impianto.lat),\(d.impianto.lon)&dirflg=d") else { return }
        scena.open(url, options: nil, completionHandler: nil)
    }

    // MARK: Lista Carburante

    private func apriImpostazioni() {
        aggiornaImpostazioni()
        guard controller.topTemplate !== impostazioni else { return }
        controller.pushTemplate(impostazioni, animated: true, completion: nil)
    }

    private func aggiornaImpostazioni() {
        let pref = Preferenze.attuali
        let carburanti = Carburante.allCases.map { c in
            voceScelta(c.nome, attiva: pref.carburante == c) { $0.carburante = c }
        }
        let modi = Modo.allCases.map { m in
            voceScelta(m.nome, attiva: pref.modo == m) { $0.modo = m }
        }
        let raggi = Preferenze.raggiDisponibili.map { r in
            voceScelta("Entro \(Logica.formattaDistanza(r))", attiva: pref.raggioMetri == r) { $0.raggioMetri = r }
        }
        let voce = [true, false].map { attiva in
            let v = CPListItem(text: attiva ? "Leggi ad alta voce" : "Non leggere",
                               detailText: attiva ? "Dopo «€ Più basso» e «Più vicino»" : nil,
                               image: Disegni.spunta(Preferenze.letturaCarPlay == attiva))
            v.handler = { [weak self] _, fatto in
                Task { @MainActor in
                    Preferenze.letturaCarPlay = attiva
                    if !attiva { VoceComandi.condivisa.ferma() }
                    self?.aggiornaImpostazioni()
                    fatto()
                }
            }
            return v
        }
        impostazioni.updateSections([
            CPListSection(items: carburanti, header: "Carburante", sectionIndexTitle: nil),
            CPListSection(items: modi, header: "Rifornimento", sectionIndexTitle: nil),
            CPListSection(items: raggi, header: "Raggio di ricerca", sectionIndexTitle: nil),
            CPListSection(items: voce, header: "Lettura vocale", sectionIndexTitle: nil)
        ])
    }

    private func voceScelta(_ testo: String, attiva: Bool, cambia: @escaping (inout Preferenze) -> Void) -> CPListItem {
        let voce = CPListItem(text: testo, detailText: nil, image: Disegni.spunta(attiva))
        voce.handler = { [weak self] _, fatto in
            Task { @MainActor in
                var pref = Preferenze.attuali
                cambia(&pref)
                Preferenze.attuali = pref
                self?.preferenzeCambiate()
                fatto()
            }
        }
        return voce
    }

    private func preferenzeCambiate() {
        aggiornaImpostazioni()
        mappa.title = titoloMappa()
        if seguiPosizione, let qui = Posizione.condivisa.ultima {
            carica(attorno: qui, raggio: Preferenze.attuali.raggioMetri)
        } else if let centro = centroRicerca {
            carica(attorno: centro, raggio: Preferenze.attuali.raggioMetri)
        }
    }
}
