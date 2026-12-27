import ConvertEngine
import Foundation

/// Apples Weg für Nachbardateien ohne Ordnerfreigabe („related items“): Wer `foto.heic` lesen darf, darf daneben
/// `foto.jpg` anlegen, aber nicht `foto-1.jpg`. Die Endung muss in der Info.plist mit `NSIsRelatedItemType` stehen.
final class RelatedItem: NSObject, NSFilePresenter {
    let primaryPresentedItemURL: URL?
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()

    private init(source: URL, destination: URL) {
        primaryPresentedItemURL = source
        presentedItemURL = destination
    }

    /// `true`, wenn der Weg für dieses Ziel überhaupt infrage kommt.
    static func isPossible(source: URL, destination: URL) -> Bool {
        source.deletingPathExtension() == destination.deletingPathExtension()
            && !source.pathExtension.isEmpty
            && source.pathExtension.lowercased() != destination.pathExtension.lowercased()
    }

    /// Legt `destination` als neue Datei an. `false`, wenn der Name vergeben ist oder die Sandbox es nicht zulässt.
    static func save(_ file: URL, to destination: URL, source: URL) throws -> Bool {
        let item = RelatedItem(source: source, destination: destination)
        NSFileCoordinator.addFilePresenter(item)
        defer { NSFileCoordinator.removeFilePresenter(item) }
        var coordination: NSError?
        var result = Result<Void, Error>.success(())
        NSFileCoordinator(filePresenter: item).coordinate(writingItemAt: destination, options: [],
                                                         error: &coordination) { url in
            result = Result { try OutputWriter.copy(file, toNewFile: url) }
        }
        if coordination != nil { return false }
        do {
            try result.get()
            return true
        } catch let error as POSIXError where [.EEXIST, .EPERM, .EACCES].contains(error.code) {
            return false
        }
    }
}
