package it.quivicino.distributori

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.text.Html
import android.text.method.LinkMovementMethod
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.webkit.GeolocationPermissions
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

/**
 * Sul telefono Qui Car parte sempre dalla pagina «Cosa cerchi?» (la scelta non viene ricordata).
 * Ogni voce apre la web app pubblicata della sezione (Qui Distributori, Qui Parking, Qui Colonnine),
 * così resta una sola interfaccia da mantenere per ognuna; ogni web app ricorda le sue scelte.
 * La barra in alto «‹ Cosa cerchi?» (o il tasto Indietro) riporta alla scelta.
 * Qui si chiede anche il permesso di posizione che serve ad Android Auto.
 */
class MainActivity : Activity() {
    private lateinit var radice: FrameLayout
    private lateinit var voce: LetturaVocale
    private var web: WebView? = null
    private var ascolto: AscoltoVocale? = null
    private var sezione: Sezione? = null
    private var giaConsentito = false

    private val scuro get() = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Lettura vocale: la WebView non ha speechSynthesis, la diamo noi con la voce del telefono.
        voce = LetturaVocale(this)
        radice = FrameLayout(this)
        // Da Android 15 l'app disegna anche sotto la barra di stato e quella dei tasti:
        // lasciamo lo spazio giusto (e quello della tastiera, per i campi di ricerca delle web app).
        radice.setOnApplyWindowInsetsListener { v, insets ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val i = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime())
                v.setPadding(i.left, i.top, i.right, i.bottom)
            } else {
                @Suppress("DEPRECATION")
                v.setPadding(insets.systemWindowInsetLeft, insets.systemWindowInsetTop, insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
            }
            insets
        }
        setContentView(radice)
        mostraScelta()

        giaConsentito = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!giaConsentito) {
            requestPermissions(
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), 1
            )
        }
    }

    private fun dp(v: Float): Int = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics).toInt()

    /** Icone della barra di stato chiare (su sfondo scuro) o scure (su sfondo chiaro). */
    private fun iconeChiare(chiare: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val chiaro = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            window.insetsController?.setSystemBarsAppearance(if (chiare) 0 else chiaro, chiaro)
        }
    }

    // ---------- Pagina «Cosa cerchi?» ----------

    private fun mostraScelta() {
        chiudiWeb()
        sezione = null
        val sfondo = if (scuro) Color.parseColor("#0e1116") else Color.parseColor("#f6f7fb")
        val testo = if (scuro) Color.parseColor("#eef1f6") else Color.parseColor("#172033")
        val testo2 = if (scuro) Color.parseColor("#9aa3b2") else Color.parseColor("#5b6475")
        val scheda = if (scuro) Color.parseColor("#1b2029") else Color.WHITE

        val colonna = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        colonna.addView(barraQuiCar())
        colonna.addView(TextView(this).apply {
            text = "Cosa cerchi?"
            setTextColor(testo)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 28f)
            typeface = Typeface.DEFAULT_BOLD
            setPadding(dp(22f), dp(26f), dp(22f), dp(4f))
        })
        colonna.addView(TextView(this).apply {
            text = "Scegli cosa vuoi trovare vicino a te."
            setTextColor(testo2)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setPadding(dp(22f), 0, dp(22f), dp(18f))
        })
        for (s in Sezione.entries) colonna.addView(voceScelta(s, scheda, testo, testo2))
        colonna.addView(avvisoFonti(testo2))

        radice.removeAllViews()
        radice.setBackgroundColor(sfondo)
        radice.addView(ScrollView(this).apply { addView(colonna) })
        iconeChiare(scuro)
        radice.requestApplyInsets()
    }

    /**
     * Avviso richiesto dalle norme di Google Play sulle informazioni governative:
     * Qui Car non rappresenta enti pubblici e indica con un link le fonti ufficiali dei dati.
     */
    private fun avvisoFonti(colore: Int): View = TextView(this).apply {
        text = Html.fromHtml(
            "<b>Qui Car è un'app indipendente e privata.</b> Non è affiliata, approvata o sponsorizzata " +
                "dal Ministero delle Imprese e del Made in Italy (MIMIT), dal GSE, dalla Piattaforma Unica Nazionale " +
                "o da altri enti governativi, e non li rappresenta. Mostra dati pubblici (open data) di queste fonti:<br><br>" +
                "• Prezzi dei carburanti: <a href=\"https://www.mimit.gov.it/it/open-data/elenco-dataset/carburanti-prezzi-praticati-e-anagrafica-degli-impianti\">MIMIT, open data prezzi carburanti</a> " +
                "(licenza <a href=\"https://www.dati.gov.it/iodl/2.0/\">IODL 2.0</a>)<br>" +
                "• Colonnine di ricarica: <a href=\"https://www.piattaformaunicanazionale.it\">Piattaforma Unica Nazionale (PUN)</a><br>" +
                "• Mappe e parcheggi: <a href=\"https://www.openstreetmap.org/copyright\">© OpenStreetMap contributors</a><br><br>" +
                "I siti del MIMIT e della PUN sono le fonti ufficiali. Possono limitare gli accessi automatici o da fuori Italia, " +
                "e il sito della PUN richiede JavaScript. Se una pagina non si apre, riprova da un normale browser in Italia.<br><br>" +
                "Fa sempre fede il prezzo esposto alla pompa.",
            Html.FROM_HTML_MODE_LEGACY
        )
        setTextColor(colore)
        setLinkTextColor(Color.parseColor("#3b82f6"))
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
        movementMethod = LinkMovementMethod.getInstance()
        setPadding(dp(22f), dp(6f), dp(22f), dp(28f))
    }

    /** Barra in alto con il logo e la sfumatura nero → blu → viola delle app «Qui». */
    private fun barraQuiCar(): View = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        setPadding(dp(16f), dp(12f), dp(16f), dp(12f))
        background = GradientDrawable(
            GradientDrawable.Orientation.LEFT_RIGHT,
            intArrayOf(Color.BLACK, Color.parseColor("#003bd7"), Color.parseColor("#6a3cc0"), Color.parseColor("#d6002a"))
        )
        addView(ImageView(this@MainActivity).apply {
            setImageResource(R.mipmap.ic_launcher)
            arrotonda(this, 9f)
        }, LinearLayout.LayoutParams(dp(36f), dp(36f)))
        addView(TextView(this@MainActivity).apply {
            text = "QUI CAR"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f)
            typeface = Typeface.DEFAULT_BOLD
            letterSpacing = 0.03f
            setPadding(dp(12f), 0, 0, 0)
        })
    }

    private fun arrotonda(v: View, raggioDp: Float) {
        v.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                outline.setRoundRect(0, 0, view.width, view.height, dp(raggioDp).toFloat())
            }
        }
        v.clipToOutline = true
    }

    private fun voceScelta(s: Sezione, scheda: Int, testo: Int, testo2: Int): View {
        val riga = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(14f), dp(14f), dp(14f), dp(14f))
            background = GradientDrawable().apply { setColor(scheda); cornerRadius = dp(18f).toFloat() }
            elevation = dp(2f).toFloat()
            isClickable = true
            isFocusable = true
            contentDescription = s.titolo
            setOnClickListener { apriSezione(s) }
        }
        riga.addView(ImageView(this).apply {
            setImageResource(s.icona)
            arrotonda(this, 15f)
        }, LinearLayout.LayoutParams(dp(62f), dp(62f)))
        val testi = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(14f), 0, dp(8f), 0)
            addView(TextView(this@MainActivity).apply {
                text = s.titolo
                setTextColor(testo)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
                typeface = Typeface.DEFAULT_BOLD
            })
            addView(TextView(this@MainActivity).apply {
                text = s.sottotitolo
                setTextColor(testo2)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            })
        }
        riga.addView(testi, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        riga.addView(TextView(this).apply {
            text = "›"
            setTextColor(Color.parseColor("#b0b5c0"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 28f)
        })
        return riga.also {
            it.layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                setMargins(dp(16f), 0, dp(16f), dp(14f))
            }
        }
    }

    // ---------- Sezione: barra «‹ Cosa cerchi?» + web app ----------

    @SuppressLint("SetJavaScriptEnabled")
    private fun apriSezione(s: Sezione) {
        chiudiWeb()
        sezione = s
        val w = WebView(this)
        w.settings.javaScriptEnabled = true
        w.settings.domStorageEnabled = true
        w.settings.setGeolocationEnabled(true)
        // Testo al 100%, come nel browser: senza questo la WebView ingrandisce tutto
        // seguendo la dimensione dei caratteri scelta nelle impostazioni del telefono.
        w.settings.textZoom = 100
        // "QuiCar/" nello user agent: la web app capisce di essere dentro l'app e non propone di installarla.
        w.settings.userAgentString = w.settings.userAgentString + " QuiCar/1.0"
        w.addJavascriptInterface(voce, LetturaVocale.NOME)
        // Risposta a voce a «Ti porto lì?»: la WebView non ha il riconoscimento vocale del browser.
        val a = AscoltoVocale(this, w)
        ascolto = a
        w.addJavascriptInterface(a, AscoltoVocale.NOME)
        // Scelte della web app Distributori condivise con Android Auto (e viceversa).
        if (s == Sezione.DISTRIBUTORI) w.addJavascriptInterface(PontePreferenze(this), PontePreferenze.NOME)
        val scriptPrimaDellaPagina = WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
        if (scriptPrimaDellaPagina) {
            WebViewCompat.addDocumentStartJavaScript(w, LetturaVocale.SCRIPT, setOf("https://quivicino.github.io"))
            val scelte = if (s == Sezione.DISTRIBUTORI) PontePreferenze.script(this) else ""
            if (scelte.isNotEmpty()) WebViewCompat.addDocumentStartJavaScript(w, scelte, setOf("https://quivicino.github.io"))
        }
        w.webChromeClient = object : WebChromeClient() {
            override fun onGeolocationPermissionsShowPrompt(origin: String, callback: GeolocationPermissions.Callback) {
                callback.invoke(origin, true, false)
            }
        }
        w.webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView, url: String?, favicon: android.graphics.Bitmap?) {
                if (!scriptPrimaDellaPagina) view.evaluateJavascript(LetturaVocale.SCRIPT, null)
            }

            // I link esterni (navigatore, OpenStreetMap, guida…) si aprono fuori dall'app.
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val url = request.url
                if (s.interno(url)) return false
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, url))
                } catch (e: ActivityNotFoundException) {
                    // nessuna app per aprirlo
                }
                return true
            }
        }
        web = w

        val colonna = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        colonna.addView(barraSezione(s), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(46f)))
        colonna.addView(w, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        radice.removeAllViews()
        radice.setBackgroundColor(Color.BLACK)
        radice.addView(colonna)
        iconeChiare(true)
        radice.requestApplyInsets()
        w.loadUrl(s.indirizzo.toString())
    }

    private fun barraSezione(s: Sezione): View = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        setBackgroundColor(Color.BLACK)
        setPadding(dp(8f), 0, dp(14f), 0)
        addView(TextView(this@MainActivity).apply {
            text = "‹ Cosa cerchi?"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setPadding(dp(12f), dp(6f), dp(12f), dp(6f))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#26282c"))
                cornerRadius = dp(10f).toFloat()
            }
            isClickable = true
            isFocusable = true
            setOnClickListener { mostraScelta() }
        })
        addView(TextView(this@MainActivity).apply {
            text = s.nomeApp
            setTextColor(Color.parseColor("#c9cbd1"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            gravity = Gravity.END
        }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
    }

    private fun chiudiWeb() {
        ascolto?.chiudi()
        ascolto = null
        web?.let {
            (it.parent as? ViewGroup)?.removeView(it)
            it.destroy()
        }
        web = null
    }

    // Al primo avvio la pagina parte prima del "Consenti" sulla posizione e trova il GPS bloccato:
    // appena il permesso arriva la ricarichiamo, così la web app trova subito dove sei.
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 1 && grantResults.any { it == PackageManager.PERMISSION_GRANTED } && !giaConsentito) {
            giaConsentito = true
            web?.reload()
        }
    }

    override fun onDestroy() {
        voce.chiudi()
        chiudiWeb()
        super.onDestroy()
    }

    @Deprecated("Gestione semplice del tasto Indietro")
    override fun onBackPressed() {
        val w = web
        when {
            w != null && w.canGoBack() -> w.goBack()
            sezione != null -> mostraScelta()
            else -> super.onBackPressed()
        }
    }
}
