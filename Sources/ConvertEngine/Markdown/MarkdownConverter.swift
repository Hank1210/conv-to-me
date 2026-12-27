import AppKit
import UniformTypeIdentifiers

extension UTType {
    static let markdown = OutputFormat.markdown.type
}

/// Markdown in beide Richtungen.
public struct MarkdownConverter: Converter {
    public let supportedInputs: [UTType] = [.markdown, .docx, .rtf, .html, .odt, .plainText]

    public init() {}

    public func outputs(for input: UTType) -> [OutputFormat] {
        if input == .markdown { return [.pdf, .docx, .rtf, .html, .txt] }
        return supportedInputs.contains(input) ? [.markdown] : []
    }

    public func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL {
        let data = try Data(contentsOf: job.source)
        guard job.inputType == .markdown else {
            guard job.format == .markdown else {
                throw ConversionError.unsupported(input: job.inputType.identifier, format: job.format.id)
            }
            let text = try await markdown(from: data, type: job.inputType, progress)
            try Task.checkCancellation()
            try Data(text.utf8).write(to: job.destination)
            progress(1)
            return job.destination
        }

        let source = try TextDecoding.string(from: data)
        if job.format == .html {
            let title = job.source.deletingPathExtension().lastPathComponent
            let page = MarkdownRenderer.page(source, title: title, hasStyle: job.options.htmlHasStyle)
            try Task.checkCancellation()
            try Data(page.utf8).write(to: job.destination)
            progress(1)
            return job.destination
        }
        let content = try DocumentBuilder.content(MarkupBlock.blocks(of: HTMLTree.parse(MarkdownRenderer.html(source))))
        progress(0.3)
        return try DocumentOutput.write(content, for: job, progress: progress)
    }

    private func markdown(from data: Data, type: UTType, _ progress: ProgressHandler) async throws -> String {
        let html: String
        switch type {
        // Text ist schon gültiges Markdown und bleibt, wie er ist.
        case .plainText: return try TextDecoding.string(from: data)
        case .html: html = try DocumentLoader.htmlText(data)
        default:
            let content = try await DocumentLoader.load(data, type: type)
            progress(0.4)
            try Task.checkCancellation()
            html = HTMLWriter.html(Self.withHeadings(content.text), title: "")
        }
        progress(0.6)
        return try MarkdownWriter.markdown(MarkupBlock.blocks(of: HTMLTree.parse(html)))
    }

    /// Ohne echte Überschriften entscheidet die Schriftgröße: Kurze Absätze, die durchgehend größer sind als der
    /// Fließtext, werden zu H1 bis H3.
    private static func withHeadings(_ text: NSAttributedString) -> NSAttributedString {
        let body = HTMLWriter.dominantFont(text).pointSize
        var found: [(range: NSRange, size: CGFloat)] = [], position = 0
        while position < text.length {
            let range = (text.string as NSString).paragraphRange(for: NSRange(location: position, length: 0))
            position = NSMaxRange(range)
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle ?? .default
            if style.headerLevel > 0 { return text }
            let line = (text.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.count <= 200, style.textLists.isEmpty,
                  !style.textBlocks.contains(where: { $0 is NSTextTableBlock }) else { continue }
            var smallest = CGFloat.infinity, largest: CGFloat = 0
            text.enumerateAttributes(in: NSRange(location: range.location, length: range.length - 1)) { attributes, _, _ in
                if attributes[.superscript] == nil, let font = attributes[.font] as? NSFont {
                    (smallest, largest) = (min(smallest, font.pointSize), max(largest, font.pointSize))
                }
            }
            if smallest.isFinite, smallest >= body * 1.15 { found.append((range, largest)) }
        }
        let sizes = Set(found.map(\.size)).sorted(by: >)
        let result = NSMutableAttributedString(attributedString: text)
        for (range, size) in found {
            let old = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            let style = (old ?? .default).mutableCopy() as! NSMutableParagraphStyle
            style.headerLevel = min(sizes.firstIndex(of: size)! + 1, 3)
            result.addAttribute(.paragraphStyle, value: style, range: range)
        }
        return result
    }
}
