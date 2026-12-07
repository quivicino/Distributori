import CarPlay

/// Si attiva quando l'iPhone si collega a CarPlay. Parte sempre da «Cosa cerchi?».
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaccia: SceltaCarPlay?

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        let nuova = SceltaCarPlay(scena: templateApplicationScene, controller: interfaceController)
        interfaccia = nuova
        nuova.avvia()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        interfaccia?.ferma()
        interfaccia = nil
    }
}
