import CarPlay

/// La sezione aperta su CarPlay (Distributori, Parcheggi o Colonnine).
@MainActor
protocol SezioneCarPlayAttiva: AnyObject {
    func avvia()
    func ferma()
}

/// Prima schermata su CarPlay: «Cosa cerchi?». Ogni voce apre la sua sezione sopra questa lista,
/// così la freccia ‹ di CarPlay in alto a sinistra riporta qui. La scelta non viene ricordata.
@MainActor
final class SceltaCarPlay: NSObject, CPInterfaceControllerDelegate {
    private let scena: CPTemplateApplicationScene
    private let controller: CPInterfaceController
    private var sezione: SezioneCarPlayAttiva?
    private var lista: CPListTemplate?

    init(scena: CPTemplateApplicationScene, controller: CPInterfaceController) {
        self.scena = scena
        self.controller = controller
        super.init()
    }

    func avvia() {
        controller.delegate = self
        mostraScelta()
        Posizione.condivisa.avvia()
    }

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
                self.sezione?.ferma()
                let nuova = crea()
                self.sezione = nuova
                nuova.avvia()
                fatto()
            }
        }
        return v
    }

    // MARK: CPInterfaceControllerDelegate

    /// Con la freccia ‹ si torna a «Cosa cerchi?»: la sezione smette di seguire la posizione e di parlare.
    nonisolated func templateDidAppear(_ aTemplate: CPTemplate, animated: Bool) {
        Task { @MainActor in
            guard aTemplate === self.lista, let s = self.sezione else { return }
            s.ferma()
            self.sezione = nil
        }
    }
}
