import CarPlay

/// «Naviga» su CarPlay: stessa regola di Siri e Comandi Rapidi (Navigazione.apri), cioè Google Maps se è
/// installato sull'iPhone, altrimenti Mappe di Apple. Il link si apre dalla scena CarPlay, così il navigatore
/// parte sul cruscotto. Se Google Maps non risponde si ripiega su Mappe.
@MainActor
enum NavigatoreCarPlay {
    static func apri(latitudine: Double, longitudine: Double, scena: CPTemplateApplicationScene) {
        let coordinate = "\(latitudine),\(longitudine)"
        let mappe = URL(string: "maps://?daddr=\(coordinate)&dirflg=d")!
        let google = URL(string: "comgooglemaps://?daddr=\(coordinate)&directionsmode=driving")!
        guard UIApplication.shared.canOpenURL(URL(string: "comgooglemaps://")!) else {
            scena.open(mappe, options: nil, completionHandler: nil)
            return
        }
        scena.open(google, options: nil) { riuscito in
            NSLog("QUICAR_NAVIGA google %@", riuscito ? "ok" : "no, uso Mappe")
            if !riuscito { Task { @MainActor in scena.open(mappe, options: nil, completionHandler: nil) } }
        }
    }
}
