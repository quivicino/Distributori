package it.quivicino.distributori.auto

import android.Manifest
import android.location.Location
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import it.quivicino.distributori.Posizione

/**
 * Base delle schermate con la mappa delle sezioni Parcheggi e Colonnine: segue la posizione,
 * ricarica quando ti sposti di più di [ricaricaDopoMetri] e quando cambiano le scelte della sezione.
 */
abstract class SchermataVicini(carContext: CarContext) : Screen(carContext), DefaultLifecycleObserver {
    protected val posizione = Posizione(carContext)
    protected var caricamento = true
    protected var messaggio: String? = null
    private var centro: Location? = null
    private var richiesta = 0
    private var permessoChiesto = false
    private var scelteUsate: Any? = null

    protected abstract val ricaricaDopoMetri: Float
    /** Testo da mostrare se la posizione non è consentita. */
    protected abstract val testoSenzaPosizione: String
    /** Le scelte attuali della sezione (se cambiano si ricarica). */
    protected abstract fun scelte(): Any
    /** Scarica i dati attorno a [qui] e chiama [fatto] (sul thread principale) con l'eventuale messaggio. */
    protected abstract fun scarica(qui: Location, fatto: (String?) -> Unit)

    init {
        lifecycle.addObserver(this)
    }

    override fun onStart(owner: LifecycleOwner) {
        try {
            if (posizione.autorizzata()) avvia() else chiediPermesso()
        } catch (e: Throwable) {
            caricamento = false
            messaggio = "Errore: " + Diagnosi.salva(carContext, e).replace("\n", " · ")
            invalidate()
        }
    }

    override fun onResume(owner: LifecycleOwner) {
        val nuove = scelte()
        if (scelteUsate != null && nuove != scelteUsate) (posizione.ultima ?: centro)?.let { carica(it) }
    }

    override fun onStop(owner: LifecycleOwner) {
        posizione.ferma()
    }

    private fun chiediPermesso() {
        if (permessoChiesto) return
        permessoChiesto = true
        carContext.requestPermissions(
            listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        ) { concessi, _ ->
            if (concessi.isNotEmpty()) {
                avvia()
            } else {
                caricamento = false
                messaggio = testoSenzaPosizione
                invalidate()
            }
        }
    }

    private fun avvia() {
        posizione.avvia { qui ->
            val c = centro
            if (c == null || c.distanceTo(qui) > ricaricaDopoMetri) carica(qui)
        }
        val qui = posizione.ultima
        if (qui != null) {
            carica(qui)
        } else if (caricamento) {
            messaggio = "Cerco la posizione…"
            invalidate()
        }
    }

    private fun carica(qui: Location) {
        centro = qui
        scelteUsate = scelte()
        val numero = ++richiesta
        scarica(qui) { esito ->
            if (numero != richiesta) return@scarica   // nel frattempo è partita una ricerca più recente
            if (esito != null && esito.startsWith("!")) centro = null   // errore: al prossimo spostamento si riprova
            messaggio = esito?.removePrefix("!")
            caricamento = false
            invalidate()
        }
    }
}
