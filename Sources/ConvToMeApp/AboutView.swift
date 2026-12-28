import SwiftUI

/// „Über Conv to me“ mit den Lizenzen der Drittkomponenten.
struct AboutView: View {
    let version: String
    let notices: AttributedString

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: AppIdentity.name).font(.title2).fontWeight(.semibold)
                    Text(loc("Version \(version)", "Version \(version)")).foregroundStyle(.secondary)
                    Text(loc("Wandelt Dateien nur auf deinem Mac um, ohne Internetverbindung.",
                             "Converts files on your Mac only, without an internet connection.")).font(.callout)
                }
            }
            Text(loc("Lizenzen der Drittkomponenten", "Third-party licenses")).font(.headline)
            ScrollView {
                Text(notices).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(.quaternary)
        }
        .padding(24)
        .frame(width: 640, height: 560)
    }
}

/// Bereitet THIRD_PARTY_NOTICES.md zum Lesen auf. Der Wortlaut der Lizenzen bleibt, nur die Auszeichnung verschwindet.
enum Notices {
    /// Aus dem App-Bundle; build-app.sh legt die Datei dort ab.
    static var bundled: String? {
        Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    static func attributed(_ markdown: String) -> AttributedString {
        var result = AttributedString(), isLicense = false
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("```") {
                isLicense.toggle()
                continue
            }
            // Trennzeile der Tabelle.
            if !isLicense, line.hasPrefix("| ---") { continue }
            var text = AttributedString(isLicense ? String(line) : plain(line))
            text[AttributeScopes.SwiftUIAttributes.FontAttribute.self] = isLicense ? .system(size: 10, design: .monospaced)
                : .system(size: 12, weight: line.hasPrefix("#") ? .semibold : .regular)
            result += text + AttributedString("\n")
        }
        return result
    }

    private static func plain(_ line: Substring) -> String {
        if line.hasPrefix("#") { return String(line.drop { $0 == "#" || $0 == " " }) }
        let text = line.replacing(#/\[([^\]]+)\]\(([^)]+)\)/#) { "\($0.output.1) (\($0.output.2))" }
        guard text.hasPrefix("|") else { return String(text) }
        return text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
