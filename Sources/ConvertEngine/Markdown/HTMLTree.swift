import Foundation
import libxml2

/// Ein Knoten aus einer HTML-Datei.
enum HTMLNode {
    case element(HTMLElement)
    case text(String)
}

struct HTMLElement {
    /// Klein geschrieben.
    let name: String
    let attributes: [String: String]
    let children: [HTMLNode]

    /// Der gesamte Text, ohne Zusammenfassen von Leerraum. `<br>` wird zum Zeilenende.
    var text: String {
        children.map { child in
            switch child {
            case .text(let text): text
            case .element(let element): element.name == "br" ? "\n" : element.text
            }
        }.joined()
    }
}

/// Liest auch unsauberes HTML mit `libxml2` aus dem System. `XMLDocument` mit `tidyHTML` verschluckt Umlaute und
/// verändert Leerraum.
enum HTMLTree {
    static func parse(_ html: String) throws -> [HTMLNode] {
        // Eingebettete Bilder können größer sein, als der Leser es für ein Attribut erlaubt.
        let (html, dataURLs) = extractingDataURLs(html.replacingOccurrences(of: "\0", with: "\u{FFFD}"))
        let bytes = Array(html.utf8)
        guard bytes.contains(where: { $0 > 0x20 }) else { return [] }
        guard let size = Int32(exactly: bytes.count) else { throw ConversionError.unreadableSource }
        // NONET: Der Leser lädt nie etwas nach.
        let options = HTML_PARSE_RECOVER.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
            | HTML_PARSE_NONET.rawValue
        let document = bytes.withUnsafeBytes {
            htmlReadMemory($0.bindMemory(to: CChar.self).baseAddress, size, nil, "UTF-8", Int32(options))
        }
        guard let document else { throw ConversionError.unreadableSource }
        defer { xmlFreeDoc(document) }

        func nodes(_ first: xmlNodePtr?) -> [HTMLNode] {
            var result: [HTMLNode] = [], next = first
            while let node = next {
                next = node.pointee.next
                switch node.pointee.type {
                case XML_ELEMENT_NODE:
                    var attributes: [String: String] = [:], attribute = node.pointee.properties
                    while let current = attribute {
                        attribute = current.pointee.next
                        var value = "", part = current.pointee.children
                        while let node = part {
                            if let content = node.pointee.content { value += String(cString: content) }
                            part = node.pointee.next
                        }
                        attributes[String(cString: current.pointee.name).lowercased()] = restored(value)
                    }
                    result.append(.element(HTMLElement(name: String(cString: node.pointee.name).lowercased(),
                                                       attributes: attributes, children: nodes(node.pointee.children))))
                case XML_TEXT_NODE, XML_CDATA_SECTION_NODE:
                    if let content = node.pointee.content { result.append(.text(restored(String(cString: content)))) }
                case XML_ENTITY_REF_NODE:
                    if let name = node.pointee.name { result.append(.text("&\(String(cString: name));")) }
                default: break
                }
            }
            return result
        }
        func restored(_ string: String) -> String {
            guard !dataURLs.isEmpty, string.contains(marker) else { return string }
            var result = string
            for (index, url) in dataURLs.enumerated().reversed() {
                result = result.replacingOccurrences(of: "\(marker)\(index);", with: url)
            }
            return result
        }
        return nodes(xmlDocGetRootElement(document))
    }

    private static let marker = "conv-data-url:"
    private static let dataURL = try! NSRegularExpression(pattern: "data:[a-z]+/[^\"'\\s<>)]{100,}", options: .caseInsensitive)

    private static func extractingDataURLs(_ html: String) -> (String, [String]) {
        guard html.range(of: "data:", options: .caseInsensitive) != nil else { return (html, []) }
        let source = html as NSString
        var result = "", urls: [String] = [], position = 0
        dataURL.enumerateMatches(in: html, range: NSRange(location: 0, length: source.length)) { match, _, _ in
            guard let range = match?.range else { return }
            result += source.substring(with: NSRange(location: position, length: range.location - position)) + "\(marker)\(urls.count);"
            urls.append(source.substring(with: range))
            position = NSMaxRange(range)
        }
        return (result + source.substring(from: position), urls)
    }
}
