import ConvertEngine
import SwiftUI

/// Feste Kennungen der App. Der Bundle-Identifier steht in Support/ConvToMe-Info.plist.
enum AppIdentity {
    static let name = "Conv to me"
    /// Alle verfügbaren Backends; neue werden nur hier eingetragen.
    static let registry = ConverterRegistry()
}

@main
struct ConvToMeApp: App {
    var body: some Scene {
        Window(AppIdentity.name, id: "main") {
            ContentView()
        }
        .defaultSize(width: 520, height: 360)
    }
}

/// Platzhalter, bis die Oberfläche mit dem ersten Converter entsteht.
private struct ContentView: View {
    var body: some View {
        ContentUnavailableView(
            AppIdentity.name, systemImage: "arrow.triangle.2.circlepath",
            description: Text(loc("Grundgerüst, noch ohne Umwandlungen.", "Basic structure, no conversions yet.")))
            .frame(minWidth: 420, minHeight: 280)
    }
}
