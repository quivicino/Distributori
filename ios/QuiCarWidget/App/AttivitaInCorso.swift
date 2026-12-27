#if QUICAR_PROVA_WIDGET
import ActivityKit
import Foundation

/// PROVA (solo simulatore): avvia l'attività in tempo reale del distributore scelto su CarPlay.
/// Ne tiene una sola: quella nuova sostituisce la precedente.
@MainActor
enum AttivitaInCorso {
    static func avvia(nome: String, prezzo: String, carburante: String, distanza: String) {
        guard #available(iOS 16.2, *) else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            NSLog("QUICAR_ATTIVITA disattivate nelle impostazioni")
            return
        }
        Task {
            for vecchia in Activity<AttivitaDistributore>.activities {
                await vecchia.end(nil, dismissalPolicy: .immediate)
            }
            do {
                let a = try Activity.request(
                    attributes: AttivitaDistributore(nome: nome, prezzo: prezzo, carburante: carburante),
                    content: .init(state: .init(distanza: distanza), staleDate: nil))
                NSLog("QUICAR_ATTIVITA avviata %@ %@ %@", a.id, nome, prezzo)
            } catch {
                NSLog("QUICAR_ATTIVITA errore %@", "\(error)")
            }
        }
    }
}
#endif
