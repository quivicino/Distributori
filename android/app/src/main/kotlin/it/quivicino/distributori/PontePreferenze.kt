package it.quivicino.distributori

import android.content.Context
import android.webkit.JavascriptInterface
import it.quivicino.distributori.core.Carburante
import it.quivicino.distributori.core.Modo
import org.json.JSONObject

/**
 * Tiene allineate le scelte della web app (localStorage "distributori.*") con quelle dell'app,
 * così Android Auto usa lo stesso carburante, modo, raggio e marchi dei pulsanti sul telefono.
 * La web app chiama [salva] a ogni cambio; [script] riporta nella pagina le scelte fatte in auto.
 */
class PontePreferenze(private val ctx: Context) {

    @JavascriptInterface
    fun salva(json: String) {
        val dati = try { JSONObject(json) } catch (e: Exception) { return }
        val prima = Preferenze.leggi(ctx)
        val dopo = prima.copy(
            carburante = Carburante.daCodice(dati.optString("carburante")) ?: prima.carburante,
            modo = Modo.daCodice(dati.optString("modo")) ?: prima.modo,
            raggioMetri = dati.optString("raggio").toDoubleOrNull()?.takeIf { it > 0 } ?: prima.raggioMetri,
            marchi = if (dati.has("marchi")) dati.optString("marchi") else prima.marchi
        )
        if (dopo != prima || !salvate(ctx)) Preferenze.salva(ctx, dopo)
    }

    companion object {
        const val NOME = "QuiCarPreferenze"

        private fun salvate(ctx: Context) =
            ctx.getSharedPreferences("preferenze", Context.MODE_PRIVATE).contains("carburante")

        /** Script eseguito prima della web app: le dà le scelte salvate nell'app (se ce ne sono). */
        fun script(ctx: Context): String {
            if (!salvate(ctx)) return ""
            val p = Preferenze.leggi(ctx)
            val valori = mutableMapOf("carburante" to p.carburante.codice, "modo" to p.modo.codice)
            // Il menu del raggio della web app ha 1, 2, 5 e 10 km; Android Auto ha anche 20 km.
            if (p.raggioMetri in listOf(1_000.0, 2_000.0, 5_000.0, 10_000.0)) valori["raggio"] = p.raggioMetri.toInt().toString()
            val righe = valori.entries.joinToString(" ") { "localStorage.setItem('distributori.${it.key}', '${it.value}');" }
            return "try { $righe } catch (e) {}"
        }
    }
}
