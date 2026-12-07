package it.quivicino.distributori

import android.content.Context
import it.quivicino.distributori.core.FiltroParcheggi
import it.quivicino.distributori.core.Potenza

// Ogni sezione di Qui Car ricorda le sue scelte (in file separati sul telefono).
// Quale sezione si è aperta l'ultima volta invece non si ricorda: si riparte sempre da «Cosa cerchi?».
// Valori iniziali presi da config.js delle web app Qui Colonnine e Qui Parking.

/** Scelte della sezione Colonnine di ricarica. */
data class PreferenzeColonnine(val potenza: Potenza, val raggioMetri: Double, val perPrezzo: Boolean) {
    val descrizione: String get() = if (potenza == Potenza.TUTTE) "Colonnine" else "Colonnine · ${potenza.nome}"

    companion object {
        val RAGGI = listOf(2_000.0, 5_000.0, 10_000.0, 20_000.0)
        private const val FILE = "preferenze_colonnine"

        fun leggi(ctx: Context): PreferenzeColonnine {
            val p = ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            return PreferenzeColonnine(
                potenza = Potenza.daCodice(p.getString("potenza", null)) ?: Potenza.TUTTE,
                raggioMetri = p.getFloat("raggioMetri", 5_000f).toDouble(),
                perPrezzo = p.getBoolean("perPrezzo", true)
            )
        }

        fun salva(ctx: Context, pref: PreferenzeColonnine) {
            ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
                .putString("potenza", pref.potenza.codice)
                .putFloat("raggioMetri", pref.raggioMetri.toFloat())
                .putBoolean("perPrezzo", pref.perPrezzo)
                .apply()
        }
    }
}

/** Scelte della sezione Parcheggi. */
data class PreferenzeParcheggi(val filtro: FiltroParcheggi, val raggioMetri: Double) {
    val descrizione: String get() = when (filtro) {
        FiltroParcheggi.TUTTI -> "Parcheggi"
        FiltroParcheggi.GRATUITI -> "Parcheggi gratuiti"
        FiltroParcheggi.COPERTI -> "Parcheggi coperti"
    }

    companion object {
        val RAGGI = listOf(500.0, 1_000.0, 2_000.0, 5_000.0)
        private const val FILE = "preferenze_parcheggi"

        fun leggi(ctx: Context): PreferenzeParcheggi {
            val p = ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            return PreferenzeParcheggi(
                filtro = FiltroParcheggi.daCodice(p.getString("filtro", null)) ?: FiltroParcheggi.TUTTI,
                raggioMetri = p.getFloat("raggioMetri", 1_000f).toDouble()
            )
        }

        fun salva(ctx: Context, pref: PreferenzeParcheggi) {
            ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
                .putString("filtro", pref.filtro.codice)
                .putFloat("raggioMetri", pref.raggioMetri.toFloat())
                .apply()
        }
    }
}
