import CarPlay

/// Pagine che il giro del simulatore apre in una sezione.
enum PaginaProva { case scelte, mappa, elenco, primo }

#if DEBUG
/// Solo nel simulatore di GitHub (versione Debug, variabile QUICAR_GIRO=1): apre da solo, una dopo l'altra,
/// le pagine di CarPlay, con tutte e due le pagine iniziali, così il server può fotografarle.
/// Il passo attuale va nel file Documents/giro.txt; lo script del server fa la foto quando cambia.
/// Nell'app vera (Release, TestFlight) questo codice non c'è.
@MainActor
enum GiroSimulatore {
    static var attivo: Bool { ProcessInfo.processInfo.environment["QUICAR_GIRO"] == "1" }

    private static var file: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("giro.txt")
    }

    private static func passo(_ nome: String) {
        try? nome.write(to: file!, atomically: true, encoding: .utf8)
        NSLog("QUICAR_GIRO \(nome)")
    }

    private static func attendi(_ secondi: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(secondi * 1_000_000_000))
    }

    /// `apri(i)`: apre la sezione i di «Cosa cerchi?» e la restituisce; `torna()`: torna a «Cosa cerchi?».
    static func parti(apri: @escaping (Int) -> SezioneCarPlayAttiva?, torna: @escaping () async -> Void) {
        Task { @MainActor in
            let pagina = PaginaIniziale.scelta
            await attendi(4)
            passo("00-cosa-cerchi")
            await attendi(6)
            var n = 1
            for (modo, nomeModo) in [(PaginaIniziale.elenco, "elenco"), (.mappa, "mappa")] {
                PaginaIniziale.scelta = modo
                for (i, nome) in ["distributori", "parcheggi", "colonnine"].enumerated() {
                    guard let sezione = apri(i) else { continue }
                    let base = String(format: "%02d", n) + "-\(nomeModo)-\(nome)"
                    await attendi(12)   // il tempo di scaricare i dati
                    passo("\(base)-a-prima-pagina")
                    await attendi(6)
                    sezione.prova(.primo)
                    await attendi(4)
                    passo("\(base)-b-dettagli")
                    await attendi(6)
                    sezione.prova(modo == .elenco ? .mappa : .elenco)
                    await attendi(4)
                    passo("\(base)-c-\(modo == .elenco ? "mappa" : "elenco")")
                    await attendi(6)
                    if n == 1 {
                        // prova di «Tu»: il server sposta la posizione di circa 200 m, poi la mappa si deve riposizionare
                        passo("\(base)-c2-spostato")
                        await attendi(36)
                        passo("\(base)-c3-dopo-30-secondi")
                        await attendi(6)
                    }
                    sezione.prova(.scelte)
                    await attendi(4)
                    passo("\(base)-d-scelte")
                    await attendi(6)
                    await torna()
                    await attendi(3)
                    n += 1
                }
            }
            PaginaIniziale.scelta = pagina
            passo("99-fine")
        }
    }
}
#endif
