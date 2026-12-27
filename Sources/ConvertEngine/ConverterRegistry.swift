import UniformTypeIdentifiers

/// Sammelt alle Backends und wählt pro Auftrag das beste.
public struct ConverterRegistry: Sendable {
    private var converters: [any Converter] = []

    public init(_ converters: [any Converter] = []) {
        self.converters = converters
    }

    public mutating func register(_ converter: any Converter) {
        converters.append(converter)
    }

    /// Zielformate für einen Eingangstyp, ohne Doppelte, in der Reihenfolge der Registrierung.
    public func outputs(for input: UTType) -> [OutputFormat] {
        var seen = Set<OutputFormat>()
        return converters.flatMap { Self.outputs(of: $0, for: input) }.filter { seen.insert($0).inserted }
    }

    /// Zielformate, die für alle Eingangstypen gehen (Batch).
    public func outputs(forAll inputs: [UTType]) -> [OutputFormat] {
        guard let first = inputs.first else { return [] }
        return inputs.dropFirst().reduce(outputs(for: first)) { common, input in
            let other = Set(outputs(for: input))
            return common.filter(other.contains)
        }
    }

    /// Bessere Qualität geht vor, bei gleicher Qualität das Systemframework, danach die Reihenfolge der Registrierung.
    public func converter(for input: UTType, to format: OutputFormat) -> (any Converter)? {
        var best: (any Converter)?
        for candidate in converters where Self.outputs(of: candidate, for: input).contains(format) {
            guard let current = best else { best = candidate; continue }
            let (new, old) = (candidate.quality(for: input, to: format), current.quality(for: input, to: format))
            if new > old || (new == old && candidate.kind == .system && current.kind == .optional) {
                best = candidate
            }
        }
        return best
    }

    private static func outputs(of converter: any Converter, for input: UTType) -> [OutputFormat] {
        guard converter.supportedInputs.contains(where: { input.conforms(to: $0) }) else { return [] }
        return converter.outputs(for: input)
    }
}
