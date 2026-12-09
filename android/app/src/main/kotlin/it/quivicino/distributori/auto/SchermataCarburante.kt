package it.quivicino.distributori.auto

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.SectionedItemList
import androidx.car.app.model.Template
import it.quivicino.distributori.Preferenze
import it.quivicino.distributori.core.Carburante
import it.quivicino.distributori.core.Modo

/** Scelta di carburante, self/servito e raggio. Tornando alla mappa la ricerca si aggiorna. */
class SchermataCarburante(carContext: CarContext) : Screen(carContext) {

    override fun onGetTemplate(): Template = Diagnosi.sicuro(carContext) {
        val pref = Preferenze.leggi(carContext)
        return ListTemplate.Builder()
            .setTitle("Carburante")
            .setHeaderAction(Action.BACK)
            .addSectionedList(
                sezione("Carburante", Carburante.entries.map { it.nome }, Carburante.entries.indexOf(pref.carburante)) {
                    pref.copy(carburante = Carburante.entries[it])
                }
            )
            .addSectionedList(
                sezione("Rifornimento", Modo.entries.map { it.nome }, Modo.entries.indexOf(pref.modo)) {
                    pref.copy(modo = Modo.entries[it])
                }
            )
            .addSectionedList(
                sezione(
                    "Raggio di ricerca",
                    Preferenze.RAGGI.map { "Entro ${Aspetto.km(it)}" },
                    Preferenze.RAGGI.indexOf(pref.raggioMetri).coerceAtLeast(0)
                ) { pref.copy(raggioMetri = Preferenze.RAGGI[it]) }
            )
            .build()
    }

    private fun sezione(titolo: String, voci: List<String>, scelta: Int, cambia: (Int) -> Preferenze): SectionedItemList {
        // Android Auto accetta un solo elenco «a scelta» per schermata: qui ogni sezione è un elenco
        // normale e la voce scelta ha il segno ✓.
        val elenco = ItemList.Builder()
        voci.forEachIndexed { indice, voce ->
            elenco.addItem(
                Row.Builder()
                    .setTitle(if (indice == scelta) "✓  $voce" else voce)
                    .setOnClickListener {
                        Preferenze.salva(carContext, cambia(indice))
                        invalidate()
                    }
                    .build()
            )
        }
        return SectionedItemList.create(elenco.build(), titolo)
    }
}
