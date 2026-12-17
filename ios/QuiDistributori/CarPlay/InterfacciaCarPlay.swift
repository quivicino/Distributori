import CarPlay
import CoreLocation
import MapKit

/// La sezione Distributori di Qui Car su CarPlay (si apre da «Cosa cerchi?», vedi SceltaCarPlay).
///
/// Tre pagine in fila, aperte una sopra l'altra: Mappa › Elenco › Scelte. La freccia ‹ di CarPlay in alto
/// a sinistra torna alla pagina prima (dalla Mappa a «Cosa cerchi?»), il pulsante in alto a destra va alla
/// pagina dopo. Niente schede: con iOS 26 le schede vanno in alto e nascondono i pulsanti in testata.
///  - Mappa: al massimo 6 distributori, numerati e colorati per fascia. Il riquadro (non si può togliere:
///    ogni sua riga è un segnaposto) ha come titolo la legenda delle fasce e righe corte «1 · 1,719 € · 2,4 km».
///    In testata «€ Più basso» e «Più vicino»: il distributore scelto va al numero 1 e si apre la sua scheda.
///  - Elenco: tutti i distributori con marchio e indirizzo; toccandone uno si aprono tutti i prezzi.
///  - Scelte: carburante, self/servito, raggio.
/// In auto niente voce (scelta di paolo, 16/12): Siri e i Comandi Rapidi dell'iPhone restano com'erano.
@MainActor
final class InterfacciaCarPlay: NSObject, SezioneCarPlayAttiva, CPPointOfInterestTemplateDelegate {
    private let scena: CPTemplateApplicationScene
    private let controller: CPInterfaceController

    private(set) var mappa: CPPointOfInterestTemplate!
    private var elenco: CPListTemplate!
    private var impostazioni: CPListTemplate!
    private var puntiMostrati: [Distributore] = []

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
    /// Il distributore scelto con «€ Più basso» o «Più vicino»: numero 1, segnaposto evidenziato.
    private var scelto: String?
    /// Righe della pagina Elenco (CarPlay ne accetta un numero limitato).
    private let righeElenco = 12

    init(scena: CPTemplateApplicationScene, controller: CPInterfaceController) {
        self.scena = scena
        self.controller = controller
        super.init()
    }

    // MARK: Avvio e chiusura

    func avvia() {
        mappa = CPPointOfInterestTemplate(title: titoloSezione(), pointsOfInterest: [], selectedIndex: NSNotFound)
        mappa.pointOfInterestDelegate = self
        mappa.leadingNavigationBarButtons = [
            CPBarButton(title: "€ Più basso") { [weak self] _ in
                Task { @MainActor in self?.scegli(piuVicino: false) }
            },
            CPBarButton(title: "Più vicino") { [weak self] _ in
                Task { @MainActor in self?.scegli(piuVicino: true) }
            }
        ]
        mappa.trailingNavigationBarButtons = [CPBarButton(title: "Elenco ›") { [weak self] _ in
            Task { @MainActor in self?.apriElenco() }
        }]

        // Il titolo di una lista non si può cambiare dopo: le scelte attuali vanno nell'intestazione della sezione
        elenco = CPListTemplate(title: "Distributori", sections: [])
        elenco.trailingNavigationBarButtons = [CPBarButton(title: "Scelte ›") { [weak self] _ in
            Task { @MainActor in self?.apriImpostazioni() }
        }]
        impostazioni = CPListTemplate(title: "Scelte · Distributori", sections: [])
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
    }

    /// «Distributori · Benzina self»: il titolo della sezione, come la testata dell'app.
    private func titoloSezione() -> String { "Distributori · \(Preferenze.attuali.descrizione)" }

    /// Titolo del riquadro sulla mappa: la legenda delle tre fasce di prezzo della zona,
    /// «🟢 ≤ 1,749  🟡 ≤ 1,799  🔴 oltre». Le fasce si calcolano su tutta la zona, quindi cambiano da posto a posto.
    private func legenda() -> String {
        let conPrezzo = distributori.filter { $0.prezzo != nil }
        let maxVerde = conPrezzo.filter { $0.fascia == .economico }.compactMap(\.prezzo).max()
        let maxGiallo = conPrezzo.filter { $0.fascia == .medio }.compactMap(\.prezzo).max()
        var parti: [String] = []
        if let maxVerde { parti.append("🟢≤\(Logica.formattaPrezzo(maxVerde))") }
        if let maxGiallo { parti.append("🟡≤\(Logica.formattaPrezzo(maxGiallo))") }
        if conPrezzo.contains(where: { $0.fascia == .caro }) { parti.append("🔴>") }
        return parti.count < 2 ? titoloSezione() : parti.joined(separator: " ")
    }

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
            aggiornaElenco()
            return
        }
        scelto = nil
        mappa.title = legenda()
        mostraPunti(Array(conPrezzo.prefix(puntiSullaMappa)), selezionato: nil)
        aggiornaElenco()
    }

    private func mostraPunti(_ lista: [Distributore], selezionato: Int?) {
        puntiMostrati = lista
        ignoraRegioneFinoA = Date().addingTimeInterval(2)
        mappa.setPointsOfInterest(lista.enumerated().map { i, d in
            puntoDiInteresse(d, numero: i + 1, evidenziato: d.impianto.id == scelto)
        }, selectedIndex: selezionato ?? NSNotFound)
    }

    /// Senza l'elenco, i messaggi vanno nel titolo della mappa.
    private func mostraMessaggio(_ titolo: String, _ sottotitolo: String) {
        mappa?.title = titolo
    }

    // MARK: € Più basso e Più vicino

    /// Come i pulsanti in basso a sinistra dell'app: sceglie il distributore, lo mette al numero 1
    /// con il segnaposto evidenziato e apre la sua scheda (con Naviga). Niente voce né domanda.
    private func scegli(piuVicino: Bool) {
        guard let d = piuVicino ? Logica.piuVicino(distributori) : Logica.piuEconomico(distributori) else {
            avviso("Nessun prezzo recente \(Preferenze.attuali.descrizione.lowercased()) qui vicino")
            return
        }
        var lista = puntiMostrati.filter { $0.impianto.id != d.impianto.id }
        lista.insert(d, at: 0)
        if lista.count > puntiSullaMappa { lista.removeLast() }
        scelto = d.impianto.id
        mostraPunti(lista, selezionato: 0)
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
    private func puntoDiInteresse(_ d: Distributore, numero: Int, evidenziato: Bool = false) -> CPPointOfInterest {
        let imp = d.impianto
        let luogo = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: imp.lat, longitude: imp.lon)))
        let titolo = titoloScheda(imp)
        luogo.name = titolo
        let distanza = "\(Logica.formattaDistanza(d.distanza)) · circa \(Logica.minutiInAuto(d.distanza)) min"
        let prezzo = "\(testoPrezzo(d)) · \(Preferenze.attuali.descrizione)"
        let quando = [testoFascia(d), "prezzo \(Logica.quando(d.dataPrezzo))"].compactMap { $0 }.joined(separator: " · ")
        // Riga del riquadro corta, una sola riga: il numero del segnaposto, il prezzo e la distanza
        let punto = CPPointOfInterest(
            location: luogo,
            title: "\(numero) · \(Logica.formattaPrezzo(d.prezzo)) € · \(Logica.formattaDistanza(d.distanza))",
            subtitle: nil,
            summary: nil,
            detailTitle: titolo,
            detailSubtitle: "\(prezzo) · \(distanza)",
            detailSummary: "\(Logica.indirizzo(imp)) · \(quando)",
            pinImage: Disegni.numero(numero, colore: Disegni.colore(d.fascia), selezionato: evidenziato)
        )
        punto.selectedPinImage = Disegni.numero(numero, colore: Disegni.colore(d.fascia), selezionato: true)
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
        guard let url = URL(string: "maps://?daddr=\(d.impianto.lat),\(d.impianto.lon)&dirflg=d") else { return }
        scena.open(url, options: nil, completionHandler: nil)
    }

    // MARK: Pagina Elenco

    private func apriElenco() {
        aggiornaElenco()
        guard controller.topTemplate !== elenco else { return }
        sopraLaMappa(elenco)
    }

    /// Tutti i distributori trovati, dal più economico, con lo stesso numero e colore dei segnaposti.
    private func aggiornaElenco() {
        guard let elenco else { return }
        let massimo = min(righeElenco, CPListTemplate.maximumItemCount)
        let righe = distributori.filter { $0.prezzo != nil }.prefix(massimo).enumerated().map { i, d -> CPListItem in
            let imp = d.impianto
            let riga = CPListItem(text: "\(Logica.formattaPrezzo(d.prezzo)) € · \(Logica.titolo(imp))",
                                  detailText: "\(Logica.formattaDistanza(d.distanza)) · \(Logica.indirizzo(imp))",
                                  image: Disegni.numero(i + 1, colore: Disegni.colore(d.fascia)))
            riga.accessoryType = .disclosureIndicator
            riga.handler = { [weak self] _, fatto in
                Task { @MainActor in
                    self?.mostraSullaMappa(d)
                    fatto()
                }
            }
            return riga
        }
        elenco.emptyViewTitleVariants = ["Nessun prezzo \(Preferenze.attuali.descrizione.lowercased()) qui vicino"]
        elenco.updateSections([CPListSection(items: righe, header: "\(Preferenze.attuali.descrizione) · dal più economico",
                                             sectionIndexTitle: nil)])
    }

    // MARK: Pagina Scelte

    /// Fueling: CarPlay accetta al massimo 3 schermate una sopra l'altra («Cosa cerchi?», Mappa e una terza),
    /// altrimenti l'app si chiude. Elenco e Scelte sono quindi tutte e due la terza: da Elenco a Scelte
    /// si toglie l'Elenco e si apre Scelte, e la freccia ‹ di Scelte riporta alla Mappa.
    private func apriImpostazioni() {
        aggiornaImpostazioni()
        guard controller.topTemplate !== impostazioni else { return }
        sopraLaMappa(impostazioni)
    }

    /// Apre la schermata come terza, sopra la Mappa, togliendo prima quella che c'era.
    private func sopraLaMappa(_ t: CPTemplate) {
        if controller.topTemplate === mappa {
            controller.pushTemplate(t, animated: true, completion: nil)
        } else {
            controller.pop(to: mappa, animated: false) { [weak self] _, _ in
                Task { @MainActor in self?.controller.pushTemplate(t, animated: true, completion: nil) }
            }
        }
    }

    /// Tocco su una riga dell'Elenco: torna alla Mappa con quel distributore selezionato (si apre la sua scheda).
    private func mostraSullaMappa(_ d: Distributore) {
        controller.pop(to: mappa, animated: true) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                var lista = self.puntiMostrati
                if !lista.contains(where: { $0.impianto.id == d.impianto.id }) {
                    lista.insert(d, at: 0)
                    if lista.count > self.puntiSullaMappa { lista.removeLast() }
                }
                self.mostraPunti(lista, selezionato: lista.firstIndex { $0.impianto.id == d.impianto.id })
            }
        }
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
        impostazioni.updateSections([
            CPListSection(items: carburanti, header: "Carburante", sectionIndexTitle: nil),
            CPListSection(items: modi, header: "Rifornimento", sectionIndexTitle: nil),
            CPListSection(items: raggi, header: "Raggio di ricerca", sectionIndexTitle: nil)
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
        aggiornaElenco()
        mappa.title = titoloSezione()
        if seguiPosizione, let qui = Posizione.condivisa.ultima {
            carica(attorno: qui, raggio: Preferenze.attuali.raggioMetri)
        } else if let centro = centroRicerca {
            carica(attorno: centro, raggio: Preferenze.attuali.raggioMetri)
        }
    }
}
