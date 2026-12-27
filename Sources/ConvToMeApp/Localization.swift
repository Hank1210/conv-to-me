import Foundation

/// Text in der Sprache des Systems: Deutsch, sonst Englisch. Gleiche Schreibweise wie `loc` in DocKit.
func loc(_ de: String, _ en: String) -> String {
    isGerman ? de : en
}

private let isGerman = (Locale.preferredLanguages.first ?? "").lowercased().hasPrefix("de")
