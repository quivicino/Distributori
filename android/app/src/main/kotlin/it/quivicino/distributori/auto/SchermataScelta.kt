package it.quivicino.distributori.auto

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.CarIcon
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.core.graphics.drawable.IconCompat
import it.quivicino.distributori.R

/**
 * Prima schermata in auto: «Cosa cerchi?». Ogni voce apre la sua sezione; con Indietro si torna qui.
 * La scelta non viene ricordata: Qui Car riparte sempre da questa schermata.
 */
class SchermataScelta(carContext: CarContext) : Screen(carContext) {

    override fun onGetTemplate(): Template = Diagnosi.sicuro(carContext) {
        val elenco = ItemList.Builder()
            .addItem(voce("Distributori di benzina", "Prezzi di benzina, gasolio, GPL e metano", R.drawable.sezione_distributori) {
                SchermataMappa(carContext)
            })
            .addItem(voce("Parcheggi", "Parcheggi vicini e posti liberi segnalati", R.drawable.sezione_parcheggi) {
                SchermataParcheggi(carContext)
            })
            .addItem(voce("Colonnine di ricarica", "Colonnine per auto elettriche e prezzi", R.drawable.sezione_colonnine) {
                SchermataColonnine(carContext)
            })
        Diagnosi.ultimo(carContext)?.let { errore ->
            // Diagnosi: l'ultimo errore di una schermata, finché non lo si tocca per cancellarlo
            elenco.addItem(
                Row.Builder()
                    .setTitle("Ultimo errore (tocca per cancellare)")
                    .addText(errore.replace("\n", " · "))
                    .setOnClickListener {
                        Diagnosi.cancella(carContext)
                        invalidate()
                    }
                    .build()
            )
        }
        return ListTemplate.Builder()
            .setTitle("Cosa cerchi?")
            .setHeaderAction(Action.APP_ICON)
            .setSingleList(elenco.build())
            .build()
    }

    private fun voce(titolo: String, testo: String, icona: Int, sezione: () -> Screen): Row =
        Row.Builder()
            .setTitle(titolo)
            .addText(testo)
            .setImage(CarIcon.Builder(IconCompat.createWithResource(carContext, icona)).build(), Row.IMAGE_TYPE_LARGE)
            .setBrowsable(true)
            .setOnClickListener {
                try {
                    screenManager.push(sezione())
                } catch (e: Throwable) {
                    screenManager.push(SchermataErrore(carContext, e))
                }
            }
            .build()
}

/** Mostra l'errore di una sezione che non si è potuta aprire (vedi [Diagnosi]). */
class SchermataErrore(carContext: CarContext, private val errore: Throwable) : Screen(carContext) {
    override fun onGetTemplate(): Template = Diagnosi.schermataErrore(carContext, errore)
}
