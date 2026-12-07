import XCTest
@testable import QuiDistributori

/// Sezioni Colonnine e Parcheggi: stessi casi dei test Kotlin (android/core/…/SezioniTest.kt).
final class SezioniTests: XCTestCase {
    let tesseraColonnine = """
    {"d":[
     {"i":"IT*A*1","o":"Enel X","a":"VIA ROMA 1","c":"TORINO","la":45.07,"lo":7.68,"h":1,
      "e":[[150,"DC","CCS2",2,0,0.59,"P",0,0.1],[22,"AC","Tipo 2",2,1,0.49,"P"]]},
     {"i":"IT*B*2","o":"Be Charge","a":"Corso Francia 10","c":"Torino","la":45.08,"lo":7.65,"e":[[22,"AC","Tipo 2",4,0,null,null]]},
     {"i":"IT*C*3","o":"","a":"","c":"COLLEGNO","la":45.077,"lo":7.57,"e":[[50,"DC","CCS2",1,0,0.69,"O"]]},
     {"i":"IT*D*4","o":"Lontana","a":"","c":"MILANO","la":45.46,"lo":9.19,"e":[[50,"DC","CCS2",1,0,0.1,"P"]]}
    ]}
    """.data(using: .utf8)!

    func testLetturaColonnine() throws {
        let c = try Colonnine.tessera(tesseraColonnine)
        XCTAssertEqual(c.count, 4)
        XCTAssertTrue(c[0].h24)
        XCTAssertEqual(c[0].gruppi[0], GruppoPrese(kw: 150, corrente: "DC", connettore: "CCS2", posti: 2, guasti: 0,
                                                   prezzo: 0.59, attivazione: 0, minuto: 0.1))
        XCTAssertNil(c[1].gruppi[0].prezzo)
        XCTAssertEqual(Colonnine.titolo(c[2]), "Colonnina")
        XCTAssertEqual(Colonnine.indirizzo(c[0]), "Via Roma 1, Torino")
    }

    func testColonnineNelRaggioEFasce() throws {
        let c = try Colonnine.tessera(tesseraColonnine)
        let tutte = Colonnine.prepara(c, lat: 45.07, lon: 7.68, raggio: 10_000, filtro: .tutte)
        XCTAssertEqual(tutte.count, 3, "Milano è fuori")
        let prima = try XCTUnwrap(tutte.first { $0.colonnina.id == "IT*A*1" })
        XCTAssertEqual(prima.posti, 4)
        XCTAssertEqual(prima.guasti, 1)
        XCTAssertEqual(prima.kw, 150)
        XCTAssertEqual(prima.prezzo, 0.49)
        XCTAssertEqual(prima.fascia, .economico)
        XCTAssertEqual(tutte.first { $0.colonnina.id == "IT*C*3" }?.fascia, .caro)
        XCTAssertEqual(tutte.first { $0.colonnina.id == "IT*B*2" }?.fascia, .nd)
        XCTAssertEqual(Colonnine.prepara(c, lat: 45.07, lon: 7.68, raggio: 10_000, filtro: .hpc).map(\.colonnina.id), ["IT*A*1"])
        XCTAssertEqual(Colonnine.ordina(tutte, perPrezzo: true).map(\.colonnina.id), ["IT*A*1", "IT*C*3", "IT*B*2"])
        XCTAssertEqual(Colonnine.ordina(tutte, perPrezzo: false).first?.colonnina.id, "IT*A*1")
        XCTAssertEqual(Colonnine.righeGruppi(prima), ["150 kW DC · CCS2 · 2 posti · 0,59 €/kWh · 0,10 €/min",
                                                      "22 kW AC · Tipo 2 · 2 posti (1 guasti) · 0,49 €/kWh"])
        XCTAssertEqual(Colonnine.testoPrezzo(0.519), "52 c/kWh")
        XCTAssertEqual(Colonnine.kw(7.4), "7,4 kW")
    }

    let overpass = """
    {"elements":[
     {"type":"node","id":1,"lat":45.0701,"lon":7.6801,"tags":{"amenity":"parking","name":"Parcheggio Stazione","fee":"yes","capacity":"120","parking":"multi-storey"}},
     {"type":"way","id":2,"bounds":{"minlat":45.071,"minlon":7.681,"maxlat":45.0715,"maxlon":7.6817},"tags":{"amenity":"parking","fee":"no"}},
     {"type":"way","id":3,"bounds":{"minlat":45.072,"minlon":7.682,"maxlat":45.0721,"maxlon":7.6821},"tags":{"amenity":"parking","access":"private"}},
     {"type":"node","id":4,"lat":45.0702,"lon":7.6802,"tags":{"amenity":"parking_space"}},
     {"type":"node","id":5,"lat":45.2,"lon":7.9,"tags":{"amenity":"parking"}},
     {"type":"node","id":1,"lat":45.0701,"lon":7.6801,"tags":{"amenity":"parking"}}
    ]}
    """.data(using: .utf8)!

    func testLetturaParcheggi() throws {
        let p = try Parcheggi.analizza(overpass, lat: 45.07, lon: 7.68, raggio: 1_000)
        XCTAssertEqual(p.map(\.id), ["node/1", "way/2"])
        XCTAssertEqual(p[0].tariffa, .pagamento)
        XCTAssertEqual(p[0].capienza, 120)
        XCTAssertTrue(p[0].coperto)
        XCTAssertEqual(Parcheggi.riassunto(p[0]), "A pagamento · 120 posti · multipiano")
        XCTAssertEqual(p[1].tariffa, .gratuito)
        XCTAssertTrue(p[1].capienzaStimata)
        XCTAssertEqual(Parcheggi.titolo(p[1]), "Area di sosta")
        XCTAssertEqual(Parcheggi.filtra(p, .gratuiti).map(\.id), ["way/2"])
        XCTAssertEqual(Parcheggi.filtra(p, .coperti).map(\.id), ["node/1"])
        XCTAssertEqual(Parcheggi.tariffa(["fee": "Mo-Fr 08:00-19:00"]), .pagamento)
        XCTAssertEqual(Parcheggi.tariffa([:]), .sconosciuto)
    }

    func testSegnalazioni() throws {
        let adesso = try XCTUnwrap(Parcheggi.dataISO("2026-12-07T20:00:00Z"))
        let json = """
        [{"id":3,"lat":45.0701,"lon":7.6801,"stato":"occupato","created_at":"2026-12-07T19:55:00.123+00:00"},
         {"id":2,"lat":45.07011,"lon":7.68011,"stato":"libero","created_at":"2026-12-07T19:50:00+00:00"},
         {"id":1,"lat":45.0720,"lon":7.6800,"stato":"libero","created_at":"2026-12-07T19:40:00+00:00"},
         {"id":0,"lat":45.0730,"lon":7.6800,"stato":"libero","created_at":"2026-12-07T17:00:00+00:00"}]
        """.data(using: .utf8)!
        let s = try Parcheggi.segnalazioni(json, lat: 45.07, lon: 7.68, raggio: 1_000, adesso: adesso)
        XCTAssertEqual(s.count, 1, "la prima è superata da «occupato», l'ultima è troppo vecchia")
        XCTAssertEqual(s.first?.minutiFa, 20)
        XCTAssertEqual(Parcheggi.eta(20), "20 min fa")
        XCTAssertEqual(testoRaggio(500), "500 m")
        XCTAssertEqual(testoRaggio(2_000), "2 km")
    }
}
