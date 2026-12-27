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

    /// Zielformate für einen Batch: Jede Datei lässt sich so umwandeln oder liegt schon in dem Format vor.
    public func outputs(forAll inputs: [UTType]) -> [OutputFormat] {
        let types = Set(inputs)
        var all: [OutputFormat] = [], seen = Set<UTType>()
        for input in inputs where seen.insert(input).inserted {
            let formats = outputs(for: input)
            for (index, format) in formats.enumerated() where !all.contains(format) {
                // Vor dem nächsten schon bekannten Format einreihen, damit die gewohnte Reihenfolge bleibt.
                let position = formats[(index + 1)...].lazy.compactMap(all.firstIndex).first ?? all.endIndex
                all.insert(format, at: position)
            }
        }
        return all.filter { format in
            types.allSatisfy { outputs(for: $0).contains(format) || isAlready($0, in: format) }
        }
    }

    /// `true`, wenn es nichts umzuwandeln gibt, etwa bei JPG → JPG. Bei Text sagt der Typ nichts über die Kodierung.
    public func isAlready(_ input: UTType, in format: OutputFormat) -> Bool {
        format.category != .text && input.conforms(to: format.type) && converter(for: input, to: format) == nil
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
