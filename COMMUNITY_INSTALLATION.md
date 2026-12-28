# Conv to me Community installieren

[English version](COMMUNITY_INSTALLATION_EN.md)

Conv to me ist kostenlos und erscheint nur als Community-Ausgabe. Sie ist ad hoc signiert und nicht von Apple
notarisiert. macOS zeigt deshalb beim ersten Start eine Sicherheitswarnung.

Voraussetzung: ein Mac mit Apple Silicon und macOS 14 oder neuer. Intel-Macs werden nicht unterstützt.

## Download prüfen

1. Laden Sie aus demselben [GitHub Release](https://github.com/Hank1210/conv-to-me/releases) die ZIP-Datei
   `Conv-to-me-<Version>-Community-macOS.zip` und die gleichnamige `.sha256`-Datei.
2. Öffnen Sie das Terminal, wechseln Sie in den Download-Ordner und prüfen Sie das Archiv, zum Beispiel für 1.1.0:

   ```sh
   cd ~/Downloads
   shasum -a 256 -c Conv-to-me-1.1.0-Community-macOS.zip.sha256
   ```

3. Das Terminal muss `OK` melden. Installieren Sie die App nicht, wenn die Prüfung fehlschlägt.

## Installieren

1. Entpacken Sie die ZIP-Datei.
2. Ziehen Sie „Conv to me“ in den Ordner „Programme“.
3. Öffnen Sie die App mit einem Doppelklick. macOS blockiert sie beim ersten Mal; der nächste Abschnitt hilft weiter.

## Wenn macOS die App nicht öffnet

Beim ersten Öffnen erscheint meist diese Meldung:

> Apple konnte nicht überprüfen, ob „Conv to me“ frei von Schadsoftware ist, die deinen Mac beschädigen oder deine
> Privatsphäre verletzen kann.

Das bedeutet nicht, dass Schadsoftware gefunden wurde. Apple hat die App nur nicht geprüft, weil sie nicht notarisiert
ist. So öffnen Sie sie trotzdem:

1. Klicken Sie in der Meldung auf „Fertig“, nicht auf „In den Papierkorb legen“.
2. Öffnen Sie „Systemeinstellungen → Datenschutz & Sicherheit“ und scrollen Sie nach unten zu „Sicherheit“.
3. Klicken Sie neben dem Hinweis zu „Conv to me“ auf „Dennoch öffnen“ und bestätigen Sie mit Ihrem Passwort oder Touch ID.
4. Falls die Meldung noch einmal erscheint, klicken Sie dort auf „Dennoch öffnen“.

Unter macOS 14 geht es auch kürzer: Klicken Sie in „Programme“ mit der rechten Maustaste auf „Conv to me“, wählen Sie
„Öffnen“ und bestätigen Sie erneut mit „Öffnen“.

Geben Sie die App nur frei, wenn Sie sie von der GitHub-Seite des Projekts geladen haben und die Prüfsumme stimmt.

## Erster Start

Die App braucht keine Einrichtung und kein Konto. Ziehen Sie eine Datei ins Fenster, wählen Sie das
Format und klicken Sie auf „Umwandeln“.

Die Kopie entsteht neben dem Original. Ist der Name dort schon vergeben, fragt die App einmal nach dem Ordner, weil
macOS weitere Namen nur mit Ihrer Freigabe zulässt. Wählen Sie den vorgeschlagenen Ordner und klicken Sie auf
„Freigeben“. Die App merkt sich das.

Nach dem ersten Start finden Sie im Finder mit der rechten Maustaste Einträge wie „In JPG umwandeln“ und „Mit Conv to me
umwandeln …“, je nach macOS direkt im Menü oder unter „Dienste“. Fehlen sie, schalten Sie sie unter
„Systemeinstellungen → Tastatur → Tastaturkurzbefehle → Dienste“ ein.

Bei der ersten Umwandlung aus dem Finder fragt macOS, ob Conv to me Mitteilungen senden darf. Mit Ihrer Erlaubnis meldet
die App, wenn die Kopien fertig sind.

## Aktualisieren

Es gibt keine automatische Aktualisierung. Neue Versionen erscheinen auf GitHub Releases.

1. Beenden Sie Conv to me mit ⌘Q.
2. Prüfen und entpacken Sie die neue Version wie oben beschrieben.
3. Ziehen Sie „Conv to me“ in „Programme“ und ersetzen Sie die alte App.
4. macOS kann die Freigabe aus „Wenn macOS die App nicht öffnet“ erneut verlangen, weil jede Community-Ausgabe neu signiert ist. Aus
   demselben Grund fragt die App eventuell noch einmal nach Ihren Ordnern, und die Liste „Zuletzt verwendet“ kann
   leer sein.

## Entfernen

1. Beenden Sie Conv to me und ziehen Sie die App aus „Programme“ in den Papierkorb.
2. Wenn Sie auch die Daten der App entfernen möchten, löschen Sie im Finder diesen Ordner:
   `~/Library/Containers/io.github.convtome.app` (der Finder zeigt ihn eventuell als „Conv to me“ an).

Ihre Dateien bleiben unberührt.

## Selbst bauen

Statt die Community-Ausgabe zu laden, können Sie die App selbst aus dem Quellcode bauen. Die Anleitung steht im
[README](README.md#building-from-source).
