package it.quivicino.distributori.auto

import android.text.SpannableString
import android.text.Spanned
import androidx.car.app.model.Distance
import androidx.car.app.model.DistanceSpan
import kotlin.math.roundToLong

import android.content.Intent
import android.net.Uri
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.CarColor
import androidx.car.app.model.CarIcon
import androidx.car.app.versioning.CarAppApiLevels
import androidx.core.graphics.drawable.IconCompat
import it.quivicino.distributori.R
import it.quivicino.distributori.core.Fascia

/** Colori e icone comuni alle schermate per l'auto, con le fasce di prezzo della web app. */
object Aspetto {
    /**
     * Testo di una riga sulla mappa (PlaceListMapTemplate): Android Auto vuole la distanza come
     * DistanceSpan, che l'auto scrive nelle sue unità. Esempio: «1,2 km · Via Roma 1».
     */
    fun conDistanza(metri: Double, resto: String): CharSequence {
        val distanza = if (metri < 1000) {
            Distance.create(((metri / 10).roundToLong() * 10).toDouble(), Distance.UNIT_METERS)
        } else {
            Distance.create(metri / 1000, Distance.UNIT_KILOMETERS_P1)
        }
        val testo = SpannableString("\u00A0 · $resto")
        testo.setSpan(DistanceSpan.create(distanza), 0, 1, Spanned.SPAN_INCLUSIVE_INCLUSIVE)
        return testo
    }

    fun colore(fascia: Fascia): CarColor = when (fascia) {
        Fascia.ECONOMICO -> CarColor.GREEN
        Fascia.MEDIO -> CarColor.YELLOW
        Fascia.CARO -> CarColor.RED
        Fascia.ND -> CarColor.DEFAULT
    }

    fun pompa(ctx: CarContext, fascia: Fascia): CarIcon =
        CarIcon.Builder(IconCompat.createWithResource(ctx, R.drawable.ic_pompa))
            .setTint(colore(fascia))
            .build()

    /** Quante righe l'auto accetta in un elenco (dipende dall'auto; 6 se non lo dice). */
    fun limite(ctx: CarContext, tipo: Int): Int =
        if (ctx.carAppApiLevel >= CarAppApiLevels.LEVEL_2) {
            runCatching { ctx.getCarService(ConstraintManager::class.java).getContentLimit(tipo) }.getOrDefault(6)
        } else {
            6
        }

    fun km(metri: Double): String = if (metri < 1000) "${metri.toInt()} m" else "${(metri / 1000).toInt()} km"

    /** Apre il navigatore dell'auto (Google Maps, Waze…) con il percorso verso il punto. */
    fun naviga(ctx: CarContext, lat: Double, lon: Double) {
        try {
            ctx.startCarApp(Intent(CarContext.ACTION_NAVIGATE, Uri.parse("geo:$lat,$lon")))
        } catch (e: Exception) {
            CarToast.makeText(ctx, "Nessun navigatore disponibile", CarToast.LENGTH_LONG).show()
        }
    }
}
