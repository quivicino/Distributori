package it.quivicino.distributori

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.webkit.JavascriptInterface
import android.webkit.WebView
import org.json.JSONObject

/**
 * Riconoscimento vocale per la web app: dopo «Ti porto lì?» la pagina chiama
 * `QuiCarAscolto.ascolta(id)` e riceve il testo con `window.__quiCarRisposta(id, testo)`.
 * Serve perché la WebView di Android non ha il riconoscimento vocale del browser.
 */
class AscoltoVocale(private val activity: Activity, private val web: WebView) {
    private var riconoscitore: SpeechRecognizer? = null

    @JavascriptInterface
    fun ascolta(id: String) {
        activity.runOnUiThread {
            if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                // La prima volta chiede il microfono; la risposta varrà dalla domanda successiva.
                activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 2)
                rispondi(id, "")
                return@runOnUiThread
            }
            if (!SpeechRecognizer.isRecognitionAvailable(activity)) { rispondi(id, ""); return@runOnUiThread }
            riconoscitore?.destroy()
            val r = SpeechRecognizer.createSpeechRecognizer(activity)
            riconoscitore = r
            var risposto = false
            fun fine(testo: String) {
                if (risposto) return
                risposto = true
                rispondi(id, testo)
                r.destroy()
                if (riconoscitore === r) riconoscitore = null
            }
            r.setRecognitionListener(object : RecognitionListener {
                override fun onResults(results: Bundle?) {
                    fine(results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.joinToString(" ") ?: "")
                }
                override fun onError(error: Int) = fine("")
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, "it-IT")
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
            }
            r.startListening(intent)
        }
    }

    private fun rispondi(id: String, testo: String) {
        val js = "window.__quiCarRisposta(${JSONObject.quote(id)}, ${JSONObject.quote(testo)})"
        activity.runOnUiThread { web.evaluateJavascript(js, null) }
    }

    fun chiudi() {
        riconoscitore?.destroy()
        riconoscitore = null
    }

    companion object {
        const val NOME = "QuiCarAscolto"
    }
}
