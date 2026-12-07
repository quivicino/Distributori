import UIKit
import WebKit

/// Sullo schermo dell'iPhone Qui Car parte sempre dalla pagina «Cosa cerchi?» (la scelta non viene ricordata).
/// Ogni voce apre la web app pubblicata della sezione (Qui Distributori, Qui Parking, Qui Colonnine),
/// così resta una sola interfaccia da mantenere per ognuna; ogni web app ricorda le sue scelte.
/// Qui si chiede anche il permesso di posizione che serve a CarPlay.
final class TelefonoSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = SceltaViewController()
        window.makeKeyAndVisible()
        self.window = window
        Posizione.condivisa.avvia()
    }
}

/// Le tre sezioni di Qui Car. Sul telefono ognuna apre la sua web app (progetti separati, da tenere allineati);
/// su CarPlay ognuna ha le sue schermate (cartella CarPlay).
enum Sezione: CaseIterable {
    case distributori, parcheggi, colonnine

    var titolo: String {
        switch self {
        case .distributori: return "Distributori di benzina"
        case .parcheggi: return "Parcheggi"
        case .colonnine: return "Colonnine di ricarica"
        }
    }

    var sottotitolo: String {
        switch self {
        case .distributori: return "Prezzi di benzina, gasolio, GPL e metano"
        case .parcheggi: return "Parcheggi vicini e posti liberi segnalati"
        case .colonnine: return "Colonnine per auto elettriche e prezzi"
        }
    }

    var nomeApp: String {
        switch self {
        case .distributori: return "Qui Distributori"
        case .parcheggi: return "Qui Parking"
        case .colonnine: return "Qui Colonnine"
        }
    }

    var indirizzo: URL {
        switch self {
        case .distributori: return URL(string: "https://quivicino.github.io/Distributori/")!
        case .parcheggi: return URL(string: "https://quivicino.github.io/Parking/")!
        case .colonnine: return URL(string: "https://quivicino.github.io/Colonnine/")!
        }
    }

    var immagine: String {
        switch self {
        case .distributori: return "SezioneDistributori"
        case .parcheggi: return "SezioneParcheggi"
        case .colonnine: return "SezioneColonnine"
        }
    }

    /// true se il link appartiene alla web app della sezione (gli altri si aprono fuori dall'app).
    func interno(_ url: URL) -> Bool { url.host == indirizzo.host && url.path.hasPrefix(indirizzo.path) }
}

/// La pagina «Cosa cerchi?».
final class SceltaViewController: UIViewController {
    private weak var aperta: WebAppViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        let barra = BarraQuiCar()
        let titolo = UILabel()
        titolo.text = "Cosa cerchi?"
        titolo.font = .systemFont(ofSize: 30, weight: .bold)
        titolo.adjustsFontForContentSizeCategory = true
        let sotto = UILabel()
        sotto.text = "Scegli cosa vuoi trovare vicino a te."
        sotto.font = .preferredFont(forTextStyle: .subheadline)
        sotto.textColor = .secondaryLabel
        sotto.numberOfLines = 0

        let colonna = UIStackView(arrangedSubviews: [titolo, sotto] + Sezione.allCases.map(voce))
        colonna.axis = .vertical
        colonna.spacing = 14
        colonna.setCustomSpacing(4, after: titolo)
        colonna.setCustomSpacing(20, after: sotto)

        let scorri = UIScrollView()
        scorri.alwaysBounceVertical = true
        for v in [barra, scorri] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        colonna.translatesAutoresizingMaskIntoConstraints = false
        scorri.addSubview(colonna)
        NSLayoutConstraint.activate([
            barra.topAnchor.constraint(equalTo: view.topAnchor),
            barra.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            barra.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            barra.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 60),
            scorri.topAnchor.constraint(equalTo: barra.bottomAnchor),
            scorri.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scorri.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scorri.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            colonna.topAnchor.constraint(equalTo: scorri.contentLayoutGuide.topAnchor, constant: 26),
            colonna.bottomAnchor.constraint(equalTo: scorri.contentLayoutGuide.bottomAnchor, constant: -24),
            colonna.leadingAnchor.constraint(equalTo: scorri.frameLayoutGuide.leadingAnchor, constant: 18),
            colonna.trailingAnchor.constraint(equalTo: scorri.frameLayoutGuide.trailingAnchor, constant: -18)
        ])

        // I comandi di Siri sul percorso mostrano il percorso nella sezione Distributori: la aprono se serve.
        PonteWebApp.condiviso.apriDistributori = { [weak self] in self?.apri(.distributori) }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    private func voce(_ s: Sezione) -> UIView {
        let pulsante = UIButton(type: .system)
        pulsante.backgroundColor = .secondarySystemGroupedBackground
        pulsante.layer.cornerRadius = 18
        pulsante.layer.shadowColor = UIColor.black.cgColor
        pulsante.layer.shadowOpacity = 0.08
        pulsante.layer.shadowRadius = 6
        pulsante.layer.shadowOffset = CGSize(width: 0, height: 2)
        pulsante.accessibilityLabel = s.titolo
        pulsante.addAction(UIAction { [weak self] _ in self?.apri(s) }, for: .touchUpInside)

        let icona = UIImageView(image: UIImage(named: s.immagine))
        icona.layer.cornerRadius = 15
        icona.clipsToBounds = true
        let titolo = UILabel()
        titolo.text = s.titolo
        titolo.font = .systemFont(ofSize: 19, weight: .bold)
        titolo.numberOfLines = 0
        let sotto = UILabel()
        sotto.text = s.sottotitolo
        sotto.font = .preferredFont(forTextStyle: .subheadline)
        sotto.textColor = .secondaryLabel
        sotto.numberOfLines = 0
        let testi = UIStackView(arrangedSubviews: [titolo, sotto])
        testi.axis = .vertical
        testi.spacing = 3
        let freccia = UIImageView(image: UIImage(systemName: "chevron.right"))
        freccia.tintColor = .tertiaryLabel
        freccia.setContentHuggingPriority(.required, for: .horizontal)
        let riga = UIStackView(arrangedSubviews: [icona, testi, freccia])
        riga.alignment = .center
        riga.spacing = 14
        riga.isUserInteractionEnabled = false
        riga.translatesAutoresizingMaskIntoConstraints = false
        pulsante.addSubview(riga)
        NSLayoutConstraint.activate([
            icona.widthAnchor.constraint(equalToConstant: 62),
            icona.heightAnchor.constraint(equalToConstant: 62),
            riga.topAnchor.constraint(equalTo: pulsante.topAnchor, constant: 14),
            riga.bottomAnchor.constraint(equalTo: pulsante.bottomAnchor, constant: -14),
            riga.leadingAnchor.constraint(equalTo: pulsante.leadingAnchor, constant: 14),
            riga.trailingAnchor.constraint(equalTo: pulsante.trailingAnchor, constant: -14)
        ])
        return pulsante
    }

    /// Apre la sezione a tutto schermo (se è già aperta non fa niente).
    func apri(_ s: Sezione) {
        if let a = aperta, a.sezione == s { return }
        let web = WebAppViewController(sezione: s)
        web.modalPresentationStyle = .fullScreen
        let mostra = { [weak self] in
            self?.present(web, animated: true)
            self?.aperta = web
        }
        if presentedViewController != nil { dismiss(animated: false, completion: mostra) } else { mostra() }
    }
}

/// Barra in alto con il logo e la sfumatura nero → blu → viola delle app «Qui».
final class BarraQuiCar: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        let g = layer as! CAGradientLayer
        g.colors = [UIColor.black, UIColor(red: 0, green: 0.23, blue: 0.84, alpha: 1),
                    UIColor(red: 0.42, green: 0.24, blue: 0.75, alpha: 1), UIColor(red: 0.84, green: 0, blue: 0.16, alpha: 1)].map(\.cgColor)
        g.startPoint = CGPoint(x: 0, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 0.5)
        let nome = UILabel()
        nome.text = "QUI CAR"
        nome.textColor = .white
        nome.font = .systemFont(ofSize: 21, weight: .heavy)
        nome.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nome)
        NSLayoutConstraint.activate([
            nome.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor, constant: 6),
            nome.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { fatalError("non usato") }
}

/// Una sezione aperta: barra «‹ Cosa cerchi?» e sotto la web app della sezione.
final class WebAppViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    let sezione: Sezione
    private var webView: WKWebView!
    private let ascolto = AscoltoVocale.condiviso
    private let preferenze = PontePreferenze()

    init(sezione: Sezione) {
        self.sezione = sezione
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("non usato") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // "QuiCar/" nello user agent: la web app capisce di essere dentro l'app e non propone di installarla.
        config.applicationNameForUserAgent = "Mobile/15E148 QuiCar/1.0"
        // Risposta a voce a «Ti porto lì?» (la WebView non ha il riconoscimento vocale del browser).
        config.userContentController.addScriptMessageHandler(ascolto, contentWorld: .page, name: "quiCarAscolta")
        if sezione == .distributori {
            // Scelte dell'app (carburante, modo, raggio, pausa, percorso) condivise con Siri, Comandi Rapidi e CarPlay.
            config.userContentController.add(preferenze, name: "quiCarPreferenze")
            let script = Preferenze.scriptPerWebApp
            if !script.isEmpty {
                config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
        }
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        if sezione == .distributori { PonteWebApp.condiviso.webView = webView }

        let contenitore = UIView()
        contenitore.backgroundColor = .black
        let barra = UIView()
        barra.backgroundColor = .black
        var stile = UIButton.Configuration.filled()
        stile.title = "Cosa cerchi?"
        stile.image = UIImage(systemName: "chevron.left")
        stile.imagePadding = 6
        stile.baseBackgroundColor = UIColor(white: 0.16, alpha: 1)
        stile.baseForegroundColor = .white
        stile.cornerStyle = .medium
        let indietro = UIButton(configuration: stile)
        indietro.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let nome = UILabel()
        nome.text = sezione.nomeApp
        nome.textColor = UIColor(white: 0.8, alpha: 1)
        nome.font = .preferredFont(forTextStyle: .subheadline)
        for v in [indietro, nome] { v.translatesAutoresizingMaskIntoConstraints = false; barra.addSubview(v) }
        for v in [barra, webView!] { v.translatesAutoresizingMaskIntoConstraints = false; contenitore.addSubview(v) }
        NSLayoutConstraint.activate([
            barra.topAnchor.constraint(equalTo: contenitore.safeAreaLayoutGuide.topAnchor),
            barra.leadingAnchor.constraint(equalTo: contenitore.leadingAnchor),
            barra.trailingAnchor.constraint(equalTo: contenitore.trailingAnchor),
            barra.heightAnchor.constraint(equalToConstant: 46),
            indietro.leadingAnchor.constraint(equalTo: barra.leadingAnchor, constant: 10),
            indietro.centerYAnchor.constraint(equalTo: barra.centerYAnchor),
            nome.trailingAnchor.constraint(equalTo: barra.trailingAnchor, constant: -16),
            nome.centerYAnchor.constraint(equalTo: barra.centerYAnchor),
            webView.topAnchor.constraint(equalTo: barra.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: contenitore.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: contenitore.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: contenitore.bottomAnchor)
        ])
        view = contenitore
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        webView.load(URLRequest(url: sezione.indirizzo))
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Chiusa la sezione, la pagina si ferma (niente suoni o GPS in sottofondo).
        if isBeingDismissed || presentingViewController == nil {
            webView.stopLoading()
            webView.loadHTMLString("", baseURL: nil)
            if PonteWebApp.condiviso.webView === webView { PonteWebApp.condiviso.webView = nil }
        }
    }

    // I link esterni (navigatore, OpenStreetMap, guida…) si aprono fuori dall'app.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { return decisionHandler(.allow) }
        if sezione.interno(url) || url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" {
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
        <h2>Nessuna connessione</h2><p>Qui Car ha bisogno di internet per scaricare i dati.</p>
        <p><a href="\(sezione.indirizzo.absoluteString)">Riprova</a></p></body>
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
    /// Apre la sezione Distributori sull'iPhone (la imposta SceltaViewController).
    var apriDistributori: (() -> Void)?
    private var giro = 0

    func prova() {}   // la pagina ha finito di caricarsi: i tentativi di `mostraPercorso` ripartono da soli

    /// Mostra nell'app il percorso verso la destinazione, con il distributore scelto (QuiCar.mostraPercorso in app.js),
    /// e aspetta che la web app abbia finito (percorso calcolato e prezzi scaricati), al massimo `attesaMassima` secondi.
    /// Così la voce e il microfono dei comandi partono dopo i suoni della pagina, che altrimenti li interrompono.
    func mostraPercorso(lat: Double, lon: Double, nome: String, fascia: Double, carburante: String,
                        idDistributore: String, attesaMassima: Double = 40) async {
        giro += 1
        let mio = giro
        apriDistributori?()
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
