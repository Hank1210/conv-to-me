import Foundation

/// Ein XML-Element aus DOCX oder ODT. Namen stehen ohne Präfix, weil Programme verschiedene verwenden.
/// Eigener Baum statt `XMLDocument`, weil der Texte verwirft, die nur aus Leerzeichen bestehen.
final class OfficeElement {
    let localName: String
    private let attributes: [String: String]
    fileprivate(set) var elements: [OfficeElement] = []
    /// Der gesamte Text darin, auch aus Unterelementen.
    fileprivate(set) var text = ""

    fileprivate init(_ name: String, _ attributes: [String: String]) {
        localName = Self.local(name)
        self.attributes = Dictionary(attributes.map { (Self.local($0), $1) }) { first, _ in first }
    }

    private static func local(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }

    func first(_ name: String) -> OfficeElement? { elements.first { $0.localName == name } }

    func all(_ name: String) -> [OfficeElement] { elements.filter { $0.localName == name } }

    func descendant(_ name: String) -> OfficeElement? {
        for element in elements {
            if element.localName == name { return element }
            if let found = element.descendant(name) { return found }
        }
        return nil
    }

    func value(_ name: String = "val") -> String? { attributes[name] }

    func number(_ name: String = "val") -> CGFloat? {
        value(name).flatMap(Double.init).flatMap { $0.isFinite && abs($0) < 1e9 ? CGFloat($0) : nil }
    }

    /// Schalter wie `<w:b/>`: ohne Wert eingeschaltet.
    var isOn: Bool { !["0", "false", "off", "none"].contains(value() ?? "") }
}

enum OfficeXML {
    static func root(_ data: Data) throws -> OfficeElement {
        // Office-Dateien haben nie eine DTD; sie wäre nur ein Weg, Fremdes nachzuladen oder Speicher zu füllen.
        guard data.range(of: Data("<!DOCTYPE".utf8)) == nil else { throw ConversionError.unreadableSource }
        let builder = Builder(), parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else { throw ConversionError.unreadableSource }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: OfficeElement?
        private var open: [OfficeElement] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String]) {
            let element = OfficeElement(name, attributes)
            if let parent = open.last { parent.elements.append(element) } else { root = element }
            open.append(element)
            // Beim Lesen folgt die Rekursion der Tiefe; echte Dokumente bleiben weit darunter.
            if open.count > 400 { parser.abortParsing() }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let element = open.removeLast()
            open.last?.text += element.text
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { open.last?.text += string }
    }

    static func escaped(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            // Steuerzeichen sind in XML verboten, die Datei ließe sich sonst nicht öffnen.
            case _ where scalar.value < 0x20 && scalar != "\t" && scalar != "\n": break
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
