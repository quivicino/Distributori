package it.quivicino.distributori.core

import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Sezioni Colonnine e Parcheggi: stessi risultati di core.js delle web app (stessi casi dei test iOS). */
class SezioniTest {
    private val tesseraColonnine = """
    {"d":[
     {"i":"IT*A*1","o":"Enel X","a":"VIA ROMA 1","c":"TORINO","la":45.07,"lo":7.68,"h":1,
      "e":[[150,"DC","CCS2",2,0,0.59,"P",0,0.1],[22,"AC","Tipo 2",2,1,0.49,"P"]]},
     {"i":"IT*B*2","o":"Be Charge","a":"Corso Francia 10","c":"Torino","la":45.08,"lo":7.65,"e":[[22,"AC","Tipo 2",4,0,null,null]]},
     {"i":"IT*C*3","o":"","a":"","c":"COLLEGNO","la":45.077,"lo":7.57,"e":[[50,"DC","CCS2",1,0,0.69,"O"]]},
     {"i":"IT*D*4","o":"Lontana","a":"","c":"MILANO","la":45.46,"lo":9.19,"e":[[50,"DC","CCS2",1,0,0.1,"P"]]}
    ]}
    """.trimIndent()

    @Test
    fun letturaColonnine() {
        val c = Colonnine.tessera(tesseraColonnine)
        assertEquals(4, c.size)
        assertTrue(c[0].h24)
        assertEquals(GruppoPrese(150.0, "DC", "CCS2", 2, 0, 0.59, "P", 0.0, 0.1), c[0].gruppi[0])
        assertNull(c[1].gruppi[0].prezzo)
        assertEquals("Colonnina", Colonnine.titolo(c[2]))
        assertEquals("Via Roma 1, Torino", Colonnine.indirizzo(c[0]))
    }

    @Test
    fun colonnineNelRaggioEFasce() {
        val c = Colonnine.tessera(tesseraColonnine)
        val tutte = Colonnine.prepara(c, 45.07, 7.68, 10_000.0, Potenza.TUTTE)
        assertEquals(3, tutte.size)   // Milano è fuori
        val prima = tutte.first { it.colonnina.id == "IT*A*1" }
        assertEquals(4, prima.posti)
        assertEquals(1, prima.guasti)
        assertEquals(150.0, prima.kw)
        assertEquals(0.49, prima.prezzo)
        assertEquals(Fascia.ECONOMICO, prima.fascia)
        assertEquals(Fascia.CARO, tutte.first { it.colonnina.id == "IT*C*3" }.fascia)
        assertEquals(Fascia.ND, tutte.first { it.colonnina.id == "IT*B*2" }.fascia)

        val ultra = Colonnine.prepara(c, 45.07, 7.68, 10_000.0, Potenza.HPC)
        assertEquals(listOf("IT*A*1"), ultra.map { it.colonnina.id })
        assertEquals(0.59, ultra[0].prezzo)
        val lente = Colonnine.prepara(c, 45.07, 7.68, 10_000.0, Potenza.AC)
        assertEquals(setOf("IT*A*1", "IT*B*2"), lente.map { it.colonnina.id }.toSet())

        val perPrezzo = Colonnine.ordina(tutte, perPrezzo = true).map { it.colonnina.id }
        assertEquals(listOf("IT*A*1", "IT*C*3", "IT*B*2"), perPrezzo)
        val perDistanza = Colonnine.ordina(tutte, perPrezzo = false).map { it.colonnina.id }
        assertEquals("IT*A*1", perDistanza.first())
    }

    @Test
    fun testiColonnine() {
        assertEquals("52", Colonnine.centesimi(0.519))
        assertEquals("52 c/kWh", Colonnine.testoPrezzo(0.519))
        assertEquals("22 kW", Colonnine.kw(22.0))
        assertEquals("7,4 kW", Colonnine.kw(7.4))
        val c = Colonnine.prepara(Colonnine.tessera(tesseraColonnine), 45.07, 7.68, 1_000.0, Potenza.TUTTE)
        assertEquals(
            listOf("150 kW DC · CCS2 · 2 posti · 0,59 €/kWh · 0,10 €/min", "22 kW AC · Tipo 2 · 2 posti (1 guasti) · 0,49 €/kWh"),
            Colonnine.righeGruppi(c[0])
        )
    }

    private val overpass = """
    {"elements":[
     {"type":"node","id":1,"lat":45.0701,"lon":7.6801,"tags":{"amenity":"parking","name":"Parcheggio Stazione","fee":"yes","capacity":"120","parking":"multi-storey"}},
     {"type":"way","id":2,"bounds":{"minlat":45.071,"minlon":7.681,"maxlat":45.0715,"maxlon":7.6817},"tags":{"amenity":"parking","fee":"no"}},
     {"type":"way","id":3,"bounds":{"minlat":45.072,"minlon":7.682,"maxlat":45.0721,"maxlon":7.6821},"tags":{"amenity":"parking","access":"private"}},
     {"type":"node","id":4,"lat":45.0702,"lon":7.6802,"tags":{"amenity":"parking_space"}},
     {"type":"node","id":5,"lat":45.2,"lon":7.9,"tags":{"amenity":"parking"}},
     {"type":"node","id":1,"lat":45.0701,"lon":7.6801,"tags":{"amenity":"parking"}}
    ]}
    """.trimIndent()

    @Test
    fun letturaParcheggi() {
        val p = Parcheggi.analizza(overpass, 45.07, 7.68, 1_000.0)
        assertEquals(listOf("node/1", "way/2"), p.map { it.id })
        assertEquals(Tariffa.PAGAMENTO, p[0].tariffa)
        assertEquals(120, p[0].capienza)
        assertTrue(p[0].coperto)
        assertEquals("Multipiano", p[0].tipo)
        assertEquals("A pagamento · 120 posti · multipiano", Parcheggi.riassunto(p[0]))
        assertEquals(Tariffa.GRATUITO, p[1].tariffa)
        assertTrue(p[1].capienzaStimata)
        assertEquals("Parcheggio", Parcheggi.titolo(p[1]))
        assertEquals(listOf("way/2"), Parcheggi.filtra(p, FiltroParcheggi.GRATUITI).map { it.id })
        assertEquals(listOf("node/1"), Parcheggi.filtra(p, FiltroParcheggi.COPERTI).map { it.id })
    }

    @Test
    fun tariffe() {
        assertEquals(Tariffa.PAGAMENTO, Parcheggi.tariffa(mapOf("fee" to "Mo-Fr 08:00-19:00")))
        assertEquals(Tariffa.SCONOSCIUTO, Parcheggi.tariffa(emptyMap()))
    }

    @Test
    fun segnalazioni() {
        val adesso = Instant.parse("2026-12-07T20:00:00Z")
        val json = """[
          {"id":3,"lat":45.0701,"lon":7.6801,"stato":"occupato","created_at":"2026-12-07T19:55:00.123+00:00"},
          {"id":2,"lat":45.07011,"lon":7.68011,"stato":"libero","created_at":"2026-12-07T19:50:00+00:00"},
          {"id":1,"lat":45.0720,"lon":7.6800,"stato":"libero","created_at":"2026-12-07T19:40:00+00:00"},
          {"id":0,"lat":45.0730,"lon":7.6800,"stato":"libero","created_at":"2026-12-07T17:00:00+00:00"}
        ]"""
        val s = Parcheggi.segnalazioni(json, 45.07, 7.68, 1_000.0, adesso)
        assertEquals(1, s.size)          // la prima è superata da «occupato», l'ultima è troppo vecchia
        assertEquals(20, s[0].minutiFa)
        assertEquals("20 min fa", Parcheggi.eta(20))
        assertTrue(Parcheggi.parametriSegnalazioni(45.07, 7.68, 1_000.0, adesso).contains("created_at=gte.2026-12-07T18:00:00Z"))
    }

    @Test
    fun tessereParcheggiDalSito() {
        val indice = """{"passo":0.02,"zone":{"Pavia":{"cartella":"pavia","bbox":[44.98,8.52,45.40,9.56],
            "tessere":["t_2259_457.json","t_2259_458.json","t_2260_457.json"]}}}"""
        // Pavia centro (45.185, 9.155), raggio 1 km: tessere 2259..2259 × 457..458
        assertEquals(listOf("pavia/t_2259_457.json", "pavia/t_2259_458.json"), Parcheggi.tessereDalSito(indice, 45.185, 9.155, 1000.0))
        assertNull(Parcheggi.tessereDalSito(indice, 45.46, 9.19, 1000.0))   // Milano: zona non salvata
        // Indice letto una volta sola: stessa risposta, e la versione viene da dati_osm
        val letto = Parcheggi.leggiIndiceSito(indice.replace("{\"passo\"", "{\"dati_osm\":\"2026-12-05\",\"passo\""))
        assertEquals("2026-12-05", letto.versione)
        assertEquals(listOf("pavia/t_2259_457.json", "pavia/t_2259_458.json"), Parcheggi.tessereDalSito(letto, 45.185, 9.155, 1000.0))
        val unite = Parcheggi.unisciTessere(listOf("""{"elements":[{"id":1}]}""", """{"elements":[{"id":2}]}"""))
        assertEquals("""{"elements":[{"id":1},{"id":2}]}""", unite)
    }
}
