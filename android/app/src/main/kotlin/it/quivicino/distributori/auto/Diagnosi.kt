package it.quivicino.distributori.auto

import android.content.Context
import androidx.car.app.CarContext
import androidx.car.app.model.Action
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.Template

/**
 * Diagnosi in auto: se una schermata va in errore, invece del messaggio generico di Android Auto
 * («Si è verificato un errore imprevisto») mostra il tipo di errore e il punto del codice, e lo ricorda
 * per la schermata «Cosa cerchi?» (riga «Ultimo errore»). Serve per capire i problemi sulle auto vere.
 */
object Diagnosi {
    private const val FILE = "diagnosi"
    private const val CHIAVE = "ultimoErrore"

    /** Esegue [blocco]; se lancia un'eccezione la salva e restituisce una schermata con il testo dell'errore. */
    inline fun sicuro(ctx: CarContext, blocco: () -> Template): Template =
        try {
            blocco()
        } catch (e: Throwable) {
            schermataErrore(ctx, e)
        }

    /** Esegue [blocco] (per esempio onStart); se lancia un'eccezione la salva e ridisegna la schermata. */
    inline fun proteggi(ctx: CarContext, blocco: () -> Unit) {
        try {
            blocco()
        } catch (e: Throwable) {
            salva(ctx, e)
        }
    }

    fun schermataErrore(ctx: CarContext, e: Throwable): Template {
        val testo = salva(ctx, e)
        return MessageTemplate.Builder("Errore in Qui Car:\n$testo")
            .setTitle("Qui Car · errore")
            .setHeaderAction(Action.BACK)
            .build()
    }

    /** Salva l'errore in breve (tipo, messaggio, prima riga del nostro codice) e lo restituisce. */
    fun salva(ctx: Context, e: Throwable): String {
        val radice = generateSequence(e) { it.cause }.last()
        val riga = (radice.stackTrace + e.stackTrace).firstOrNull { it.className.startsWith("it.quivicino") }
        val testo = listOfNotNull(
            "[versione ${versione(ctx)}] ${radice.javaClass.simpleName}: ${radice.message ?: ""}".take(240),
            riga?.let { "${it.fileName}:${it.lineNumber} (${it.methodName})" }
        ).joinToString("\n")
        runCatching {
            ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putString(CHIAVE, testo).commit()
        }
        return testo
    }

    /** Numero della versione installata (versionCode, = numero della build su GitHub). */
    fun versione(ctx: Context): Long =
        runCatching { ctx.packageManager.getPackageInfo(ctx.packageName, 0).longVersionCode }.getOrDefault(0L)

    fun ultimo(ctx: Context): String? =
        runCatching { ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).getString(CHIAVE, null) }.getOrNull()

    fun cancella(ctx: Context) {
        runCatching { ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().remove(CHIAVE).apply() }
    }

    /** Errori che fanno chiudere l'app (fuori dalle schermate): li salva prima della chiusura. */
    fun installa(ctx: Context) {
        val app = ctx.applicationContext
        val precedente = Thread.getDefaultUncaughtExceptionHandler()
        if (precedente is Gestore) return
        Thread.setDefaultUncaughtExceptionHandler(Gestore(app, precedente))
    }

    private class Gestore(val ctx: Context, val precedente: Thread.UncaughtExceptionHandler?) : Thread.UncaughtExceptionHandler {
        override fun uncaughtException(t: Thread, e: Throwable) {
            salva(ctx, e)
            precedente?.uncaughtException(t, e)
        }
    }
}
