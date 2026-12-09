package it.quivicino.distributori

import android.content.Context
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
import java.io.File
import java.net.URLEncoder
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit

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

    /** Esegue i lavori in parallelo e restituisce i risultati nello stesso ordine (il primo errore viene rilanciato). */
    fun <T> insieme(lavori: List<() -> T>): List<T> {
        if (lavori.size <= 1) return lavori.map { it() }
        val futuri: List<Future<T>> = lavori.map { l -> paralleli.submit(Callable { l() }) }
        return futuri.map {
            try { it.get(30, TimeUnit.SECONDS) } catch (e: java.util.concurrent.ExecutionException) { throw e.cause ?: e }
        }
    }
    private val paralleli = Executors.newFixedThreadPool(8)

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

/**
 * Copia su disco (cache dell'app) degli indici e delle tessere già scaricati: riaprendo l'app in auto
 * non si riscarica tutto. Le tessere di una versione dei dati vecchia vengono buttate.
 */
class CopiaDisco(private val nome: String) {
    private val cartella: File? get() = cartellaBase?.let { File(it, nome).apply { mkdirs() } }

    fun leggi(file: String): String? = runCatching { File(cartella ?: return null, sicuro(file)).takeIf { it.isFile }?.readText() }.getOrNull()

    fun eta(file: String): Long = cartella?.let { File(it, sicuro(file)) }?.takeIf { it.isFile }
        ?.let { System.currentTimeMillis() - it.lastModified() } ?: Long.MAX_VALUE

    fun scrivi(file: String, testo: String) {
        val c = cartella ?: return
        runCatching {
            val tmp = File(c, sicuro(file) + ".tmp")
            tmp.writeText(testo)
            tmp.renameTo(File(c, sicuro(file)))
        }
    }

    /** Tiene solo l'indice e le tessere della versione indicata. */
    fun tieniVersione(versione: String) {
        val c = cartella ?: return
        val prefisso = sicuro(versione) + "_"
        c.listFiles()?.forEach { if (!it.name.startsWith("indice") && !it.name.startsWith(prefisso)) it.delete() }
    }

    fun tessera(versione: String, nome: String) = sicuro(versione) + "_" + nome

    private fun sicuro(s: String) = s.replace(Regex("[^A-Za-z0-9._-]"), "_")

    companion object {
        @Volatile var cartellaBase: File? = null
        fun inizializza(ctx: Context) { cartellaBase = File(ctx.applicationContext.cacheDir, "sezioni") }
    }
}

/** Colonnine pubblicate dalla web app Qui Colonnine, con la stessa strategia di ArchivioPrezzi. */
object ArchivioColonnine {
    private var indice: Indice? = null
    private var indiceLetto = 0L
    private val tessere = HashMap<String, List<Colonnina>>()

    fun colonnine(lat: Double, lon: Double, raggio: Double, risposta: (Result<List<Colonnina>>) -> Unit) =
        Rete.inSfondo({ carica(lat, lon, raggio) }, risposta)

    private val disco = CopiaDisco("colonnine")

    @Synchronized
    private fun carica(lat: Double, lon: Double, raggio: Double): List<Colonnina> {
        var ind = indice
        if (ind == null || System.currentTimeMillis() - indiceLetto > 15 * 60_000) {
            val nuovo = try {
                val testo = Rete.scarica(Colonnine.DATI + "indice.json", 10_000)
                disco.scrivi("indice.json", testo)
                LetturaDati.indice(testo)
            } catch (e: Exception) {
                // Senza rete: l'ultimo indice salvato sul disco (le colonnine cambiano poco)
                ind ?: disco.leggi("indice.json")?.let { LetturaDati.indice(it) } ?: throw e
            }
            if (ind == null || nuovo.aggiornato != ind.aggiornato) tessere.clear()
            ind = nuovo
            indice = nuovo
            indiceLetto = System.currentTimeMillis()
            disco.tieniVersione(nuovo.aggiornato ?: "")
        }
        val versione = ind.aggiornato ?: ""
        val esistenti = ind.tessere.toSet()
        val nomi = Logica.tessereNelRaggio(lat, lon, raggio, ind.passo ?: 0.25).filter { it in esistenti }
        val mancanti = nomi.filter { !tessere.containsKey(it) }
        // Dal disco se ci sono, altrimenti dal sito: tutte insieme, non una dopo l'altra
        Rete.insieme(mancanti.map { nome ->
            {
                val file = disco.tessera(versione, nome)
                val testo = disco.leggi(file) ?: Rete.scarica(Colonnine.DATI + nome, 15_000).also { disco.scrivi(file, it) }
                nome to Colonnine.tessera(testo)
            }
        }).forEach { (nome, lista) -> tessere[nome] = lista }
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
        // Le segnalazioni arrivano mentre si caricano i parcheggi, non prima
        val inArrivo = Rete.sfondo.submit(Callable { runCatching {
            Parcheggi.segnalazioni(
                Rete.scarica(
                    "${Parcheggi.SUPABASE_URL}/rest/v1/segnalazioni?" + Parcheggi.parametriSegnalazioni(lat, lon, raggio),
                    10_000, mapOf("apikey" to Parcheggi.SUPABASE_CHIAVE)
                ), lat, lon, raggio
            )
        }.getOrDefault(emptyList()) })
        // Prima i parcheggi salvati ogni settimana nel sito di Qui Parking (come la web app), poi Overpass
        val sito = runCatching { dalSito(lat, lon, raggio + 150) }
        val dati = sito.getOrNull() ?: try {
            overpass(lat, lon, raggio + 150)
        } catch (e: Exception) {
            // Per la diagnosi in auto: perché non è andato né il sito né OpenStreetMap
            val perche = sito.exceptionOrNull()?.let { "sito: ${it.javaClass.simpleName} ${it.message ?: ""}" } ?: "fuori zona"
            throw IOException("$perche; OSM: ${e.javaClass.simpleName} ${e.message ?: ""}".trim())
        }
        val parcheggi = Parcheggi.analizza(dati, lat, lon, raggio)
        val segnalazioni = runCatching { inArrivo.get(12, TimeUnit.SECONDS) }.getOrDefault(emptyList())
        return Risultato(parcheggi, segnalazioni)
    }

    private var indiceSito: Parcheggi.IndiceSito? = null
    private var indiceLetto = 0L
    private val tessereSito = HashMap<String, String>()
    private val disco = CopiaDisco("parcheggi")

    /**
     * L'indice di tutta Italia è grande (decine di migliaia di tessere): si legge una volta, si tiene
     * sul disco e si riscarica solo dopo 6 ore (i dati del sito cambiano una volta alla settimana).
     */
    private fun leggiIndiceSito(): Parcheggi.IndiceSito {
        indiceSito?.let { if (System.currentTimeMillis() - indiceLetto < 6 * 60 * 60_000) return it }
        val salvato = if (indiceSito == null && disco.eta("indice.json") < 6 * 60 * 60_000) disco.leggi("indice.json") else null
        val testo = salvato ?: try {
            Rete.scarica(Parcheggi.SITO_OSM + "indice.json", 20_000).also { disco.scrivi("indice.json", it) }
        } catch (e: Exception) {
            indiceSito?.let { indiceLetto = System.currentTimeMillis(); return it }
            disco.leggi("indice.json") ?: throw e
        }
        val nuovo = Parcheggi.leggiIndiceSito(testo)
        if (nuovo.versione != indiceSito?.versione) {
            tessereSito.clear()
            disco.tieniVersione(nuovo.versione)
        }
        indiceSito = nuovo
        indiceLetto = System.currentTimeMillis()
        return nuovo
    }

    /** Parcheggi dal sito di Qui Parking, o null se il punto è fuori dalle zone salvate. */
    private fun dalSito(lat: Double, lon: Double, raggio: Double): String? {
        val ind = leggiIndiceSito()
        val nomi = Parcheggi.tessereDalSito(ind, lat, lon, raggio) ?: return null
        val mancanti = nomi.filter { !tessereSito.containsKey(it) }
        // Dal disco se ci sono, altrimenti dal sito: tutte insieme (un raggio di 5 km sono decine di tessere)
        Rete.insieme(mancanti.map { nome ->
            {
                val file = disco.tessera(ind.versione, nome)
                nome to (disco.leggi(file) ?: Rete.scarica(Parcheggi.SITO_OSM + nome, 12_000).also { disco.scrivi(file, it) })
            }
        }).forEach { (nome, testo) -> tessereSito[nome] = testo }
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
