import UIKit

/// Spilli e etichette colorate per CarPlay, con i colori della web app (style.css).
@MainActor
enum Disegni {
    static func colore(_ fascia: Fascia) -> UIColor {
        switch fascia {
        case .economico: return UIColor(red: 0x15 / 255, green: 0x80 / 255, blue: 0x5a / 255, alpha: 1)
        case .medio: return UIColor(red: 0xb8 / 255, green: 0x79 / 255, blue: 0x00 / 255, alpha: 1)
        case .caro: return UIColor(red: 0xc2 / 255, green: 0x3a / 255, blue: 0x2f / 255, alpha: 1)
        case .nd: return .systemGray
        }
    }

    /// Lato massimo che Apple concede ai segnaposto della mappa CarPlay (40 × 40 punti).
    static let latoSpillo: CGFloat = 40

    /// Segnaposto per la mappa: etichetta colorata con il prezzo (come nella web app) e,
    /// sotto, il punto esatto del distributore. "selezionato" aggiunge il bordo blu.
    static func spillo(prezzo: String, fascia: Fascia, selezionato: Bool = false) -> UIImage {
        spillo(testo: prezzo, colore: colore(fascia), selezionato: selezionato)
    }

    /// Come sopra, con testo e colore qualsiasi (sezioni Parcheggi e Colonnine).
    static func spillo(testo prezzo: String, colore riempimento: UIColor, selezionato: Bool = false) -> UIImage {
        let lato = latoSpillo
        return UIGraphicsImageRenderer(size: CGSize(width: lato, height: lato)).image { _ in
            // Etichetta con il prezzo, in alto
            let etichetta = CGRect(x: 1, y: 3, width: lato - 2, height: 21)
            let bordo = UIBezierPath(roundedRect: etichetta, cornerRadius: 6)
            riempimento.setFill()
            bordo.fill()
            (selezionato ? UIColor.systemBlue : UIColor.white).setStroke()
            bordo.lineWidth = selezionato ? 2.5 : 1.5
            bordo.stroke()
            let stile = NSMutableParagraphStyle()
            stile.alignment = .center
            let attributi: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .heavy),
                .foregroundColor: UIColor.white,
                .paragraphStyle: stile
            ]
            let altezza = (prezzo as NSString).size(withAttributes: attributi).height
            (prezzo as NSString).draw(in: CGRect(x: etichetta.minX, y: etichetta.midY - altezza / 2,
                                                 width: etichetta.width, height: altezza),
                                      withAttributes: attributi)
            // Punto sulla posizione, in basso al centro
            let punto = CGRect(x: lato / 2 - 5, y: 28, width: 10, height: 10)
            UIColor.white.setFill()
            UIBezierPath(ovalIn: punto).fill()
            riempimento.setFill()
            UIBezierPath(ovalIn: punto.insetBy(dx: 2, dy: 2)).fill()
        }
    }

    /// Segnaposto numerato (1–6), colorato per fascia: lo stesso numero è nella riga del riquadro
    /// e nella pagina Elenco. Il prezzo non va sul segnaposto: con iOS 26 spesso non si legge.
    static func numero(_ n: Int, colore riempimento: UIColor, selezionato: Bool = false) -> UIImage {
        let lato = latoSpillo
        return UIGraphicsImageRenderer(size: CGSize(width: lato, height: lato)).image { _ in
            let cerchio = UIBezierPath(ovalIn: CGRect(x: 3, y: 3, width: lato - 6, height: lato - 6))
            riempimento.setFill()
            cerchio.fill()
            (selezionato ? UIColor.systemBlue : UIColor.white).setStroke()
            cerchio.lineWidth = selezionato ? 4 : 2.5
            cerchio.stroke()
            let stile = NSMutableParagraphStyle()
            stile.alignment = .center
            let attributi: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 17, weight: .heavy),
                .foregroundColor: UIColor.white,
                .paragraphStyle: stile
            ]
            let testo = String(n) as NSString
            let altezza = testo.size(withAttributes: attributi).height
            testo.draw(in: CGRect(x: 0, y: lato / 2 - altezza / 2, width: lato, height: altezza), withAttributes: attributi)
        }
    }

    /// Marchio sul segnaposto: sigla e colori della compagnia (testo, non il logo vero: i loghi sono marchi registrati).
    static func marchio(_ bandiera: String) -> (sigla: String, sfondo: UIColor, testo: UIColor) {
        func c(_ r: Int, _ g: Int, _ b: Int) -> UIColor { UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
        switch Logica.gruppoMarchio(bandiera) {
        case "eni": return ("eni", c(0xFF, 0xD1, 0x00), .black)
        case "ip": return ("IP", c(0x00, 0x4A, 0x99), c(0xFF, 0xD1, 0x00))
        case "q8": return ("Q8", c(0x00, 0x3E, 0x7E), c(0xF6, 0xA2, 0x1B))
        case "esso": return ("Esso", .white, c(0xE3, 0x18, 0x37))
        case "tamoil": return ("Tamoil", c(0xF2, 0x65, 0x22), .white)
        case "bianche": return ("Bianca", c(0x55, 0x55, 0x55), .white)
        default:
            let nome = bandiera.trimmingCharacters(in: .whitespaces)
            return (nome.isEmpty ? "Altro" : String(nome.prefix(6)), c(0x55, 0x55, 0x55), .white)
        }
    }

    /// Segnaposto della mappa Distributori: in alto il marchio, sotto il prezzo nel colore della fascia.
    /// Tutto nei 40 × 40 punti che Apple concede.
    static func spilloMarchio(prezzo: String, fascia: Fascia, bandiera: String, selezionato: Bool = false) -> UIImage {
        let lato = latoSpillo
        let m = marchio(bandiera)
        return UIGraphicsImageRenderer(size: CGSize(width: lato, height: lato)).image { _ in
            let stile = NSMutableParagraphStyle()
            stile.alignment = .center
            func scrivi(_ testo: String, in r: CGRect, dimensione: CGFloat, colore: UIColor, cifre: Bool) {
                var font = cifre ? UIFont.monospacedDigitSystemFont(ofSize: dimensione, weight: .heavy)
                                 : UIFont.systemFont(ofSize: dimensione, weight: .heavy)
                var attributi: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colore, .paragraphStyle: stile]
                // rimpicciolisce le sigle lunghe finché stanno nella larghezza
                while (testo as NSString).size(withAttributes: attributi).width > r.width - 2 && font.pointSize > 7 {
                    font = font.withSize(font.pointSize - 0.5)
                    attributi[.font] = font
                }
                let h = (testo as NSString).size(withAttributes: attributi).height
                (testo as NSString).draw(in: CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h), withAttributes: attributi)
            }
            let bordo = selezionato ? UIColor.systemBlue : UIColor.white
            // marchio
            let alto = CGRect(x: 2, y: 1, width: lato - 4, height: 15)
            let pAlto = UIBezierPath(roundedRect: alto, cornerRadius: 4)
            m.sfondo.setFill(); pAlto.fill()
            bordo.setStroke(); pAlto.lineWidth = selezionato ? 2 : 1; pAlto.stroke()
            scrivi(m.sigla, in: alto, dimensione: 10, colore: m.testo, cifre: false)
            // prezzo
            let basso = CGRect(x: 1, y: 17, width: lato - 2, height: 19)
            let pBasso = UIBezierPath(roundedRect: basso, cornerRadius: 5)
            colore(fascia).setFill(); pBasso.fill()
            bordo.setStroke(); pBasso.lineWidth = selezionato ? 2.5 : 1.5; pBasso.stroke()
            scrivi(prezzo, in: basso, dimensione: 12, colore: .white, cifre: true)
            // punta verso la posizione
            let punta = UIBezierPath()
            punta.move(to: CGPoint(x: lato / 2 - 4, y: 36)); punta.addLine(to: CGPoint(x: lato / 2 + 4, y: 36))
            punta.addLine(to: CGPoint(x: lato / 2, y: 40)); punta.close()
            colore(fascia).setFill(); punta.fill()
        }
    }

    /// Riquadro colorato con il prezzo, come le icone dell'elenco della web app.
    static func etichetta(_ testo: String, fascia: Fascia) -> UIImage {
        etichetta(testo, colore: colore(fascia))
    }

    static func etichetta(_ testo: String, colore riempimento: UIColor) -> UIImage {
        let lato: CGFloat = 44
        return UIGraphicsImageRenderer(size: CGSize(width: lato, height: lato)).image { _ in
            let riquadro = CGRect(x: 0, y: 8, width: lato, height: lato - 16)
            riempimento.setFill()
            UIBezierPath(roundedRect: riquadro, cornerRadius: 6).fill()
            let stile = NSMutableParagraphStyle()
            stile.alignment = .center
            let attributi: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: stile
            ]
            let altezza = (testo as NSString).size(withAttributes: attributi).height
            (testo as NSString).draw(in: CGRect(x: 0, y: riquadro.midY - altezza / 2, width: lato, height: altezza),
                                     withAttributes: attributi)
        }
    }

    static func spunta(_ attiva: Bool) -> UIImage? {
        UIImage(systemName: attiva ? "checkmark.circle.fill" : "circle")
    }
}
