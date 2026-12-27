/// Optionen aller Kategorien. Jeder Converter liest nur, was ihn betrifft.
public struct ConversionOptions: Equatable, Codable, Sendable {
    public enum VideoResolution: String, Codable, CaseIterable, Sendable { case original, p1080, p720 }
    public enum PageSize: String, Codable, CaseIterable, Sendable { case a4, letter }
    public enum LineEnding: String, Codable, CaseIterable, Sendable { case keep, lf, crlf }

    /// 0 … 1, wirkt nur bei verlustbehafteten Bildformaten.
    public var imageQuality = 0.85
    public var removesMetadata = true
    public var convertsToSRGB = true
    public var videoResolution = VideoResolution.original
    /// Aufnahmeort, Gerät und Titel. Das Aufnahmedatum bleibt.
    public var removesVideoMetadata = true
    /// In kbit/s: 128, 192 oder 256.
    public var aacBitrate = 192
    public var pageSize = PageSize.a4
    public var firstRowIsHeader = true
    public var lineEnding = LineEnding.keep
    /// CSV so, dass ein deutsches Excel es beim Doppelklick richtig öffnet: Semikolon, Dezimalkomma, UTF-8 mit Kennung.
    public var csvForExcel = false
    /// Markdown → HTML mit eingebautem Stylesheet.
    public var htmlHasStyle = true

    public init() {}
}

public extension ConversionOptions {
    /// Fehlt ein Wert oder ist er unbekannt, gilt der Standard. So überstehen gemerkte Einstellungen neue Optionen.
    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let stored = try? values.decode(T.self, forKey: key) { value = stored }
        }
        read(.imageQuality, &imageQuality)
        read(.removesMetadata, &removesMetadata)
        read(.convertsToSRGB, &convertsToSRGB)
        read(.videoResolution, &videoResolution)
        read(.removesVideoMetadata, &removesVideoMetadata)
        read(.aacBitrate, &aacBitrate)
        read(.pageSize, &pageSize)
        read(.firstRowIsHeader, &firstRowIsHeader)
        read(.lineEnding, &lineEnding)
        read(.csvForExcel, &csvForExcel)
        read(.htmlHasStyle, &htmlHasStyle)
    }
}
