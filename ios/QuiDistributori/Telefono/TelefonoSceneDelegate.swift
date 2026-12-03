import UIKit
import WebKit

/// Sullo schermo dell'iPhone l'app mostra la web app pubblicata, così resta una sola interfaccia
/// da mantenere. Qui si chiede anche il permesso di posizione che serve a CarPlay.
final class TelefonoSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = WebAppViewController()
        window.makeKeyAndVisible()
        self.window = window
        Posizione.condivisa.avvia()
    }
}

final class WebAppViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    static let indirizzo = URL(string: "https://quivicino.github.io/Distributori/")!

    private var webView: WKWebView!
    private let ascolto = AscoltoVocale.condiviso
    private let preferenze = PontePreferenze()

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // "QuiCar/" nello user agent: la web app capisce di essere dentro l'app e non propone di installarla.
        config.applicationNameForUserAgent = "Mobile/15E148 QuiCar/1.0"
        // Risposta a voce a «Ti porto lì?» (la WebView non ha il riconoscimento vocale del browser).
        config.userContentController.addScriptMessageHandler(ascolto, contentWorld: .page, name: "quiCarAscolta")
        // Scelte dell'app (carburante, modo, raggio, pausa, percorso) condivise con Siri, Comandi Rapidi e CarPlay.
        config.userContentController.add(preferenze, name: "quiCarPreferenze")
        let script = Preferenze.scriptPerWebApp
        if !script.isEmpty {
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        view = webView
        PonteWebApp.condiviso.webView = webView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        webView.load(URLRequest(url: Self.indirizzo))
    }

    // I link esterni (navigatore, OpenStreetMap, guida…) si aprono fuori dall'app.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { return decisionHandler(.allow) }
        let interno = url.host == Self.indirizzo.host && url.path.hasPrefix("/Distributori")
        if interno || url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" {
            decisionHandler(.allow)
        } else if navigationAction.targetFrame?.isMainFrame == false {
            decisionHandler(.allow)   // iframe e risorse della pagina
        } else {
            apriFuori(url)
            decisionHandler(.cancel)
        }
    }

    // target="_blank": apre fuori dall'app.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { apriFuori(url) }
        return nil
    }

    /// «Portami qui» e «Fermati qui e prosegui» passano dallo stesso codice di Siri (Navigazione.apri);
    /// gli altri link si aprono nell'app giusta o in Safari.
    private func apriFuori(_ url: URL) {
        if Navigazione.apriLinkWebApp(url) { return }
        UIApplication.shared.open(url)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        mostraErrore()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        mostraErrore()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        PonteWebApp.condiviso.prova()
    }

    private func mostraErrore() {
        let html = """
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <body style="font-family:-apple-system;text-align:center;padding:30vh 24px;color:#555">
        <h2>Nessuna connessione</h2><p>Qui Car ha bisogno di internet per scaricare i prezzi.</p>
        <p><a href="\(Self.indirizzo.absoluteString)">Riprova</a></p></body>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }
}

/// Riceve dalla web app le scelte salvate nel suo localStorage (vedi Preferenze.daWebApp).
final class PontePreferenze: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if let dati = message.body as? [String: Any] { Preferenze.daWebApp(dati) }
    }
}

/// Fa fare qualcosa alla web app dai comandi (Siri, Comandi Rapidi). Se la pagina non è ancora pronta
/// (app appena aperta dal comando) riprova ogni mezzo secondo.
@MainActor
final class PonteWebApp {
    static let condiviso = PonteWebApp()
    weak var webView: WKWebView?
    private var giro = 0

    func prova() {}   // la pagina ha finito di caricarsi: i tentativi di `mostraPercorso` ripartono da soli

    /// Mostra nell'app il percorso verso la destinazione, con il distributore scelto (QuiCar.mostraPercorso in app.js),
    /// e aspetta che la web app abbia finito (percorso calcolato e prezzi scaricati), al massimo `attesaMassima` secondi.
    /// Così la voce e il microfono dei comandi partono dopo i suoni della pagina, che altrimenti li interrompono.
    func mostraPercorso(lat: Double, lon: Double, nome: String, fascia: Double, carburante: String,
                        idDistributore: String, attesaMassima: Double = 40) async {
        giro += 1
        let mio = giro
        let dati: [String: Any] = ["lat": lat, "lon": lon, "nome": nome, "fascia": fascia, "carburante": carburante, "id": idDistributore]
        guard let json = try? JSONSerialization.data(withJSONObject: dati), let testo = String(data: json, encoding: .utf8) else { return }
        // Solo evaluateJavaScript (Objective-C): le versioni async di WebKit per Swift mancano sui sistemi più vecchi.
        let avvia = "(window.QuiCar && window.QuiCar.mostraPercorso) ? (window.__quiCarPercorso = 'in corso', " +
            "window.QuiCar.mostraPercorso(\(testo)).then(function (r) { window.__quiCarPercorso = r || 'fatto'; }), 1) : 0"
        let inizio = Date()
        var avviato = false
        while mio == giro && Date().timeIntervalSince(inizio) < attesaMassima {
            if let web = webView, !web.isLoading {
                if !avviato {
                    avviato = (await esegui(avvia, in: web) as? Int) == 1
                } else if let stato = await esegui("window.__quiCarPercorso || ''", in: web) as? String, stato != "in corso" {
                    return
                }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    private func esegui(_ js: String, in web: WKWebView) async -> Any? {
        await withCheckedContinuation { (c: CheckedContinuation<Any?, Never>) in
            web.evaluateJavaScript(js) { esito, _ in c.resume(returning: esito) }
        }
    }
}
