import XCTest
@testable import QuiDistributori

/// Controlla che la logica Swift dia gli stessi risultati di core.js.
final class LogicaTests: XCTestCase {
    // Una tessera come quelle pubblicate in dati/ da aggiorna_prezzi.py
    let tessera = """
    {"d":[
     {"i":1001,"b":"Eni","n":"ENI STATION","a":"VIA ROMA 1","c":"TORINO","p":"TO","la":45.07,"lo":7.68,
      "f":[["B","",1.789,1,"2026-11-06T07:10"],["B","",1.899,0,"2026-11-06T07:10"],["G","",1.699,1,"2026-11-05T19:00"],
           ["X","Blue Diesel",1.859,1,null]]},
     {"i":"A12","b":"Pompe Bianche","n":"DISTRIBUTORE DELLA STAZIONE","a":"CORSO FRANCIA 10","c":"TORINO","p":"TO",
      "la":45.08,"lo":7.65,"t":1,"f":[["B","",1.749,1,"2026-11-04T08:00"]]},
     {"i":1003,"b":"Q8","n":"Q8","a":"","c":"COLLEGNO","p":"TO","la":45.077,"lo":7.57,"f":[["B","",1.819,1,"2026-11-06T06:00"]]},
     {"i":1004,"b":"IP","n":"IP","a":"VIA LONTANA","c":"MILANO","p":"MI","la":45.46,"lo":9.19,"f":[["B","",1.5,1,"2026-11-06T06:00"]]}
    ]}
    """.data(using: .utf8)!

    func testLetturaTessera() throws {
        let t = try JSONDecoder().decode(Tessera.self, from: tessera)
        XCTAssertEqual(t.d.count, 4)
        XCTAssertEqual(t.d[0].id, "1001")
        XCTAssertEqual(t.d[1].id, "A12")
        XCTAssertTrue(t.d[1].autostrada)
        XCTAssertEqual(t.d[0].prezzi.count, 4)
        XCTAssertEqual(t.d[0].prezzi[3], VocePrezzo(categoria: "X", nome: "Blue Diesel", prezzo: 1.859, isSelf: true, data: nil))
    }

    func testMarchi() throws {
        XCTAssertEqual(Logica.gruppoMarchio("Agip Eni"), "eni")
        XCTAssertEqual(Logica.gruppoMarchio("Api-Ip"), "ip")
        XCTAssertEqual(Logica.gruppoMarchio("Q8"), "q8")
        XCTAssertEqual(Logica.gruppoMarchio("Esso"), "esso")
        XCTAssertEqual(Logica.gruppoMarchio("Tamoil"), "tamoil")
        XCTAssertEqual(Logica.gruppoMarchio("Pompe Bianche"), "bianche")
        XCTAssertEqual(Logica.gruppoMarchio(""), "bianche")
        XCTAssertEqual(Logica.gruppoMarchio("Energas"), "altri")
        XCTAssertEqual(Logica.leggiMarchi("eni, q8,sconosciuto"), ["eni", "q8"])
        XCTAssertNil(Logica.leggiMarchi(""))
        XCTAssertNil(Logica.leggiMarchi(Logica.marchi.joined(separator: ",")))
        // Il filtro viene dopo le fasce: Eni resta della fascia calcolata su tutta la zona
        let t = try JSONDecoder().decode(Tessera.self, from: tessera)
        let tutti = Logica.prepara(t.d, lat: 45.07, lon: 7.66, raggio: 10_000, carburante: .benzina, modo: .selfService)
        let soloEni = Logica.soloMarchi(tutti, Logica.leggiMarchi("eni"))
        XCTAssertEqual(soloEni.map(\.id), ["1001"])
        XCTAssertEqual(soloEni.first?.fascia, tutti.first { $0.id == "1001" }?.fascia)
    }

    func testPreparaEFasce() throws {
        let t = try JSONDecoder().decode(Tessera.self, from: tessera)
        let lista = Logica.prepara(t.d, lat: 45.07, lon: 7.66, raggio: 10_000, carburante: .benzina, modo: .selfService)
        XCTAssertEqual(lista.count, 3, "Milano è fuori dal raggio")
        let ordinati = Logica.ordinaPerPrezzo(lista)
        XCTAssertEqual(ordinati.map(\.id), ["A12", "1001", "1003"])
        XCTAssertEqual(ordinati.map(\.fascia), [.economico, .medio, .caro])

        let servito = Logica.prepara(t.d, lat: 45.07, lon: 7.66, raggio: 10_000, carburante: .benzina, modo: .servito)
        XCTAssertEqual(servito.filter { $0.prezzo != nil }.map(\.id), ["1001"])
        XCTAssertEqual(servito.first { $0.id == "1001" }?.fascia, .economico, "un solo prezzo: economico")
        XCTAssertEqual(servito.first { $0.id == "1003" }?.fascia, .nd)
    }

    func testTessereNelRaggio() {
        // Stesso calcolo di DL.tessereNelRaggio(45.07, 7.66, 5000, 0.25)
        let nomi = Logica.tessereNelRaggio(lat: 45.07, lon: 7.66, raggio: 5_000, passo: 0.25)
        XCTAssertEqual(nomi, ["t_180_30.json"])
        let bordo = Logica.tessereNelRaggio(lat: 45.01, lon: 7.51, raggio: 5_000, passo: 0.25)
        XCTAssertEqual(Set(bordo), ["t_179_29.json", "t_179_30.json", "t_180_29.json", "t_180_30.json"])
    }

    func testTesti() throws {
        let t = try JSONDecoder().decode(Tessera.self, from: tessera)
        XCTAssertEqual(Logica.titolo(t.d[0]), "Eni")
        XCTAssertEqual(Logica.titolo(t.d[1]), "Distributore della Stazione")
        XCTAssertEqual(Logica.indirizzo(t.d[0]), "Via Roma 1, Torino (TO)")
        XCTAssertEqual(Logica.indirizzo(t.d[2]), "Collegno (TO)")
        XCTAssertEqual(Logica.capitalizza("VIA DELL'ACQUA E DEL SOLE"), "Via Dell'Acqua e del Sole")
        XCTAssertEqual(Logica.capitalizza("Già Misto"), "Già Misto")
        XCTAssertEqual(Logica.formattaPrezzo(1.789), "1,789")
        XCTAssertEqual(Logica.formattaPrezzo(nil), "–")
        XCTAssertEqual(Logica.formattaDistanza(234), "230 m")
        XCTAssertEqual(Logica.formattaDistanza(2345), "2,3 km")
    }

    func testTabellaPrezzi() throws {
        let t = try JSONDecoder().decode(Tessera.self, from: tessera)
        let righe = Logica.tabellaPrezzi(t.d[0])
        XCTAssertEqual(righe.map(\.nome), ["Benzina", "Gasolio", "Blue Diesel"])
        XCTAssertEqual(righe[0].prezzoSelf, 1.789)
        XCTAssertEqual(righe[0].prezzoServito, 1.899)
        XCTAssertNil(righe[1].prezzoServito)
    }

    func testQuando() {
        let oggi = Logica.data("2026-11-06T12:00")!
        XCTAssertEqual(Logica.quando("2026-11-06T07:05", oggi: oggi), "oggi alle 7:05")
        XCTAssertEqual(Logica.quando("2026-11-05T19:00", oggi: oggi), "ieri alle 19:00")
        XCTAssertEqual(Logica.quando("2026-11-01T08:00", oggi: oggi), "5 giorni fa (1/11)")
        XCTAssertEqual(Logica.quando(nil, oggi: oggi), "data non indicata")
    }

    func testComandi() throws {
        let t = try JSONDecoder().decode(Tessera.self, from: tessera)
        let lista = Logica.prepara(t.d, lat: 45.07, lon: 7.66, raggio: 10_000, carburante: .benzina, modo: .selfService)
        XCTAssertEqual(Logica.piuEconomico(lista)?.id, "A12")
        XCTAssertEqual(Logica.piuVicino(lista)?.id, "A12")
        let servito = Logica.prepara(t.d, lat: 45.07, lon: 7.66, raggio: 10_000, carburante: .benzina, modo: .servito)
        XCTAssertEqual(Logica.piuVicino(servito)?.id, "1001", "conta solo chi ha il prezzo")
        let pref = Preferenze(carburante: .benzina, modo: .selfService, raggioMetri: 10_000)
        let frase = Logica.fraseComando(try XCTUnwrap(Logica.piuEconomico(lista)), preferenze: pref, piuVicino: false)
        XCTAssertTrue(frase.hasPrefix("Il più economico. Distributore della Stazione. Corso Francia 10, Torino (TO). Benzina self: 1 virgola 749 euro al litro. Tra i più economici in zona."), frase)
        XCTAssertNil(Logica.piuVicino([]))
    }

    /// Stesso testo del riquadro della web app (popupDistributore in app.js).
    func testVoceRiquadro() throws {
        let t = try JSONDecoder().decode(Tessera.self, from: tessera)
        let oggi = Logica.data("2026-11-16T12:00")!
        let lista = Logica.classifica(Logica.prepara(t.d, lat: 45.07, lon: 7.66, raggio: 10_000, carburante: .benzina, modo: .selfService), oggi: oggi)
        let pref = Preferenze(carburante: .benzina, modo: .selfService, raggioMetri: 10_000)
        let a12 = try XCTUnwrap(lista.first { $0.id == "A12" })
        XCTAssertEqual(Logica.voceRiquadro(a12, preferenze: pref, oggi: oggi),
                       "Distributore della Stazione. Corso Francia 10, Torino (TO). Benzina self: 1 virgola 749 euro al litro. " +
                       "Tra i più economici in zona. Attenzione: prezzo non aggiornato da 12 giorni. \(Logica.distanzaParlata(a12.distanza)).")
        XCTAssertTrue(Logica.voceRiquadro(a12, preferenze: pref, km: 3.4, oggi: oggi).hasSuffix(" dalla strada, al chilometro 3 del percorso."))
        XCTAssertEqual(Logica.distanzaParlata(234), "230 metri")
        XCTAssertEqual(Logica.prezzoParlato(1.789), "1 virgola 789")
        XCTAssertEqual(Logica.prezzoParlato(1.059), "1 virgola zero 59")
        XCTAssertEqual(Logica.prezzoParlato(1.005), "1 virgola zero zero 5")
        XCTAssertEqual(Logica.prezzoParlato(2.0), "2 virgola zero")
        XCTAssertEqual(Logica.distanzaParlata(2345), "2,3 chilometri")
    }

    /// Come la web app: i prezzi più vecchi di 10 giorni vanno in fondo; GPL e metano ripiegano sul servito.
    func testPrezziVecchiEGpl() throws {
        let t = try JSONDecoder().decode(Tessera.self, from: tessera)
        let oggi = Logica.data("2026-11-16T12:00")!
        let lista = Logica.classifica(Logica.prepara(t.d, lat: 45.07, lon: 7.66, raggio: 10_000, carburante: .benzina, modo: .selfService), oggi: oggi)
        XCTAssertEqual(Logica.ordinaPerPrezzo(lista, oggi: oggi).map(\.id), ["1001", "1003", "A12"])
        XCTAssertEqual(Logica.piuEconomico(lista, oggi: oggi)?.id, "1001", "A12 costa meno ma il prezzo ha 12 giorni")
        XCTAssertEqual(lista.first { $0.id == "A12" }?.fascia, .economico)

        let gpl = try JSONDecoder().decode(Tessera.self, from: """
        {"d":[{"i":1,"b":"Eni","la":45.07,"lo":7.66,"f":[["L","",0.709,0,"2026-11-15T08:00"]]},
              {"i":2,"b":"Q8","la":45.07,"lo":7.661,"f":[["B","",1.8,1,"2026-11-15T08:00"]]}]}
        """.data(using: .utf8)!)
        let conGpl = Logica.prepara(gpl.d, lat: 45.07, lon: 7.66, raggio: 5_000, carburante: .gpl, modo: .selfService)
        XCTAssertEqual(conGpl.map(\.id), ["1"], "chi non vende GPL non compare")
        XCTAssertEqual(conGpl.first?.prezzo, 0.709)
        XCTAssertEqual(conGpl.first?.prezzoSelf, false)
        XCTAssertTrue(Logica.voceRiquadro(conGpl[0], preferenze: Preferenze(carburante: .gpl, modo: .selfService, raggioMetri: 5_000), oggi: oggi)
            .contains("GPL servito: 0 virgola 709 euro al litro."))
    }

    func testRispostaSi() {
        for si in ["sì", "Si", "sì grazie", "Ok", "vai pure", "certo"] { XCTAssertTrue(Logica.rispostaSi(si), si) }
        for no in ["no", "", "simone", "basta", "Milano"] { XCTAssertFalse(Logica.rispostaSi(no), no) }
    }

    /// Lo stesso link di linkNavigazione e linkTappa in app.js.
    func testLinkNavigatore() {
        XCTAssertEqual(Navigazione.linkGoogle(distributore: "45.1,7.6", arrivo: nil).absoluteString,
                       "https://www.google.com/maps/dir/?api=1&destination=45.1,7.6&travelmode=driving&dir_action=navigate")
        XCTAssertEqual(Navigazione.linkGoogle(distributore: "45.1,7.6", arrivo: "45.4,9.1").absoluteString,
                       "https://www.google.com/maps/dir/?api=1&destination=45.4,9.1&waypoints=45.1,7.6&travelmode=driving&dir_action=navigate")
    }

    func testPercorso() throws {
        let t = try JSONDecoder().decode(Tessera.self, from: tessera)
        // Strada dritta da ovest a est lungo la latitudine 45.07, da Collegno a Torino
        let perc = Percorso([.init(lat: 45.07, lon: 7.55), .init(lat: 45.07, lon: 7.70)])
        XCTAssertEqual(perc.lunghezza, Logica.distanza(45.07, 7.55, 45.07, 7.70), accuracy: 0.001)
        let v = try XCTUnwrap(perc.vicino(lat: 45.08, lon: 7.65, max: 2000))
        XCTAssertEqual(v.dist, 1113, accuracy: 5, "1/100 di grado di latitudine")
        XCTAssertNil(perc.vicino(lat: 45.08, lon: 7.65, max: 1000))
        let lungo = perc.distributori(t.d, fascia: 1000, carburante: .benzina, modo: .selfService)
        XCTAssertEqual(Set(lungo.map(\.d.id)), ["1001", "1003"], "A12 è a 1,1 km dalla strada, Milano lontanissima")
        let q8 = try XCTUnwrap(lungo.first { $0.d.id == "1003" })
        XCTAssertEqual(q8.km, Logica.distanza(45.07, 7.55, 45.07, 7.57) / 1000, accuracy: 0.05)
        XCTAssertFalse(perc.tessere(fascia: 1000, passo: 0.25).isEmpty)
    }
}
