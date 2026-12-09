package it.quivicino.distributori.auto

import android.location.Location
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.CarColor
import androidx.car.app.model.CarIcon
import androidx.car.app.model.CarLocation
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Metadata
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.Place
import androidx.car.app.model.PlaceListMapTemplate
import androidx.car.app.model.PlaceMarker
import androidx.car.app.model.Row
import androidx.car.app.model.SectionedItemList
import androidx.car.app.model.Template
import androidx.core.graphics.drawable.IconCompat
import it.quivicino.distributori.ArchivioColonnine
import it.quivicino.distributori.PreferenzeColonnine
import it.quivicino.distributori.R
import it.quivicino.distributori.core.ColonninaVicina
import it.quivicino.distributori.core.Colonnine
import it.quivicino.distributori.core.Logica
import it.quivicino.distributori.core.Potenza

/** Sezione Colonnine di ricarica: mappa con le colonnine vicine, numerate e colorate per fascia di prezzo. */
class SchermataColonnine(carContext: CarContext) : SchermataVicini(carContext) {
    private var pref = PreferenzeColonnine.leggi(carContext)
    private var colonnine: List<ColonninaVicina> = emptyList()

    override val ricaricaDopoMetri = 300f
    override val testoSenzaPosizione = "Consenti la posizione sul telefono per vedere le colonnine vicine"
    override fun scelte(): Any = PreferenzeColonnine.leggi(carContext)

    override fun scarica(qui: Location, fatto: (String?) -> Unit) {
        val p = PreferenzeColonnine.leggi(carContext)
        pref = p
        ArchivioColonnine.colonnine(qui.latitude, qui.longitude, p.raggioMetri) { risultato ->
            risultato.onSuccess { lista ->
                colonnine = Colonnine.ordina(Colonnine.prepara(lista, qui.latitude, qui.longitude, p.raggioMetri, p.potenza), p.perPrezzo)
                fatto(if (colonnine.isEmpty()) "Nessuna colonnina (${p.potenza.breve}) entro ${Aspetto.km(p.raggioMetri)}" else null)
            }.onFailure {
                fatto("!Colonnine non raggiungibili: controlla la connessione del telefono")
            }
        }
    }

    override fun onGetTemplate(): Template = Diagnosi.sicuro(carContext) {
        val modello = PlaceListMapTemplate.Builder()
            .setTitle(pref.descrizione)
            .setHeaderAction(Action.BACK)
            .setActionStrip(
                ActionStrip.Builder()
                    .addAction(Action.Builder().setTitle("Scelte").setOnClickListener {
                        screenManager.push(SchermataScelteColonnine(carContext))
                    }.build())
                    .build()
            )
        // Niente cerchio di caricamento: la mappa (con il pulsante delle scelte) si vede subito,
        // con «Cerco…» al posto dell'elenco finché arrivano i dati.
        if (posizione.autorizzata()) modello.setCurrentLocationEnabled(true)
        val massimo = Aspetto.limite(carContext, ConstraintManager.CONTENT_LIMIT_TYPE_PLACE_LIST)
        val elenco = ItemList.Builder()
        val mostrate = colonnine.take(massimo)
        if (mostrate.isEmpty()) elenco.setNoItemsMessage(messaggio ?: "Cerco le colonnine…")
        mostrate.forEachIndexed { i, c -> elenco.addItem(riga(i + 1, c)) }
        return modello.setItemList(elenco.build()).build()
    }

    private fun riga(numero: Int, c: ColonninaVicina): Row {
        val col = c.colonnina
        val segnaposto = PlaceMarker.Builder().setColor(Aspetto.colore(c.fascia)).setLabel(numero.toString()).build()
        val luogo = Place.Builder(CarLocation.create(col.lat, col.lon)).setMarker(segnaposto).build()
        return Row.Builder()
            .setTitle("${Colonnine.testoPrezzo(c.prezzo)} · ${Colonnine.titolo(col)}")
            .addText(Aspetto.conDistanza(c.distanza, "${Colonnine.kw(c.kw)} · ${Colonnine.testoPosti(c.posti)} · ${Colonnine.indirizzo(col)}"))
            .setMetadata(Metadata.Builder().setPlace(luogo).build())
            .setOnClickListener { screenManager.push(SchermataDettagliColonnina(carContext, c)) }
            .build()
    }
}

/** Posti, potenze e prezzi di una colonnina, con il pulsante Naviga. */
class SchermataDettagliColonnina(carContext: CarContext, private val c: ColonninaVicina) : Screen(carContext) {
    override fun onGetTemplate(): Template = Diagnosi.sicuro(carContext) {
        val col = c.colonnina
        val icona = CarIcon.Builder(IconCompat.createWithResource(carContext, R.drawable.ic_spina)).setTint(Aspetto.colore(c.fascia)).build()
        val pannello = Pane.Builder()
            .addRow(
                Row.Builder()
                    .setTitle("${Colonnine.testoPrezzo(c.prezzo)} · fino a ${Colonnine.kw(c.kw)}")
                    .addText(Colonnine.testoPosti(c.posti) + (if (c.guasti > 0) " · ${c.guasti} guasti" else "") + if (col.h24) " · aperta 24 ore" else "")
                    .setImage(icona)
                    .build()
            )
            .addRow(
                Row.Builder()
                    .setTitle("${Logica.formattaDistanza(c.distanza)} · circa ${Logica.minutiInAuto(c.distanza)} min in auto")
                    .addText(Colonnine.indirizzo(col).ifEmpty { "Indirizzo non indicato" })
                    .build()
            )
        Colonnine.righeGruppi(c).take(2).forEach { pannello.addRow(Row.Builder().setTitle(it).build()) }
        pannello.addAction(
            Action.Builder().setTitle("Naviga").setBackgroundColor(CarColor.BLUE).setOnClickListener {
                Aspetto.naviga(carContext, col.lat, col.lon)
            }.build()
        )
        return PaneTemplate.Builder(pannello.build()).setTitle(Colonnine.titolo(col)).setHeaderAction(Action.BACK).build()
    }
}

/** Potenza, ordine e raggio della sezione Colonnine. Tornando alla mappa la ricerca si aggiorna. */
class SchermataScelteColonnine(carContext: CarContext) : Screen(carContext) {
    override fun onGetTemplate(): Template = Diagnosi.sicuro(carContext) {
        val pref = PreferenzeColonnine.leggi(carContext)
        return ListTemplate.Builder()
            .setTitle("Scelte · Colonnine")
            .setHeaderAction(Action.BACK)
            .addSectionedList(sezione("Potenza", Potenza.entries.map { it.nome }, Potenza.entries.indexOf(pref.potenza)) {
                pref.copy(potenza = Potenza.entries[it])
            })
            .addSectionedList(sezione("Ordine", listOf("Prima le più economiche", "Prima le più vicine"), if (pref.perPrezzo) 0 else 1) {
                pref.copy(perPrezzo = it == 0)
            })
            .addSectionedList(sezione(
                "Raggio di ricerca", PreferenzeColonnine.RAGGI.map { "Entro ${Aspetto.km(it)}" },
                PreferenzeColonnine.RAGGI.indexOf(pref.raggioMetri).coerceAtLeast(0)
            ) { pref.copy(raggioMetri = PreferenzeColonnine.RAGGI[it]) })
            .build()
    }

    private fun sezione(titolo: String, voci: List<String>, scelta: Int, cambia: (Int) -> PreferenzeColonnine): SectionedItemList {
        // Android Auto accetta un solo elenco «a scelta» per schermata: qui ogni sezione è un elenco
        // normale e la voce scelta ha il segno ✓.
        val elenco = ItemList.Builder()
        voci.forEachIndexed { indice, voce ->
            elenco.addItem(
                Row.Builder()
                    .setTitle(if (indice == scelta) "✓  $voce" else voce)
                    .setOnClickListener {
                        PreferenzeColonnine.salva(carContext, cambia(indice))
                        invalidate()
                    }
                    .build()
            )
        }
        return SectionedItemList.create(elenco.build(), titolo)
    }
}
