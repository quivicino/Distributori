import CarPlay

/// La sezione aperta su CarPlay (Distributori, Parcheggi o Colonnine).
@MainActor
protocol SezioneCarPlayAttiva: AnyObject {
    func avvia()
    func ferma()
}

/// Prima schermata su CarPlay: «Cosa cerchi?». Ogni voce apre la sua sezione; il pulsante
/// «Cosa cerchi?» in alto a sinistra di ogni sezione riporta qui. La scelta non viene ricordata.
@MainActor
final class SceltaCarPlay {
    private let scena: CPTemplateApplicationScene
    private let controller: CPInterfaceController
    private var sezione: SezioneCarPlayAttiva?

    init(scena: CPTemplateApplicationScene, controller: CPInterfaceController) {
        self.scena = scena
        self.controller = controller
    }

    func avvia() {
        mostraScelta(animata: false)
        Posizione.condivisa.avvia()
    }

    func ferma() {
        sezione?.ferma()
        sezione = nil
    }

    private func mostraScelta(animata: Bool) {
        sezione?.ferma()
        sezione = nil
        let voci = [
            voce("Distributori di benzina", "Prezzi di benzina, gasolio, GPL e metano", "SezioneDistributori") { [unowned self] in
                let s = InterfacciaCarPlay(scena: scena, controller: controller)
                s.torna = { [weak self] in self?.mostraScelta(animata: true) }
                return s
            },
            voce("Parcheggi", "Parcheggi vicini e posti liberi segnalati", "SezioneParcheggi") { [unowned self] in
                InterfacciaParcheggi(scena: scena, controller: controller) { [weak self] in self?.mostraScelta(animata: true) }
            },
            voce("Colonnine di ricarica", "Colonnine per auto elettriche e prezzi", "SezioneColonnine") { [unowned self] in
                InterfacciaColonnine(scena: scena, controller: controller) { [weak self] in self?.mostraScelta(animata: true) }
            }
        ]
        let lista = CPListTemplate(title: "Cosa cerchi?", sections: [CPListSection(items: voci)])
        controller.setRootTemplate(lista, animated: animata, completion: nil)
    }

    private func voce(_ titolo: String, _ testo: String, _ immagine: String, crea: @escaping () -> SezioneCarPlayAttiva) -> CPListItem {
        let v = CPListItem(text: titolo, detailText: testo, image: UIImage(named: immagine))
        v.accessoryType = .disclosureIndicator
        v.handler = { [weak self] _, fatto in
            Task { @MainActor in
                guard let self else { return fatto() }
                let nuova = crea()
                self.sezione = nuova
                nuova.avvia()
                fatto()
            }
        }
        return v
    }

    /// Pulsante in alto a sinistra di ogni sezione per tornare alla scelta.
    static func pulsanteScelta(_ torna: @escaping () -> Void) -> CPBarButton {
        CPBarButton(title: "Cosa cerchi?") { _ in
            Task { @MainActor in torna() }
        }
    }
}
