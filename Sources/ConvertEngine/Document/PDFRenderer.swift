import AppKit

/// Setzt Text auf Seiten und zeichnet ihn als PDF mit auswählbarem Text und klickbaren Links.
struct PDFRenderer {
    private struct Page {
        let container: NSTextContainer
        let top: CGFloat
        let header: NSAttributedString?, footer: NSAttributedString?
    }

    static func write(_ content: DocumentContent, pageSize: ConversionOptions.PageSize, to url: URL,
                      progress: (Double) -> Void) throws {
        let size = content.pageSize(pageSize), margins = content.margins
        let width = size.width - margins.left - margins.right
        let text = NSMutableAttributedString(attributedString: content.text)
        if text.length == 0 { text.append(NSAttributedString(string: "\n")) }
        let largest = CGSize(width: width, height: size.height - margins.top - margins.bottom - 40)
        fitImages(in: text, to: largest)
        fitFonts(in: text, to: largest.height * 0.6)

        // Apples Textsatz schneidet Tabellenzeilen ab, die höher als eine Seite sind. Solche Zeilen werden geteilt,
        // bis alles passt; hilft das nicht, verliert die Tabelle ihre Spalten, aber nie ihren Text.
        var attempt = 0
        var (storage, layout, pages) = try paginate(text, content, size, width, progress)
        while let clipped = clippedRows(layout, storage, pages) {
            attempt += 1
            TallRows.split(clipped, in: text, height: largest.height, unwrapping: attempt > 3)
            (storage, layout, pages) = try paginate(text, content, size, width, progress)
            if attempt > 8 { throw ConversionError.encodingFailed }
        }

        var box = CGRect(origin: .zero, size: size)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw ConversionError.encodingFailed }
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            context.beginPDFPage(nil)
            let origin = CGPoint(x: margins.left, y: page.top)
            draw(in: context, pageHeight: size.height) {
                let glyphs = layout.glyphRange(for: page.container)
                layout.drawBackground(forGlyphRange: glyphs, at: origin)
                layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
                if let header = page.header {
                    let text = numbered(header, page: index + 1, of: pages.count)
                    text.draw(with: CGRect(x: margins.left, y: content.headerDistance, width: width, height: page.top),
                              options: [.usesLineFragmentOrigin, .usesFontLeading])
                }
                if let footer = page.footer {
                    let text = numbered(footer, page: index + 1, of: pages.count), height = height(of: text, width: width)
                    text.draw(with: CGRect(x: margins.left, y: size.height - content.footerDistance - height, width: width, height: height),
                              options: [.usesLineFragmentOrigin, .usesFontLeading])
                }
            }
            addLinks(layout, storage, page.container, origin, size.height, context)
            context.endPDFPage()
            progress(0.5 + 0.5 * Double(index + 1) / Double(pages.count))
        }
        context.closePDF()
    }

    private static func paginate(_ text: NSAttributedString, _ content: DocumentContent, _ size: CGSize, _ width: CGFloat,
                                 _ progress: (Double) -> Void) throws -> (NSTextStorage, NSLayoutManager, [Page]) {
        let storage = NSTextStorage(attributedString: text), layout = NSLayoutManager(), margins = content.margins
        layout.usesFontLeading = true
        storage.addLayoutManager(layout)

        var pages: [Page] = [], position = 0
        repeat {
            try Task.checkCancellation()
            let isFirst = pages.isEmpty && content.hasOwnFirstPage
            let header = isFirst ? content.firstHeader : content.header
            let footer = isFirst ? content.firstFooter : content.footer
            // Hohe Kopf- und Fußzeilen, etwa ein Briefkopf, schieben den Text zur Mitte.
            let top = max(margins.top, header.map { content.headerDistance + height(of: $0, width: width) + 6 } ?? 0)
            let bottom = max(margins.bottom, footer.map { content.footerDistance + height(of: $0, width: width) + 6 } ?? 0)
            let container = NSTextContainer(size: CGSize(width: width, height: max(size.height - top - bottom, 100)))
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            pages.append(Page(container: container, top: top, header: header, footer: footer))
            let end = NSMaxRange(layout.glyphRange(for: container))
            // Passt etwas auf keine Seite, ginge es sonst endlos weiter.
            guard end > position || pages.count == 1 else { throw ConversionError.encodingFailed }
            position = end
            progress(0.5 * Double(position) / Double(max(layout.numberOfGlyphs, 1)))
        } while position < layout.numberOfGlyphs
        return (storage, layout, pages)
    }

    /// Tabellenzeilen, deren Text unter den Seitenrand reicht, mit der Breite ihrer Zellen.
    private static func clippedRows(_ layout: NSLayoutManager, _ storage: NSTextStorage, _ pages: [Page]) -> [TallRows.Row]? {
        var rows: [TallRows.Row] = []
        for page in pages {
            let characters = layout.characterRange(forGlyphRange: layout.glyphRange(for: page.container), actualGlyphRange: nil)
            storage.enumerateAttribute(.paragraphStyle, in: characters) { _, range, _ in
                // Der Rahmen kennt die volle Höhe, auch wenn der Text darin schon abgeschnitten ist.
                guard let block = TallRows.block(storage, at: range.location),
                      layout.boundsRect(for: block, at: layout.glyphIndexForCharacter(at: range.location), effectiveRange: nil).maxY
                        > page.container.size.height + 1,
                      !rows.contains(where: { $0.table === block.table && $0.index == block.startingRow }) else { return }
                rows.append(TallRows.Row(table: block.table, index: block.startingRow))
            }
        }
        guard !rows.isEmpty else { return nil }
        storage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: storage.length)) { _, range, _ in
            guard let block = TallRows.block(storage, at: range.location),
                  let row = rows.firstIndex(where: { $0.table === block.table && $0.index == block.startingRow }) else { return }
            let width = layout.layoutRect(for: block, at: layout.glyphIndexForCharacter(at: range.location), effectiveRange: nil).width
            rows[row].widths[block.startingColumn] = max(rows[row].widths[block.startingColumn] ?? 0, width)
        }
        return rows
    }

    private static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: CGSize(width: width, height: 10_000),
                               options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }

    /// Von oben nach unten und immer hell, auch wenn die App gerade dunkel ist.
    private static func draw(in context: CGContext, pageHeight: CGFloat, _ body: () -> Void) {
        context.saveGState()
        context.translateBy(x: 0, y: pageHeight)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        if let light = NSAppearance(named: .aqua) { light.performAsCurrentDrawingAppearance(body) } else { body() }
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    private static func numbered(_ text: NSAttributedString, page: Int, of count: Int) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        result.enumerateAttribute(.pageField, in: NSRange(location: 0, length: result.length), options: .reverse) { field, range, _ in
            guard let field = field as? String else { return }
            result.replaceCharacters(in: range, with: "\(field == "PAGE" ? page : count)")
        }
        return result
    }

    private static func fitImages(in text: NSMutableAttributedString, to size: CGSize) {
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: .reverse) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            guard let image = EmbeddedImage(attachment) else { return text.deleteCharacters(in: range) }
            let scale = min(1, size.width / image.size.width, size.height / image.size.height)
            let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            if let new = EmbeddedImage.attachment(image.data, size: fitted) { text.addAttribute(.attachment, value: new, range: range) }
        }
    }

    /// Vorlagen enthalten Zierzeichen in Übergröße, die auf keine Seite passen.
    private static func fitFonts(in text: NSMutableAttributedString, to size: CGFloat) {
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? NSFont, font.pointSize > size else { return }
            text.addAttribute(.font, value: NSFont(descriptor: font.fontDescriptor, size: size) ?? font, range: range)
        }
    }

    private static func addLinks(_ layout: NSLayoutManager, _ storage: NSTextStorage, _ container: NSTextContainer,
                                 _ origin: CGPoint, _ pageHeight: CGFloat, _ context: CGContext) {
        let characters = layout.characterRange(forGlyphRange: layout.glyphRange(for: container), actualGlyphRange: nil)
        storage.enumerateAttribute(.link, in: characters) { value, range, _ in
            // Verweise ohne Adresse, etwa auf Nachbardateien, führen aus einem PDF ins Leere.
            guard let link = (value as? URL)?.absoluteString ?? value as? String, let url = URL(string: link),
                  ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                           in: container) { rect, _ in
                context.setURL(url as CFURL, for: CGRect(x: rect.minX + origin.x, y: pageHeight - rect.maxY - origin.y,
                                                         width: rect.width, height: rect.height))
            }
        }
    }
}
