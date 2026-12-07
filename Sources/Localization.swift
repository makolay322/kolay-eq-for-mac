import Foundation

/// Two languages, picked at call time. "system" follows the Mac's preferred language.
func L(_ en: String, _ tr: String) -> String {
    switch UserDefaults.standard.string(forKey: "language") {
    case "en": return en
    case "tr": return tr
    default: return Locale.preferredLanguages.first?.hasPrefix("tr") == true ? tr : en
    }
}
