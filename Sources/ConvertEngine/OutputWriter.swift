import Darwin
import Foundation

/// Die einzige Stelle, die Dateien beim Nutzer anlegt. Sie erzeugt nur neue Dateien: Das Anlegen selbst schlägt fehl,
/// wenn der Name vergeben ist. Eine Prüfung vorab allein ließe eine Lücke.
public enum OutputWriter {
    private static let maxNumber = 9_999

    /// Kopiert `file` nach `destination`, bei Namenskonflikt nach `name-1`, `name-2` … Gibt den Pfad zurück.
    public static func save(_ file: URL, to destination: URL) throws -> URL {
        for number in 0...maxNumber {
            let candidate = OutputNaming.numbered(destination, number)
            do {
                try copy(file, toNewFile: candidate)
                return candidate
            } catch let error as POSIXError where error.code == .EEXIST {
                continue
            }
        }
        throw ConversionError.noFreeName
    }

    /// Wirft `POSIXError(.EEXIST)`, wenn es am Ziel schon etwas gibt.
    public static func copy(_ file: URL, toNewFile destination: URL) throws {
        // `clonefile` folgt am Ziel einem Link ins Leere und legte die Datei dann an anderer Stelle an.
        var info = stat()
        if lstat(destination.path, &info) == 0 { throw POSIXError(.EEXIST) }
        // Auf demselben APFS-Volume sofort fertig und ohne zusätzlichen Platz; legt die Datei ganz oder gar nicht an.
        if clonefile(file.path, destination.path, 0) == 0 { return }
        if errno == EEXIST { throw POSIXError(.EEXIST) }
        try copyContents(of: file, toNewFile: destination)
    }

    /// Weg für andere Laufwerke und Dateisysteme ohne `clonefile`.
    static func copyContents(of file: URL, toNewFile destination: URL) throws {
        let input = open(file.path, O_RDONLY)
        guard input >= 0 else { throw lastError() }
        defer { close(input) }
        let output = open(destination.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard output >= 0 else { throw lastError() }
        let failure = fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 ? nil : lastError()
        close(output)
        if let failure {
            // Sicher zu löschen: O_EXCL garantiert, dass diese Datei gerade hier entstanden ist.
            unlink(destination.path)
            throw failure
        }
    }

    private static func lastError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
