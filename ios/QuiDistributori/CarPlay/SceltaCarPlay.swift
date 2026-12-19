import CarPlay

/// La sezione aperta su CarPlay (Distributori, Parcheggi o Colonnine).
@MainActor
protocol SezioneCarPlayAttiva: AnyObject {
    func avvia()
    func ferma()
    /// Riapre la sezione da capo (cambiata la pagina iniziale fra Elenco e Mappa + menu)
    var riapri: (() -> Void)? { get set }
    /// Apre una pagina della sezione come se l'avessi toccata (giro del simulatore, vedi GiroSimulatore)
    func prova(_ pagina: PaginaProva)
}

/// Prima schermata su CarPlay: «Cosa cerchi?». Ogni voce apre la sua sezione sopra questa lista,
/// così la freccia ‹ di CarPlay in alto a sinistra riporta qui. La scelta non viene ricordata.
@MainActor
final class SceltaCarPlay: NSObject, CPInterfaceControllerDelegate {
    private let scena: CPTemplateApplicationScene
    private let controller: CPInterfaceController
    private var sezione: SezioneCarPlayAttiva?
    private var lista: CPListTemplate?
    /// Come creare la sezione aperta, per riaprirla con l'altra pagina iniziale
    private var creaAttuale: (() -> SezioneCarPlayAttiva)?
    /// true mentre si torna a «Cosa cerchi?» solo per riaprire la sezione: non va chiusa
    private var riaprendo = false

    init(scena: CPTemplateApplicationScene, controller: CPInterfaceController) {
        self.scena = scena
        self.controller = controller
        super.init()
    }

    func avvia() {
        controller.delegate = self
        mostraScelta()
        Posizione.condivisa.avvia()
        #if DEBUG
        if GiroSimulatore.attivo { avviaGiro() }
        #endif
    }

    #if DEBUG
    private var crea: [() -> SezioneCarPlayAttiva] = []

    private func avviaGiro() {
        GiroSimulatore.parti(apri: { [weak self] i in
            guard let self, i < self.crea.count else { return nil }
            self.creaAttuale = self.crea[i]
            self.apriSezione()
            return self.sezione
        }, torna: { [weak self] in
            guard let self, let lista = self.lista else { return }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                self.controller.pop(to: lista, animated: false) { _, _ in c.resume() }
            }
        })
    }
    #endif

    func ferma() {
        sezione?.ferma()
        sezione = nil
    }

    private func mostraScelta() {
        let voci = [
            voce("Distributori di benzina", "Prezzi di benzina, gasolio, GPL e metano", "SezioneDistributori") { [unowned self] in
                InterfacciaCarPlay(scena: scena, controller: controller)
            },
            voce("Parcheggi", "Parcheggi vicini e posti liberi segnalati", "SezioneParcheggi") { [unowned self] in
                InterfacciaParcheggi(scena: scena, controller: controller)
            },
            voce("Colonnine di ricarica", "Colonnine per auto elettriche e prezzi", "SezioneColonnine") { [unowned self] in
                InterfacciaColonnine(scena: scena, controller: controller)
            }
        ]
        #if DEBUG
        crea = [
            { [unowned self] in InterfacciaCarPlay(scena: scena, controller: controller) },
            { [unowned self] in InterfacciaParcheggi(scena: scena, controller: controller) },
            { [unowned self] in InterfacciaColonnine(scena: scena, controller: controller) }
        ]
        #endif
        let nuova = CPListTemplate(title: "Cosa cerchi?", sections: [CPListSection(items: voci)])
        lista = nuova
        controller.setRootTemplate(nuova, animated: false, completion: nil)
    }

    private func voce(_ titolo: String, _ testo: String, _ immagine: String, crea: @escaping () -> SezioneCarPlayAttiva) -> CPListItem {
        let v = CPListItem(text: titolo, detailText: testo, image: UIImage(named: immagine))
        v.accessoryType = .disclosureIndicator
        v.handler = { [weak self] _, fatto in
            Task { @MainActor in
                guard let self else { return fatto() }
                self.creaAttuale = crea
                self.apriSezione()
                fatto()
            }
        }
        return v
    }

    private func apriSezione() {
        guard let creaAttuale else { return }
        sezione?.ferma()
        let nuova = creaAttuale()
        nuova.riapri = { [weak self] in self?.riapriSezione() }
        sezione = nuova
        nuova.avvia()
    }

    /// Torna a «Cosa cerchi?» senza animazione e riapre la stessa sezione (con le stesse scelte).
    private func riapriSezione() {
        guard let lista else { return }
        riaprendo = true
        controller.pop(to: lista, animated: false) { [weak self] _, _ in
            Task { @MainActor in self?.apriSezione() }
        }
    }

    // MARK: CPInterfaceControllerDelegate

    /// Con la freccia ‹ si torna a «Cosa cerchi?»: la sezione smette di seguire la posizione e di parlare.
    nonisolated func templateDidAppear(_ aTemplate: CPTemplate, animated: Bool) {
        Task { @MainActor in
            guard aTemplate === self.lista else {
                self.riaprendo = false   // la sezione riaperta è comparsa
                return
            }
            guard !self.riaprendo, let s = self.sezione else { return }
            s.ferma()
            self.sezione = nil
        }
    }
}
