package it.quivicino.distributori.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlin.math.ceil
import kotlin.math.roundToInt

// Sezione «Colonnine di ricarica»: legge i file pubblicati dalla web app Qui Colonnine
// (quivicino.github.io/Colonnine/dati/, prodotti da aggiorna_colonnine.py) e ripete le regole
// di core.js di quella web app. Stessa logica di ios/…/Core/Colonnine.swift.

/** Filtro di potenza, come il menu in alto della web app. */
enum class Potenza(val codice: String, val nome: String, val breve: String) {
    TUTTE("tutte", "Tutte le potenze", "tutte le potenze"),
    AC("ac", "Lenta AC", "ricarica lenta"),
    DC("dc", "Veloce DC", "ricarica veloce"),
    HPC("hpc", "Ultra 150+ kW", "ricarica ultraveloce");

    companion object {
        fun daCodice(codice: String?): Potenza? = entries.firstOrNull { it.codice == codice }
    }
}

/** Gruppo di posti uguali: [kW, "AC"/"DC", connettore, posti, guasti, €/kWh, fonte, € attivazione, €/min]. */
data class GruppoPrese(
    val kw: Double,
    val corrente: String,
    val connettore: String,
    val posti: Int,
    val guasti: Int,
    val prezzo: Double? = null,
    val fonte: String? = null,
    val attivazione: Double? = null,
    val minuto: Double? = null
)

/** Una colonnina come sta nelle tessere del sito Qui Colonnine. */
data class Colonnina(
    val id: String,
    val operatore: String,
    val via: String = "",
    val comune: String = "",
    val lat: Double,
    val lon: Double,
    val gruppi: List<GruppoPrese> = emptyList(),
    val h24: Boolean = false
)

/** Una colonnina entro il raggio, riassunta per la potenza scelta. */
data class ColonninaVicina(
    val colonnina: Colonnina,
    val distanza: Double,
    val gruppi: List<GruppoPrese>,
    val posti: Int,
    val guasti: Int,
    val kw: Double,
    val prezzo: Double?,
    val fascia: Fascia = Fascia.ND
)

object Colonnine {
    const val DATI = "https://quivicino.github.io/Colonnine/dati/"
    const val ULTRA_KW = 150.0

    /** File "dati/t_<i>_<j>.json": { "d": [ colonnine… ] } */
    fun tessera(testo: String): List<Colonnina> {
        val lista = Json.parseToJsonElement(testo).jsonObject["d"] as? JsonArray ?: return emptyList()
        return lista.mapNotNull { (it as? JsonObject)?.let(::colonnina) }
    }

    private fun colonnina(o: JsonObject): Colonnina? {
        val id = o.testo("i") ?: return null
        val lat = o.numero("la") ?: return null
        val lon = o.numero("lo") ?: return null
        return Colonnina(
            id = id,
            operatore = o.testo("o") ?: "",
            via = o.testo("a") ?: "",
            comune = o.testo("c") ?: "",
            lat = lat,
            lon = lon,
            gruppi = (o["e"] as? JsonArray)?.mapNotNull { gruppo(it as? JsonArray) } ?: emptyList(),
            h24 = (o["h"] as? JsonPrimitive)?.intOrNull == 1
        )
    }

    private fun gruppo(a: JsonArray?): GruppoPrese? {
        if (a == null || a.size < 5) return null
        fun num(i: Int): Double? = (a.getOrNull(i) as? JsonPrimitive)?.takeIf { it !is JsonNull }?.doubleOrNull
        fun txt(i: Int): String? = (a.getOrNull(i) as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull
        return GruppoPrese(
            kw = num(0) ?: 0.0,
            corrente = txt(1) ?: "AC",
            connettore = txt(2) ?: "",
            posti = num(3)?.toInt() ?: 0,
            guasti = num(4)?.toInt() ?: 0,
            prezzo = num(5),
            fonte = txt(6),
            attivazione = num(7),
            minuto = num(8)
        )
    }

    fun passa(g: GruppoPrese, filtro: Potenza): Boolean = when (filtro) {
        Potenza.AC -> g.corrente == "AC"
        Potenza.DC -> g.corrente == "DC"
        Potenza.HPC -> g.corrente == "DC" && g.kw >= ULTRA_KW
        Potenza.TUTTE -> true
    }

    /** Colonnine entro il raggio con almeno un posto della potenza scelta (preparaColonnine di core.js). */
    fun prepara(lista: List<Colonnina>, lat: Double, lon: Double, raggio: Double, filtro: Potenza): List<ColonninaVicina> {
        val visti = HashSet<String>()
        val out = lista.mapNotNull { c ->
            if (!visti.add(c.id)) return@mapNotNull null
            val dist = Logica.distanza(lat, lon, c.lat, c.lon)
            if (dist > raggio) return@mapNotNull null
            riassumi(c, filtro, dist)
        }
        return classifica(out)
    }

    private fun riassumi(c: Colonnina, filtro: Potenza, dist: Double): ColonninaVicina? {
        val gruppi = c.gruppi.filter { passa(it, filtro) }
        if (gruppi.isEmpty()) return null
        return ColonninaVicina(
            colonnina = c,
            distanza = dist,
            gruppi = gruppi,
            posti = gruppi.sumOf { it.posti },
            guasti = gruppi.sumOf { it.guasti },
            kw = gruppi.maxOf { it.kw },
            prezzo = gruppi.mapNotNull { it.prezzo }.minOrNull()
        )
    }

    /** Fasce come in core.js: terzo più basso economico, terzo più alto caro (soglie al centesimo). */
    fun classifica(lista: List<ColonninaVicina>): List<ColonninaVicina> {
        val prezzi = lista.mapNotNull { it.prezzo }.sorted()
        val n = prezzi.size
        if (n == 0) return lista
        val minimo = prezzi.first()
        val massimo = prezzi.last()
        val soglia1 = prezzi[(n - 1) / 3]
        val soglia2 = prezzi[ceil(2.0 * (n - 1) / 3.0).toInt()]
        return lista.map { c ->
            val p = c.prezzo ?: return@map c.copy(fascia = Fascia.ND)
            val fascia = when {
                massimo - minimo < 0.005 -> if (p <= minimo + 0.005) Fascia.ECONOMICO else Fascia.CARO
                p <= soglia1 -> Fascia.ECONOMICO
                p >= soglia2 && p > soglia1 -> Fascia.CARO
                else -> Fascia.MEDIO
            }
            c.copy(fascia = fascia)
        }
    }

    /** Per prezzo: chi ha il prezzo prima, dal più economico; a parità la più vicina. Altrimenti per distanza. */
    fun ordina(lista: List<ColonninaVicina>, perPrezzo: Boolean): List<ColonninaVicina> =
        if (perPrezzo) lista.sortedWith(compareBy<ColonninaVicina>({ it.prezzo == null }, { it.prezzo ?: 0.0 }, { it.distanza }))
        else lista.sortedBy { it.distanza }

    /** 0,519 €/kWh → "52" (centesimi, come le etichette della web app) */
    fun centesimi(p: Double?): String = if (p == null) "–" else (p * 100).roundToInt().toString()

    fun euro(p: Double): String = String.format(java.util.Locale.US, "%.2f", p).replace(".", ",")

    fun kw(kw: Double): String = when {
        kw <= 0 -> "? kW"
        kw == Math.floor(kw) -> "${kw.toInt()} kW"
        else -> String.format(java.util.Locale.US, "%.1f kW", kw).replace(".", ",")
    }

    fun titolo(c: Colonnina): String = c.operatore.trim().ifEmpty { "Colonnina" }

    fun indirizzo(c: Colonnina): String =
        listOf(Logica.capitalizza(c.via), Logica.capitalizza(c.comune)).filter { it.isNotBlank() }.joinToString(", ")

    fun testoPosti(n: Int): String = if (n == 1) "1 posto" else "$n posti"

    /** «52 c/kWh» oppure «prezzo non comunicato» */
    fun testoPrezzo(p: Double?): String = if (p == null) "prezzo non comunicato" else "${centesimi(p)} c/kWh"

    /** Righe dei posti per i dettagli: «150 kW DC · CCS2 · 2 posti · 0,59 €/kWh» */
    fun righeGruppi(c: ColonninaVicina): List<String> = c.gruppi.map { g ->
        val parti = mutableListOf("${kw(g.kw)} ${g.corrente}")
        if (g.connettore.isNotBlank()) parti.add(g.connettore)
        parti.add(testoPosti(g.posti) + if (g.guasti > 0) " (${g.guasti} guasti)" else "")
        g.prezzo?.let { parti.add("${euro(it)} €/kWh") }
        g.attivazione?.let { if (it > 0) parti.add("attivazione ${euro(it)} €") }
        g.minuto?.let { if (it > 0) parti.add("${euro(it)} €/min") }
        parti.joinToString(" · ")
    }

    private fun JsonObject.testo(chiave: String): String? {
        val v = this[chiave]
        return if (v is JsonPrimitive && v !is JsonNull) v.contentOrNull else null
    }

    private fun JsonObject.numero(chiave: String): Double? = (this[chiave] as? JsonPrimitive)?.doubleOrNull
}
