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
import it.quivicino.distributori.ArchivioParcheggi
import it.quivicino.distributori.PreferenzeParcheggi
import it.quivicino.distributori.R
import it.quivicino.distributori.core.FiltroParcheggi
import it.quivicino.distributori.core.Logica
import it.quivicino.distributori.core.Parcheggi
import it.quivicino.distributori.core.Parcheggio
import it.quivicino.distributori.core.Segnalazione
import it.quivicino.distributori.core.Tariffa

/**
 * Sezione Parcheggi: prima i posti liberi segnalati di recente con Qui Parking (verdi), poi i parcheggi
 * di OpenStreetMap dal più vicino (blu i gratuiti, gialli quelli a pagamento).
 */
class SchermataParcheggi(carContext: CarContext) : SchermataVicini(carContext) {
    private var pref = PreferenzeParcheggi.leggi(carContext)
    private var parcheggi: List<Parcheggio> = emptyList()
    private var segnalazioni: List<Segnalazione> = emptyList()

    override val ricaricaDopoMetri = 200f
    override val testoSenzaPosizione = "Consenti la posizione sul telefono per vedere i parcheggi vicini"
    override fun scelte(): Any = PreferenzeParcheggi.leggi(carContext)

    override fun scarica(qui: Location, fatto: (String?) -> Unit) {
        val p = PreferenzeParcheggi.leggi(carContext)
        pref = p
        ArchivioParcheggi.cerca(qui.latitude, qui.longitude, p.raggioMetri) { risultato ->
            risultato.onSuccess { r ->
                parcheggi = Parcheggi.filtra(r.parcheggi, p.filtro)
                segnalazioni = if (p.filtro == FiltroParcheggi.COPERTI) emptyList() else r.segnalazioni
                fatto(if (parcheggi.isEmpty() && segnalazioni.isEmpty()) "Nessun parcheggio entro ${Aspetto.km(p.raggioMetri)}" else null)
            }.onFailure {
                fatto("!Parcheggi non raggiungibili: riprova tra poco (${it.message?.take(120) ?: it.javaClass.simpleName})")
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
                        screenManager.push(SchermataScelteParcheggi(carContext))
                    }.build())
                    .build()
            )
        // Niente cerchio di caricamento: la mappa (con il pulsante delle scelte) si vede subito,
        // con «Cerco…» al posto dell'elenco finché arrivano i dati.
        if (posizione.autorizzata()) modello.setCurrentLocationEnabled(true)
        val massimo = Aspetto.limite(carContext, ConstraintManager.CONTENT_LIMIT_TYPE_PLACE_LIST)
        val elenco = ItemList.Builder()
        val righe = segnalazioni.take(3).map { s -> { n: Int -> rigaSegnalazione(n, s) } } +
            parcheggi.map { p -> { n: Int -> rigaParcheggio(n, p) } }
        if (righe.isEmpty()) elenco.setNoItemsMessage(messaggio ?: "Cerco i parcheggi…")
        righe.take(massimo).forEachIndexed { i, crea -> elenco.addItem(crea(i + 1)) }
        return modello.setItemList(elenco.build()).build()
    }

    private fun luogo(lat: Double, lon: Double, numero: Int, colore: CarColor): Metadata =
        Metadata.Builder().setPlace(
            Place.Builder(CarLocation.create(lat, lon))
                .setMarker(PlaceMarker.Builder().setColor(colore).setLabel(numero.toString()).build())
                .build()
        ).build()

    private fun rigaSegnalazione(numero: Int, s: Segnalazione): Row =
        Row.Builder()
            .setTitle("Posto libero segnalato · ${Parcheggi.eta(s.minutiFa)}")
            .addText(Aspetto.conDistanza(s.distanza, "segnalato da chi usa Qui Parking"))
            .setMetadata(luogo(s.lat, s.lon, numero, CarColor.GREEN))
            .setOnClickListener { Aspetto.naviga(carContext, s.lat, s.lon) }
            .build()

    private fun rigaParcheggio(numero: Int, p: Parcheggio): Row =
        Row.Builder()
            .setTitle(Parcheggi.titolo(p))
            .addText(Aspetto.conDistanza(p.distanza, Parcheggi.riassunto(p)))
            .setMetadata(luogo(p.lat, p.lon, numero, colore(p.tariffa)))
            .setOnClickListener { screenManager.push(SchermataDettagliParcheggio(carContext, p)) }
            .build()

    companion object {
        fun colore(t: Tariffa): CarColor = when (t) {
            Tariffa.GRATUITO -> CarColor.BLUE
            Tariffa.PAGAMENTO -> CarColor.YELLOW
            Tariffa.SCONOSCIUTO -> CarColor.DEFAULT
        }
    }
}

/** Tariffa, posti, orari di un parcheggio, con il pulsante Naviga. */
class SchermataDettagliParcheggio(carContext: CarContext, private val p: Parcheggio) : Screen(carContext) {
    override fun onGetTemplate(): Template = Diagnosi.sicuro(carContext) {
        val icona = CarIcon.Builder(IconCompat.createWithResource(carContext, R.drawable.ic_parcheggio))
            .setTint(SchermataParcheggi.colore(p.tariffa)).build()
        val posti = p.capienza?.let { (if (p.capienzaStimata) "circa " else "") + if (it == 1) "1 posto" else "$it posti" }
        val pannello = Pane.Builder()
            .addRow(
                Row.Builder()
                    .setTitle(listOfNotNull(p.tariffa.nome, posti).joinToString(" · "))
                    .addText(listOfNotNull(p.tipo, if (p.coperto) "coperto" else null, if (p.disabili > 0) "posti disabili" else null).joinToString(" · "))
                    .setImage(icona)
                    .build()
            )
            .addRow(
                Row.Builder()
                    .setTitle("${Logica.formattaDistanza(p.distanza)} · circa ${Logica.minutiInAuto(p.distanza)} min in auto")
                    .addText("${Parcheggi.minutiAPiedi(p.distanza)} min a piedi da qui")
                    .build()
            )
        p.orari?.let { pannello.addRow(Row.Builder().setTitle("Orari").addText(it).build()) }
        p.sostaMassima?.let { pannello.addRow(Row.Builder().setTitle("Sosta massima").addText(it).build()) }
        pannello.addAction(
            Action.Builder().setTitle("Naviga").setBackgroundColor(CarColor.BLUE).setOnClickListener {
                Aspetto.naviga(carContext, p.lat, p.lon)
            }.build()
        )
        return PaneTemplate.Builder(pannello.build()).setTitle(Parcheggi.titolo(p)).setHeaderAction(Action.BACK).build()
    }
}

/** Filtro e raggio della sezione Parcheggi. Tornando alla mappa la ricerca si aggiorna. */
class SchermataScelteParcheggi(carContext: CarContext) : Screen(carContext) {
    override fun onGetTemplate(): Template = Diagnosi.sicuro(carContext) {
        val pref = PreferenzeParcheggi.leggi(carContext)
        return ListTemplate.Builder()
            .setTitle("Scelte · Parcheggi")
            .setHeaderAction(Action.BACK)
            .addSectionedList(sezione("Mostra", FiltroParcheggi.entries.map { it.nome }, FiltroParcheggi.entries.indexOf(pref.filtro)) {
                pref.copy(filtro = FiltroParcheggi.entries[it])
            })
            .addSectionedList(sezione(
                "Raggio di ricerca", PreferenzeParcheggi.RAGGI.map { "Entro ${Aspetto.km(it)}" },
                PreferenzeParcheggi.RAGGI.indexOf(pref.raggioMetri).coerceAtLeast(0)
            ) { pref.copy(raggioMetri = PreferenzeParcheggi.RAGGI[it]) })
            .build()
    }

    private fun sezione(titolo: String, voci: List<String>, scelta: Int, cambia: (Int) -> PreferenzeParcheggi): SectionedItemList {
        // Android Auto accetta un solo elenco «a scelta» per schermata: qui ogni sezione è un elenco
        // normale e la voce scelta ha il segno ✓.
        val elenco = ItemList.Builder()
        voci.forEachIndexed { indice, voce ->
            elenco.addItem(
                Row.Builder()
                    .setTitle(if (indice == scelta) "✓  $voce" else voce)
                    .setOnClickListener {
                        PreferenzeParcheggi.salva(carContext, cambia(indice))
                        invalidate()
                    }
                    .build()
            )
        }
        return SectionedItemList.create(elenco.build(), titolo)
    }
}
