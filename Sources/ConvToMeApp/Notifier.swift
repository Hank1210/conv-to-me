import AppKit
import UserNotifications

/// Meldet das Ergebnis eines Finder-Dienstes: Fertiges als Mitteilung, Probleme als Dialog. Ein Dialog lässt sich nicht
/// übersehen, auch wenn Mitteilungen ausgeschaltet sind.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private nonisolated static let pathsKey = "paths"
    /// Nach dem Klick auf eine Mitteilung, die die App eigens gestartet hat.
    private let answered: () -> Void

    init(answered: @escaping () -> Void) {
        self.answered = answered
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func report(_ outcome: FinderServices.Outcome, notifies: Bool) async {
        if !outcome.saved.isEmpty, notifies { await post(outcome.saved) }
        if let problem = outcome.problem {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = AppIdentity.name
            alert.informativeText = problem
            alert.runModal()
        }
    }

    private func post(_ saved: [URL]) async {
        // Beim ersten Mal erscheint die Frage nach der Erlaubnis. Ohne Zeitlimit: Beendet sich die App vor der Antwort,
        // wertet macOS das als dauerhafte Ablehnung.
        guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = loc("Umwandlung fertig", "Conversion finished")
        content.body = saved.count == 1 ? saved[0].lastPathComponent
            : loc("\(saved.count) Dateien gespeichert", "\(saved.count) files saved")
        content.userInfo = [Self.pathsKey: saved.prefix(100).map(\.path)]
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    /// Ein Klick zeigt die Dateien im Finder.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let paths = response.notification.request.content.userInfo[Self.pathsKey] as? [String] ?? []
        await MainActor.run {
            if !paths.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) }) }
            answered()
        }
    }
}
