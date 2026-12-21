import CarPlay
import MapKit

/// La mappa dei punti di interesse di CarPlay non segue la posizione (solo le app di navigazione possono farlo)
/// e il tasto ➤ in alto a destra non si può premere dall'app. Qui Car quindi aggiunge un segnaposto «Tu»
/// nella posizione attuale e ogni 30 secondi rimanda i punti alla mappa: CarPlay inquadra sempre tutti i punti
/// ricevuti, così la mappa si riposiziona tenendo dentro te e il punto scelto (richiesta di paolo, 21/12).
@MainActor
enum SeguiPosizione {
    static let ogniSecondi: Double = 30

    /// I punti della mappa con in fondo «Tu» (in fondo: gli indici degli altri punti non cambiano).
    static func conTu(_ punti: [CPPointOfInterest]) -> [CPPointOfInterest] {
        guard !punti.isEmpty, let qui = Posizione.condivisa.ultima else { return punti }
        #if DEBUG
        NSLog("QUICAR_TU \(qui.coordinate.latitude),\(qui.coordinate.longitude) punti=\(punti.count)")
        #endif
        let luogo = MKMapItem(placemark: MKPlacemark(coordinate: qui.coordinate))
        luogo.name = "Tu"
        let tu = CPPointOfInterest(location: luogo, title: "Tu sei qui", subtitle: nil, summary: nil,
                                   detailTitle: nil, detailSubtitle: nil, detailSummary: nil,
                                   pinImage: Disegni.etichetta("Tu", colore: .systemBlue))
        return punti + [tu]
    }

    /// Chiama `ridisegna` ogni 30 secondi finché il compito non viene fermato (uscendo dalla sezione).
    static func avvia(_ ridisegna: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(ogniSecondi * 1_000_000_000))
                guard !Task.isCancelled else { break }
                ridisegna()
            }
        }
    }
}
