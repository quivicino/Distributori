package it.quivicino.distributori

import android.os.Handler
import android.os.Looper
import it.quivicino.distributori.core.Colonnina
import it.quivicino.distributori.core.Colonnine
import it.quivicino.distributori.core.Indice
import it.quivicino.distributori.core.LetturaDati
import it.quivicino.distributori.core.Logica
import it.quivicino.distributori.core.Parcheggi
import it.quivicino.distributori.core.Parcheggio
import it.quivicino.distributori.core.Segnalazione
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Executors

/** Scaricamenti delle sezioni Colonnine e Parcheggi: lavoro su un thread di sfondo, risposta sul principale. */
private object Rete {
    // Più thread: se una richiesta lenta (per esempio un server Overpass che non risponde) è in corso,
    // le altre sezioni non restano in coda ad aspettarla.
    val sfondo = Executors.newCachedThreadPool()
    val principale = Handler(Looper.getMainLooper())

    fun <T> inSfondo(lavoro: () -> T, risposta: (Result<T>) -> Unit) {
        sfondo.execute {
            val r = runCatching(lavoro)
            principale.post { risposta(r) }
        }
    }

    fun scarica(indirizzo: String, attesaMs: Int, intestazioni: Map<String, String> = emptyMap(), corpo: String? = null): String {
        val c = URL(indirizzo).openConnection() as HttpURLConnection
        c.connectTimeout = attesaMs
        c.readTimeout = attesaMs
        c.setRequestProperty("User-Agent", "QuiCar/1.0 (Android)")
        intestazioni.forEach { (k, v) -> c.setRequestProperty(k, v) }
        try {
            if (corpo != null) {
                c.requestMethod = "POST"
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                c.outputStream.use { it.write(corpo.toByteArray()) }
            }
            if (c.responseCode !in 200..299) throw IOException("Il server ha risposto con l'errore ${c.responseCode}")
            return c.inputStream.bufferedReader().use { it.readText() }
        } finally {
            c.disconnect()
        }
    }
}

/** Colonnine pubblicate dalla web app Qui Colonnine, con la stessa strategia di ArchivioPrezzi. */
object ArchivioColonnine {
    private var indice: Indice? = null
    private var indiceLetto = 0L
    private val tessere = HashMap<String, List<Colonnina>>()

    fun colonnine(lat: Double, lon: Double, raggio: Double, risposta: (Result<List<Colonnina>>) -> Unit) =
        Rete.inSfondo({ carica(lat, lon, raggio) }, risposta)

    @Synchronized
    private fun carica(lat: Double, lon: Double, raggio: Double): List<Colonnina> {
        var ind = indice
        if (ind == null || System.currentTimeMillis() - indiceLetto > 15 * 60_000) {
            val nuovo = LetturaDati.indice(Rete.scarica(Colonnine.DATI + "indice.json", 10_000))
            if (ind == null || nuovo.aggiornato != ind.aggiornato) tessere.clear()
            ind = nuovo
            indice = nuovo
            indiceLetto = System.currentTimeMillis()
        }
        val esistenti = ind.tessere.toSet()
        val nomi = Logica.tessereNelRaggio(lat, lon, raggio, ind.passo ?: 0.25).filter { it in esistenti }
        for (nome in nomi) {
            if (!tessere.containsKey(nome)) tessere[nome] = Colonnine.tessera(Rete.scarica(Colonnine.DATI + nome, 15_000))
        }
        return nomi.flatMap { tessere[it].orEmpty() }
    }
}

/** Parcheggi di OpenStreetMap (server Overpass) e posti liberi segnalati con Qui Parking. */
object ArchivioParcheggi {
    class Risultato(val parcheggi: List<Parcheggio>, val segnalazioni: List<Segnalazione>)

    private var serverBuono = 0
    private var ultimo: Triple<String, Long, String>? = null   // chiave, quando, risposta di Overpass

    fun cerca(lat: Double, lon: Double, raggio: Double, risposta: (Result<Risultato>) -> Unit) =
        Rete.inSfondo({ carica(lat, lon, raggio) }, risposta)

    @Synchronized
    private fun carica(lat: Double, lon: Double, raggio: Double): Risultato {
        val segnalazioni = runCatching {
            Parcheggi.segnalazioni(
                Rete.scarica(
                    "${Parcheggi.SUPABASE_URL}/rest/v1/segnalazioni?" + Parcheggi.parametriSegnalazioni(lat, lon, raggio),
                    10_000, mapOf("apikey" to Parcheggi.SUPABASE_CHIAVE)
                ), lat, lon, raggio
            )
        }.getOrDefault(emptyList())
        // Prima i parcheggi salvati ogni settimana nel sito di Qui Parking (come la web app), poi Overpass
        val sito = runCatching { dalSito(lat, lon, raggio + 150) }
        val dati = sito.getOrNull() ?: try {
            overpass(lat, lon, raggio + 150)
        } catch (e: Exception) {
            // Per la diagnosi in auto: perché non è andato né il sito né OpenStreetMap
            val perche = sito.exceptionOrNull()?.let { "sito: ${it.javaClass.simpleName} ${it.message ?: ""}" } ?: "fuori zona"
            throw IOException("$perche; OSM: ${e.javaClass.simpleName} ${e.message ?: ""}".trim())
        }
        return Risultato(Parcheggi.analizza(dati, lat, lon, raggio), segnalazioni)
    }

    private var indiceSito: String? = null
    private var indiceLetto = 0L
    private val tessereSito = HashMap<String, String>()

    /** Parcheggi dal sito di Qui Parking, o null se il punto è fuori dalle zone salvate. */
    private fun dalSito(lat: Double, lon: Double, raggio: Double): String? {
        var ind = indiceSito
        if (ind == null || System.currentTimeMillis() - indiceLetto > 60 * 60_000) {
            val nuovo = Rete.scarica(Parcheggi.SITO_OSM + "indice.json", 20_000)   // indice di tutta Italia: grande
            if (nuovo != ind) tessereSito.clear()
            ind = nuovo
            indiceSito = nuovo
            indiceLetto = System.currentTimeMillis()
        }
        val nomi = Parcheggi.tessereDalSito(ind, lat, lon, raggio) ?: return null
        for (nome in nomi) {
            if (!tessereSito.containsKey(nome)) tessereSito[nome] = Rete.scarica(Parcheggi.SITO_OSM + nome, 12_000)
        }
        return Parcheggi.unisciTessere(nomi.mapNotNull { tessereSito[it] })
    }

    /** Prova i server uno dopo l'altro, partendo da quello che ha risposto l'ultima volta. */
    private fun overpass(lat: Double, lon: Double, raggio: Double): String {
        val chiave = "%.3f,%.3f,%.0f".format(java.util.Locale.US, lat, lon, raggio)
        ultimo?.let { (k, t, testo) -> if (k == chiave && System.currentTimeMillis() - t < 10 * 60_000) return testo }
        val corpo = "data=" + URLEncoder.encode(Parcheggi.query(lat, lon, raggio), "UTF-8")
        var errore: Exception? = null
        val n = Parcheggi.OVERPASS.size
        for (k in 0 until n) {
            val i = (serverBuono + k) % n
            try {
                val testo = Rete.scarica(Parcheggi.OVERPASS[i], 12_000, corpo = corpo)
                if (!testo.trimStart().startsWith("{") || !testo.contains("\"elements\"")) throw IOException("Risposta non valida")
                serverBuono = i
                ultimo = Triple(chiave, System.currentTimeMillis(), testo)
                return testo
            } catch (e: Exception) {
                errore = e
            }
        }
        throw errore ?: IOException("OpenStreetMap non raggiungibile")
    }
}
