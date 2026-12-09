package it.quivicino.distributori.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import java.time.Instant
import java.util.Locale
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.roundToInt

// Sezione «Parcheggi»: parcheggi di OpenStreetMap (come la web app Qui Parking, core.js
// analizzaOverpass) e posti liberi segnalati dagli utenti (tabella "segnalazioni" di Supabase,
// la stessa della web app). Stessa logica di ios/…/Core/Parcheggi.swift.

enum class Tariffa(val nome: String) { GRATUITO("Gratuito"), PAGAMENTO("A pagamento"), SCONOSCIUTO("Tariffa non indicata") }

/** Filtro della sezione Parcheggi in auto. */
enum class FiltroParcheggi(val codice: String, val nome: String) {
    TUTTI("tutti", "Tutti"),
    GRATUITI("gratuiti", "Solo gratuiti"),
    COPERTI("coperti", "Solo coperti (multipiano, interrati)");

    companion object {
        fun daCodice(codice: String?): FiltroParcheggi? = entries.firstOrNull { it.codice == codice }
    }
}

data class Parcheggio(
    val id: String,
    val nome: String?,
    val tipo: String,
    val lat: Double,
    val lon: Double,
    val distanza: Double,
    val capienza: Int?,
    val capienzaStimata: Boolean,
    val tariffa: Tariffa,
    val coperto: Boolean,
    val disabili: Int,
    val orari: String?,
    val sostaMassima: String?
)

/** Un posto libero segnalato da chi usa Qui Parking. */
data class Segnalazione(val lat: Double, val lon: Double, val distanza: Double, val minutiFa: Int)

object Parcheggi {
    /**
     * Parcheggi di OpenStreetMap salvati ogni settimana nel sito di Qui Parking (aggiorna_parcheggi.py),
     * divisi per provincia (zone) e in tessere di [passo] gradi. Come caricaDalSito in app.js della web app:
     * si usano se il punto è dentro il riquadro di una zona, altrimenti si va sui server Overpass.
     */
    const val SITO_OSM = "https://quivicino.github.io/Parking/osm/"

    /** Una zona dell'indice del sito: riquadro [sud, ovest, nord, est], cartella e tessere presenti. */
    class ZonaSito(val cartella: String?, val bbox: List<Double>, val tessere: Set<String>)

    /** L'indice del sito letto una volta sola (per tutta Italia sono decine di migliaia di tessere). */
    class IndiceSito(val passo: Double, val versione: String, val zone: List<ZonaSito>)

    fun leggiIndiceSito(indice: String): IndiceSito {
        val ind = Json.parseToJsonElement(indice).jsonObject
        val zone = (ind["zone"] as? JsonObject)?.values?.mapNotNull { v ->
            val z = v as? JsonObject ?: return@mapNotNull null
            val b = (z["bbox"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.doubleOrNull }?.takeIf { it.size == 4 }
                ?: return@mapNotNull null
            val tessere = (z["tessere"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }?.toHashSet() ?: emptySet()
            ZonaSito((z["cartella"] as? JsonPrimitive)?.contentOrNull, b, tessere)
        }.orEmpty()
        val versione = (ind["dati_osm"] as? JsonPrimitive)?.contentOrNull ?: indice.hashCode().toString()
        return IndiceSito((ind["passo"] as? JsonPrimitive)?.doubleOrNull ?: 0.02, versione, zone)
    }

    /** Le tessere (percorsi dentro osm/) da scaricare per il cerchio, o null se la zona non è coperta. */
    fun tessereDalSito(indice: String, lat: Double, lon: Double, raggio: Double): List<String>? =
        tessereDalSito(leggiIndiceSito(indice), lat, lon, raggio)

    fun tessereDalSito(ind: IndiceSito, lat: Double, lon: Double, raggio: Double): List<String>? {
        val dLat = raggio / 111320
        val dLon = raggio / (111320 * cos(Math.toRadians(lat)))
        val s = lat - dLat; val n = lat + dLat; val w = lon - dLon; val e = lon + dLon
        val zona = ind.zone.firstOrNull { z ->
            val b = z.bbox
            if (z.cartella == null) {   // vecchio formato: la zona deve contenere tutto il cerchio
                s >= b[0] && n <= b[2] && w >= b[1] && e <= b[3]
            } else {
                lat >= b[0] && lat <= b[2] && lon >= b[1] && lon <= b[3]
            }
        } ?: return null
        val passo = ind.passo
        val cartella = zona.cartella?.let { "$it/" } ?: ""
        val nomi = mutableListOf<String>()
        for (i in cella(s, passo)..cella(n, passo)) {
            for (j in cella(w, passo)..cella(e, passo)) {
                val t = "t_${i}_${j}.json"
                if (t in zona.tessere) nomi.add(cartella + t)
            }
        }
        return nomi
    }

    private fun cella(x: Double, passo: Double): Int = kotlin.math.floor(x / passo).toInt()

    /** Unisce le tessere (ognuna {"elements": [...]}) in un'unica risposta come quella di Overpass. */
    fun unisciTessere(tessere: List<String>): String {
        val elementi = tessere.flatMap { (Json.parseToJsonElement(it).jsonObject["elements"] as? JsonArray).orEmpty() }
        return JsonObject(mapOf("elements" to JsonArray(elementi))).toString()
    }
    /** Server Overpass di config.js della web app: se il primo non risponde si prova il successivo. */
    val OVERPASS = listOf(
        "https://overpass.private.coffee/api/interpreter",
        "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
        "https://overpass-api.de/api/interpreter",
        "https://overpass.kumi.systems/api/interpreter"
    )
    const val SUPABASE_URL = "https://hjaqdjmoajeztqflyeus.supabase.co"
    const val SUPABASE_CHIAVE = "sb_publishable_AWGYr2EPmOG9W-qu9UwK0A_S0sAa0Aj"
    /** Dopo quanti minuti una segnalazione non viene più mostrata (durataSegnalazioneMinuti) */
    const val DURATA_SEGNALAZIONE_MIN = 120
    const val M2_PER_POSTO = 25.0

    private val TIPI = mapOf(
        "surface" to "Area di sosta",
        "multi-storey" to "Multipiano",
        "underground" to "Interrato",
        "rooftop" to "Sul tetto",
        "street_side" to "Bordo strada",
        "lane" to "Bordo strada",
        "carports" to "Posti coperti",
        "garage_boxes" to "Garage"
    )
    private val NON_ACCESSIBILI = setOf("private", "no", "customers", "permit", "delivery", "residents")

    /** Solo le aree di parcheggio (in auto non servono i singoli stalli né la sosta lungo le strade). */
    fun query(lat: Double, lon: Double, raggio: Double): String {
        val a = "(around:${raggio.roundToInt()},${"%.6f".format(Locale.US, lat)},${"%.6f".format(Locale.US, lon)})"
        return "[out:json][timeout:25];nwr[\"amenity\"=\"parking\"]$a;out tags bb;"
    }

    fun analizza(testo: String, lat: Double, lon: Double, raggio: Double): List<Parcheggio> {
        val elementi = Json.parseToJsonElement(testo).jsonObject["elements"] as? JsonArray ?: return emptyList()
        val visti = HashSet<String>()
        val out = mutableListOf<Parcheggio>()
        for (e in elementi) {
            val el = e as? JsonObject ?: continue
            val tags = (el["tags"] as? JsonObject)?.mapValues { (it.value as? JsonPrimitive)?.contentOrNull ?: "" } ?: emptyMap()
            if (tags["amenity"] != "parking") continue
            val id = "${el.testo("type")}/${el.testo("id")}"
            if (!visti.add(id)) continue
            val b = el["bounds"] as? JsonObject
            val pLat: Double
            val pLon: Double
            val nLat = el.numero("lat")
            val nLon = el.numero("lon")
            val centro = el["center"] as? JsonObject
            if (nLat != null && nLon != null) { pLat = nLat; pLon = nLon }
            else if (centro?.numero("lat") != null && centro.numero("lon") != null) { pLat = centro.numero("lat")!!; pLon = centro.numero("lon")!! }
            else if (b != null) {
                pLat = ((b.numero("minlat") ?: continue) + (b.numero("maxlat") ?: continue)) / 2
                pLon = ((b.numero("minlon") ?: continue) + (b.numero("maxlon") ?: continue)) / 2
            } else continue
            val d = Logica.distanza(lat, lon, pLat, pLon)
            if (d > raggio) continue
            if ((tags["access"] ?: "").lowercase() in NON_ACCESSIBILI) continue

            var capienza = intero(tags["capacity"])
            var stimata = false
            val parking = tags["parking"]
            if (capienza == null && (parking == null || parking == "surface") && b != null) {
                capienza = stimaPosti(b)
                stimata = capienza != null
            }
            out.add(
                Parcheggio(
                    id = id,
                    nome = tags["name"]?.takeIf { it.isNotBlank() } ?: tags["operator"]?.takeIf { it.isNotBlank() },
                    tipo = TIPI[parking] ?: "Parcheggio",
                    lat = pLat, lon = pLon, distanza = d,
                    capienza = capienza, capienzaStimata = stimata,
                    tariffa = tariffa(tags),
                    coperto = parking in setOf("multi-storey", "underground", "carports") || tags["covered"] == "yes",
                    disabili = intero(tags["capacity:disabled"]) ?: if (tags["capacity:disabled"] == "yes") 1 else 0,
                    orari = tags["opening_hours"],
                    sostaMassima = tags["maxstay"] ?: tags["parking:maxstay"]
                )
            )
        }
        return out.sortedBy { it.distanza }
    }

    fun filtra(lista: List<Parcheggio>, filtro: FiltroParcheggi): List<Parcheggio> = when (filtro) {
        FiltroParcheggi.TUTTI -> lista
        FiltroParcheggi.GRATUITI -> lista.filter { it.tariffa == Tariffa.GRATUITO }
        FiltroParcheggi.COPERTI -> lista.filter { it.coperto }
    }

    fun tariffa(tags: Map<String, String>): Tariffa {
        val fee = (tags["fee"] ?: "").lowercase()
        return when {
            fee == "no" -> Tariffa.GRATUITO
            fee == "yes" || tags["charge"] != null || tags["parking:fee"] == "yes" -> Tariffa.PAGAMENTO
            Regex("^(mo|tu|we|th|fr|sa|su|\\d)").containsMatchIn(fee) -> Tariffa.PAGAMENTO
            else -> Tariffa.SCONOSCIUTO
        }
    }

    private fun intero(v: String?): Int? = v?.filter { it.isDigit() }?.takeIf { it.isNotEmpty() }?.toIntOrNull()

    /** Circa 25 m² per auto sul rettangolo che contiene il parcheggio, ridotto del 30% (come la web app). */
    private fun stimaPosti(b: JsonObject): Int? {
        val minLat = b.numero("minlat") ?: return null
        val maxLat = b.numero("maxlat") ?: return null
        val minLon = b.numero("minlon") ?: return null
        val maxLon = b.numero("maxlon") ?: return null
        val alto = (maxLat - minLat) * 111_320
        val largo = (maxLon - minLon) * 111_320 * cos((minLat + maxLat) / 2 * Math.PI / 180)
        val area = alto * largo * 0.7
        if (area <= 0) return null
        return max(1, (area / M2_PER_POSTO).roundToInt())
    }

    // ---------- Segnalazioni ----------

    /** Parametri della richiesta a Supabase (come segnalazioni.js della web app). */
    fun parametriSegnalazioni(lat: Double, lon: Double, raggio: Double, adesso: Instant = Instant.now()): String {
        val dLat = raggio / 111_320
        val dLon = raggio / (111_320 * cos(lat * Math.PI / 180))
        val da = adesso.minusSeconds(DURATA_SEGNALAZIONE_MIN * 60L).toString()
        fun f(x: Double) = "%.6f".format(Locale.US, x)
        return "select=id,lat,lon,stato,created_at&created_at=gte.$da" +
            "&lat=gte.${f(lat - dLat)}&lat=lte.${f(lat + dLat)}&lon=gte.${f(lon - dLon)}&lon=lte.${f(lon + dLon)}" +
            "&order=created_at.desc&limit=300"
    }

    /**
     * Posti liberi segnalati di recente entro il raggio (filtraSegnalazioni di core.js): se nello stesso
     * punto (~15 m) c'è una segnalazione più recente, conta quella (anche se dice «occupato»).
     */
    fun segnalazioni(testo: String, lat: Double, lon: Double, raggio: Double, adesso: Instant = Instant.now()): List<Segnalazione> {
        val lista = Json.parseToJsonElement(testo) as? JsonArray ?: return emptyList()
        val limite = DURATA_SEGNALAZIONE_MIN * 60_000L
        data class Voce(val lat: Double, val lon: Double, val libero: Boolean, val ts: Long)
        val recenti = lista.mapNotNull { e ->
            val o = e as? JsonObject ?: return@mapNotNull null
            val sLat = o.numero("lat") ?: return@mapNotNull null
            val sLon = o.numero("lon") ?: return@mapNotNull null
            val ts = runCatching { Instant.parse(o.testo("created_at")!!.replace(Regex("\\+00:00$"), "Z")).toEpochMilli() }.getOrNull()
                ?: return@mapNotNull null
            val eta = adesso.toEpochMilli() - ts
            if (eta > limite || eta < -60_000) return@mapNotNull null
            if (Logica.distanza(lat, lon, sLat, sLon) > raggio) return@mapNotNull null
            Voce(sLat, sLon, o.testo("stato") == "libero", ts)
        }.sortedByDescending { it.ts }
        val tenute = mutableListOf<Voce>()
        for (s in recenti) {
            if (tenute.none { Logica.distanza(it.lat, it.lon, s.lat, s.lon) < 15 }) tenute.add(s)
        }
        return tenute.filter { it.libero }.map {
            Segnalazione(it.lat, it.lon, Logica.distanza(lat, lon, it.lat, it.lon), max(0, ((adesso.toEpochMilli() - it.ts) / 60_000).toInt()))
        }.sortedBy { it.distanza }
    }

    fun eta(minuti: Int): String = when {
        minuti < 1 -> "adesso"
        minuti == 1 -> "1 min fa"
        else -> "$minuti min fa"
    }

    /** Minuti a piedi (circa 4,8 km/h), come la web app. */
    fun minutiAPiedi(m: Double): Int = max(1, (m / 80).roundToInt())

    fun titolo(p: Parcheggio): String = p.nome ?: p.tipo

    /** «Gratuito · 120 posti · coperto» */
    fun riassunto(p: Parcheggio): String {
        val parti = mutableListOf(p.tariffa.nome)
        p.capienza?.let { parti.add((if (p.capienzaStimata) "circa " else "") + if (it == 1) "1 posto" else "$it posti") }
        if (p.nome != null && p.tipo != "Parcheggio") parti.add(p.tipo.lowercase())
        return parti.joinToString(" · ")
    }

    private fun JsonObject.testo(chiave: String): String? {
        val v = this[chiave]
        return if (v is JsonPrimitive && v !is JsonNull) v.contentOrNull else null
    }

    private fun JsonObject.numero(chiave: String): Double? = (this[chiave] as? JsonPrimitive)?.doubleOrNull
}
