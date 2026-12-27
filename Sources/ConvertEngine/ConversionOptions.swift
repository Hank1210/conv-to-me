/// Optionen aller Kategorien. Jeder Converter liest nur, was ihn betrifft.
public struct ConversionOptions: Equatable, Codable, Sendable {
    public enum VideoResolution: String, Codable, CaseIterable, Sendable { case original, p1080, p720 }
    public enum PageSize: String, Codable, CaseIterable, Sendable { case a4, letter }
    public enum LineEnding: String, Codable, CaseIterable, Sendable { case lf, crlf }

    /// 0 … 1, wirkt nur bei verlustbehafteten Bildformaten.
    public var imageQuality = 0.85
    public var removesMetadata = true
    public var convertsToSRGB = true
    public var videoResolution = VideoResolution.original
    /// In kbit/s: 128, 192 oder 256.
    public var aacBitrate = 192
    public var pageSize = PageSize.a4
    public var firstRowIsHeader = true
    public var lineEnding = LineEnding.lf

    public init() {}
}
