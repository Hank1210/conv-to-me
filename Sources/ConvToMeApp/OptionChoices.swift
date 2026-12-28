import ConvertEngine
import SwiftUI

// Einträge der Auswahlmenüs, gemeinsam für Einstellungen, bisherige Oberfläche und Inspektor.

struct ResolutionChoices: View {
    var body: some View {
        Text(loc("Wie Original", "Same as original")).tag(ConversionOptions.VideoResolution.original)
        Text(loc("Höchstens 1080p", "Up to 1080p")).tag(ConversionOptions.VideoResolution.p1080)
        Text(loc("Höchstens 720p", "Up to 720p")).tag(ConversionOptions.VideoResolution.p720)
    }
}

struct BitrateChoices: View {
    var body: some View {
        ForEach([128, 192, 256], id: \.self) { Text(verbatim: "\($0) kbit/s").tag($0) }
    }
}

struct PageSizeChoices: View {
    var body: some View {
        Text(verbatim: "A4").tag(ConversionOptions.PageSize.a4)
        Text(verbatim: "US Letter").tag(ConversionOptions.PageSize.letter)
    }
}

struct LineEndingChoices: View {
    var body: some View {
        Text(loc("Unverändert", "Unchanged")).tag(ConversionOptions.LineEnding.keep)
        Text(verbatim: "LF (Mac, Linux)").tag(ConversionOptions.LineEnding.lf)
        Text(verbatim: "CRLF (Windows)").tag(ConversionOptions.LineEnding.crlf)
    }
}

struct LocationChoices: View {
    var body: some View {
        Text(loc("Neben dem Original", "Next to the original")).tag(SaveLocation.besideOriginal)
        Text(loc("In einem festen Ordner", "In a fixed folder")).tag(SaveLocation.fixedFolder)
    }
}
