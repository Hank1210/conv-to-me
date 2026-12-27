import AppKit

/// Ein eingelesenes Dokument. Nach dem Laden wird es nicht mehr verändert und darf deshalb den Thread wechseln.
struct DocumentContent: @unchecked Sendable {
    var text: NSAttributedString
    /// Kopf- und Fußzeilen, nur für PDF.
    var header: NSAttributedString?
    var footer: NSAttributedString?
    /// Eigene erste Seite. `nil` in `firstHeader` heißt dann: ohne Kopfzeile.
    var hasOwnFirstPage = false
    var firstHeader: NSAttributedString?
    var firstFooter: NSAttributedString?
    var headerDistance: CGFloat = 35
    var footerDistance: CGFloat = 35
    /// 2 cm, wenn das Dokument nichts vorgibt.
    var margins = NSEdgeInsets(top: 56.7, left: 56.7, bottom: 56.7, right: 56.7)
    var isLandscape = false

    func pageSize(_ size: ConversionOptions.PageSize) -> CGSize {
        let portrait = size == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 612, height: 792)
        return isLandscape ? CGSize(width: portrait.height, height: portrait.width) : portrait
    }
}

extension NSAttributedString.Key {
    /// Platzhalter in Kopf- und Fußzeilen: `PAGE` oder `NUMPAGES`.
    static let pageField = NSAttributedString.Key("ConvPageField")
    /// Tiefe eines Zitats, ab 1. Gilt für ganze Absätze.
    static let quoteLevel = NSAttributedString.Key("ConvQuoteLevel")
    /// Linke Kanten der Balken neben einem Zitat, in Punkt.
    static let quoteBars = NSAttributedString.Key("ConvQuoteBars")
    /// Linke Kante der grauen Fläche hinter einem Codeblock, in Punkt.
    static let codeBlock = NSAttributedString.Key("ConvCodeBlock")
    /// Ein leerer Absatz, der eine Trennlinie zeigt.
    static let isRule = NSAttributedString.Key("ConvRule")
}

/// Ein Bild aus einem Dokument, fertig zum Einbetten.
struct EmbeddedImage {
    let data: Data
    let isJPEG: Bool
    let pixels: CGSize
    /// Anzeigegröße in Punkt.
    let size: CGSize

    var fileExtension: String { isJPEG ? "jpg" : "png" }
    var mimeType: String { isJPEG ? "image/jpeg" : "image/png" }

    /// `nil`, wenn das Bild fehlt oder kein Pixelbild ist.
    init?(_ attachment: NSTextAttachment) {
        guard let data = attachment.contents ?? attachment.fileWrapper?.regularFileContents,
              let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else { return nil }
        isJPEG = data.starts(with: [0xFF, 0xD8])
        if isJPEG || data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            self.data = data
        } else if let png = bitmap.representation(using: .png, properties: [:]) {
            self.data = png
        } else {
            return nil
        }
        pixels = CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        let shown = attachment.bounds.size
        size = shown.width > 0 && shown.height > 0 ? shown : bitmap.size
    }

    static func attachment(_ data: Data, size: CGSize?) -> NSTextAttachment? {
        guard let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 0 else { return nil }
        let attachment = NSTextAttachment(data: data, ofType: nil)
        let image = NSImage(size: size ?? bitmap.size)
        image.addRepresentation(bitmap)
        attachment.image = image
        attachment.bounds = CGRect(origin: .zero, size: image.size)
        return attachment
    }
}
