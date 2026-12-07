package it.quivicino.distributori

import android.net.Uri

/**
 * Le tre sezioni di Qui Car. Sul telefono ognuna apre la sua web app pubblicata (progetti separati,
 * da tenere allineati); in auto ognuna ha le sue schermate (cartella auto/).
 */
enum class Sezione(val titolo: String, val sottotitolo: String, val nomeApp: String, val indirizzo: Uri, val icona: Int) {
    DISTRIBUTORI(
        "Distributori di benzina", "Prezzi di benzina, gasolio, GPL e metano", "Qui Distributori",
        Uri.parse("https://quivicino.github.io/Distributori/"), R.drawable.sezione_distributori
    ),
    PARCHEGGI(
        "Parcheggi", "Parcheggi vicini e posti liberi segnalati", "Qui Parking",
        Uri.parse("https://quivicino.github.io/Parking/"), R.drawable.sezione_parcheggi
    ),
    COLONNINE(
        "Colonnine di ricarica", "Colonnine per auto elettriche e prezzi", "Qui Colonnine",
        Uri.parse("https://quivicino.github.io/Colonnine/"), R.drawable.sezione_colonnine
    );

    /** true se il link appartiene alla web app della sezione (gli altri si aprono fuori dall'app). */
    fun interno(url: Uri): Boolean = url.host == indirizzo.host && (url.path ?: "").startsWith(indirizzo.path ?: "/")
}
