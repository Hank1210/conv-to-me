import AppKit
import UniformTypeIdentifiers

extension UTType {
    static let docx = UTType(importedAs: "org.openxmlformats.wordprocessingml.document")
    static let odt = UTType(importedAs: "org.oasis-open.opendocument.text")
}

enum DocumentLoader {
    static func load(_ data: Data, type: UTType) async throws -> DocumentContent {
        switch type {
        case .docx: return try DocxReader.read(data)
        case .html: return try await html(data)
        case .rtf:
            guard data.starts(with: Data("{\\rtf".utf8)) else { throw ConversionError.unreadableSource }
            return try system(data, .rtf)
        case .odt:
            // Prüft auch, ob die Datei vollständig ist; Apples Leser gäbe sonst Teile davon zurück.
            let archive = try ZipArchive(data)
            guard let body = try archive.file("content.xml") else { throw ConversionError.unreadableSource }
            if let manifest = try archive.file("META-INF/manifest.xml"), manifest.range(of: Data("encryption-data".utf8)) != nil {
                throw ConversionError.passwordProtected
            }
            var content = try system(data, .openDocument)
            content.text = withHeadings(content.text, from: try OfficeXML.root(body))
            return content
        default:
            return DocumentContent(text: NSAttributedString(string: try TextDecoding.string(from: data), attributes: [
                .font: NSFont(name: "Helvetica", size: 11) ?? .systemFont(ofSize: 11)]))
        }
    }

    private static func system(_ data: Data, _ type: NSAttributedString.DocumentType) throws -> DocumentContent {
        var found: NSDictionary?
        guard let text = try? NSAttributedString(data: data, options: [.documentType: type], documentAttributes: &found)
        else { throw ConversionError.unreadableSource }
        let scaled = NSMutableAttributedString(attributedString: text)
        RunStyle.scaleScripts(in: scaled, by: RunStyle.scriptScale)
        var content = DocumentContent(text: ListMarkers.normalized(scaled))
        let attributes = found as? [String: Any] ?? [:]
        func margin(_ key: NSAttributedString.DocumentAttributeKey, _ standard: CGFloat) -> CGFloat {
            (attributes[key.rawValue] as? CGFloat).map { min(max($0, 14), 200) } ?? standard
        }
        content.margins = NSEdgeInsets(top: margin(.topMargin, 56.7), left: margin(.leftMargin, 56.7),
                                       bottom: margin(.bottomMargin, 56.7), right: margin(.rightMargin, 56.7))
        if let size = (attributes[NSAttributedString.DocumentAttributeKey.paperSize.rawValue] as? NSValue)?.sizeValue {
            content.isLandscape = size.width > size.height
        }
        return content
    }

    /// Apples Leser für ODT kennt Überschriften nur als großen Text. Ihre Ebenen stehen in der Datei, der Reihe nach.
    private static func withHeadings(_ text: NSAttributedString, from root: OfficeElement) -> NSAttributedString {
        var headings: [(text: String, level: Int)] = []
        func collect(_ element: OfficeElement) {
            if element.localName == "h" {
                headings.append((letters(element.text), Int(element.number("outline-level") ?? 1)))
            } else {
                element.elements.forEach(collect)
            }
        }
        collect(root)
        let result = NSMutableAttributedString(attributedString: text)
        var position = 0
        for heading in headings where !heading.text.isEmpty {
            var next = position
            while next < result.length {
                let range = (result.string as NSString).paragraphRange(for: NSRange(location: next, length: 0))
                next = NSMaxRange(range)
                guard letters((result.string as NSString).substring(with: range)) == heading.text else { continue }
                let old = result.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
                let style = (old ?? .default).mutableCopy() as! NSMutableParagraphStyle
                style.headerLevel = min(max(heading.level, 1), 6)
                result.addAttribute(.paragraphStyle, value: style, range: range)
                position = next
                break
            }
        }
        return result
    }

    private static func letters(_ string: String) -> String { string.filter { !$0.isWhitespace } }

    // MARK: HTML

    /// Nur eingebettete Bilder und Formate; nichts wird nachgeladen, kein Skript läuft.
    private static let policy = "<!DOCTYPE html><meta http-equiv=\"Content-Security-Policy\" "
        + "content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'\">"
    /// Ohne eigene Basis setzt WebKit den Pfad der Datei vor jeden relativen Link.
    private static let base = "conv-relative:///"

    /// WebKit arbeitet nur im Hauptthread.
    @MainActor
    private static func html(_ data: Data) throws -> DocumentContent {
        let source = withoutForeignImages(try htmlText(data))
        guard let text = try? NSMutableAttributedString(data: Data((policy + source).utf8), options: [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue,
            .baseURL: URL(string: base)!,
        ], documentAttributes: nil) else { throw ConversionError.unreadableSource }
        let all = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.link, in: all) { value, range, _ in
            guard let link = (value as? URL)?.absoluteString ?? value as? String, link.hasPrefix(base) else { return }
            text.addAttribute(.link, value: String(link.dropFirst(base.count)), range: range)
        }
        // WebKit misst Text etwas schmaler als der Textsatz; ohne Zugabe bräche ein Wort in seiner Zelle um.
        var widened = Set<ObjectIdentifier>()
        text.enumerateAttribute(.paragraphStyle, in: all) { value, _, _ in
            for case let block as NSTextTableBlock in (value as? NSParagraphStyle)?.textBlocks ?? []
            where block.contentWidthValueType == .absoluteValueType && block.contentWidth > 0
                && widened.insert(ObjectIdentifier(block)).inserted {
                block.setContentWidth(block.contentWidth + 1, type: .absoluteValueType)
            }
        }
        text.enumerateAttribute(.attachment, in: all, options: .reverse) { value, range, _ in
            if let attachment = value as? NSTextAttachment, EmbeddedImage(attachment) == nil { text.deleteCharacters(in: range) }
        }
        return DocumentContent(text: ListMarkers.normalized(text))
    }

    /// Bilder im Netz oder in Nachbardateien darf die App nicht laden; WebKit zeigte dafür ein Fragezeichen.
    /// An ihre Stelle tritt der Ersatztext, falls es einen gibt.
    private static func withoutForeignImages(_ html: String) -> String {
        let tag = #/<img\b(?:[^>"']|"[^"]*"|'[^']*')*>/#.ignoresCase()
        let embedded = #/\ssrc\s*=\s*["']?\s*data:/#.ignoresCase()
        let alternative = #/\salt\s*=\s*(?:"([^"]*)"|'([^']*)')/#.ignoresCase()
        return html.replacing(tag) { match -> String in
            if match.output.contains(embedded) { return String(match.output) }
            guard let found = match.output.firstMatch(of: alternative) else { return "" }
            return String(found.output.1 ?? found.output.2 ?? "")
        }
    }

    private static func htmlText(_ data: Data) throws -> String {
        let start = String(decoding: data.prefix(2048), as: UTF8.self)
        let hasMark = data.starts(with: [0xEF, 0xBB, 0xBF]) || data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        if !hasMark, let match = start.range(of: "charset\\s*=\\s*[\"']?[A-Za-z0-9_:-]+", options: [.regularExpression, .caseInsensitive]) {
            let name = start[match].split(separator: "=").last!.trimmingCharacters(in: CharacterSet(charactersIn: " \"'\n\r\t"))
            // Laut Standard meint ISO-8859-1 im Web immer Windows-1252.
            let known = ["iso-8859-1", "us-ascii", "ascii", "latin1"].contains(name.lowercased()) ? "windows-1252" : name
            let encoding = CFStringConvertIANACharSetNameToEncoding(known as CFString)
            if encoding != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))),
               !text.utf8.contains(0) { return text }
        }
        return try TextDecoding.string(from: data)
    }
}
