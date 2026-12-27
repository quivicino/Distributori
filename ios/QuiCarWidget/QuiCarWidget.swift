import WidgetKit
import SwiftUI
import CoreLocation

// PROVA (solo simulatore, non entra ancora in TestFlight): widget piccolo con il distributore
// più economico vicino. Su iPhone sta nella Home; da iOS 26 anche nella pagina widget di CarPlay.
// Usa gli stessi dati e le stesse regole dell'app (Archivio, Logica), senza cambiarle.

struct VoceWidget: TimelineEntry {
    let date: Date
    var prezzo: String? = nil       // "1,829"
    var nome: String = ""           // "Eni"
    var distanza: String = ""       // "1,4 km"
    var carburante: String = ""     // "Benzina self"
    var messaggio: String? = nil

    static let esempio = VoceWidget(date: Date(), prezzo: "1,829", nome: "Eni", distanza: "1,4 km", carburante: "Benzina self")
}

/// Una lettura della posizione (quella recente di iOS, altrimenti una nuova richiesta di massimo 8 secondi).
@MainActor
final class PosizioneWidget: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var attesa: CheckedContinuation<CLLocation?, Never>?

    func leggi() async -> CLLocation? {
        if let l = manager.location, Date().timeIntervalSince(l.timestamp) < 10 * 60 { return l }
        return await withCheckedContinuation { c in
            attesa = c
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.requestLocation()
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.fine(self?.manager.location) }
        }
    }

    private func fine(_ l: CLLocation?) {
        attesa?.resume(returning: l)
        attesa = nil
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        let ultima = l.last
        Task { @MainActor in self.fine(ultima) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {
        Task { @MainActor in self.fine(self.manager.location) }
    }
}

struct FornitoreWidget: TimelineProvider {
    func placeholder(in context: Context) -> VoceWidget { .esempio }

    func getSnapshot(in context: Context, completion: @escaping (VoceWidget) -> Void) {
        if context.isPreview { completion(.esempio); return }
        Task { completion(await Self.calcola()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<VoceWidget>) -> Void) {
        Task {
            let voce = await Self.calcola()
            // iOS decide quando rinfrescare davvero: qui chiediamo ogni 15 minuti
            completion(Timeline(entries: [voce], policy: .after(Date().addingTimeInterval(15 * 60))))
        }
    }

    static func calcola() async -> VoceWidget {
        let pref = Preferenze.attuali
        var voce = VoceWidget(date: Date(), carburante: pref.descrizione)
        guard let pos = await PosizioneWidget().leggi() else {
            NSLog("QUICAR_WIDGET nessuna posizione")
            voce.messaggio = "Apri Qui Car sull'iPhone per dare la posizione"
            return voce
        }
        let lat = pos.coordinate.latitude, lon = pos.coordinate.longitude
        do {
            let impianti = try await ArchivioPrezzi.condiviso.impianti(lat: lat, lon: lon, raggio: pref.raggioMetri)
            let lista = Logica.prepara(impianti, lat: lat, lon: lon, raggio: pref.raggioMetri,
                                       carburante: pref.carburante, modo: pref.modo)
            guard let d = Logica.piuEconomico(lista) else {
                voce.messaggio = "Nessun prezzo entro \(Logica.formattaDistanza(pref.raggioMetri))"
                return voce
            }
            voce.prezzo = Logica.formattaPrezzo(d.prezzo)
            voce.nome = Logica.titolo(d.impianto)
            voce.distanza = Logica.formattaDistanza(d.distanza)
            NSLog("QUICAR_WIDGET %@ %@ %@", voce.prezzo ?? "", voce.nome, voce.distanza)
        } catch {
            NSLog("QUICAR_WIDGET errore %@", error.localizedDescription)
            voce.messaggio = "Prezzi non raggiungibili"
        }
        return voce
    }
}

struct VistaWidget: View {
    let voce: VoceWidget

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("€ Min", systemImage: "fuelpump.fill")
                .font(.caption.bold())
                .foregroundStyle(.green)
            if let prezzo = voce.prezzo {
                Text(prezzo + " €")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(voce.nome).font(.caption.bold()).lineLimit(1)
                Text(voce.distanza + " · " + voce.carburante)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Spacer(minLength: 0)
                Text(voce.messaggio ?? "").font(.caption).lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct WidgetDistributore: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "distributore-piu-economico", provider: FornitoreWidget()) { voce in
            VistaWidget(voce: voce)
        }
        .configurationDisplayName("Distributore più economico")
        .description("Il prezzo più basso vicino a te, con le scelte di Qui Car.")
        .supportedFamilies([.systemSmall])
    }
}

// MARK: Attività in tempo reale (prova)

/// Riquadro dell'attività: su CarPlay (iOS 26) e nello Smart Stack usa la famiglia «small».
struct VistaAttivita: View {
    let nome: String, prezzo: String, distanza: String, carburante: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "fuelpump.fill").foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(nome) · \(prezzo) €").font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Text("\(distanza) · \(carburante)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
    }
}

struct WidgetAttivita: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AttivitaDistributore.self) { ctx in
            VistaAttivita(nome: ctx.attributes.nome, prezzo: ctx.attributes.prezzo,
                          distanza: ctx.state.distanza, carburante: ctx.attributes.carburante)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: "fuelpump.fill").foregroundStyle(.green) }
                DynamicIslandExpandedRegion(.center) { Text("\(ctx.attributes.nome) · \(ctx.attributes.prezzo) €").font(.headline) }
                DynamicIslandExpandedRegion(.trailing) { Text(ctx.state.distanza) }
            } compactLeading: {
                Image(systemName: "fuelpump.fill").foregroundStyle(.green)
            } compactTrailing: {
                Text(ctx.attributes.prezzo)
            } minimal: {
                Image(systemName: "fuelpump.fill").foregroundStyle(.green)
            }
        }
        .supplementalActivityFamilies([.small, .medium])
    }
}

@main
struct QuiCarWidgetBundle: WidgetBundle {
    var body: some Widget {
        WidgetDistributore()
        WidgetAttivita()
    }
}
