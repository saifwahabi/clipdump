import Foundation
import AppKit
import QuartzCore

enum AppLanguage: String, Codable {
    case auto = "auto"
    case english = "en"
    case french = "fr"

    var displayTitle: String {
        switch self {
        case .auto:    return L10n.t("Automatic (macOS)", "Automatique (macOS)")
        case .english: return "English"
        case .french:  return "Français"
        }
    }
}

enum L10n {
    static var current: AppLanguage {
        let choice = CommandSettingsStore.shared.settings.language
        if choice == .auto {
            let pref = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return pref.hasPrefix("fr") ? .french : .english
        }
        return choice
    }

    static var isFrench: Bool { current == .french }

    static func t(_ en: String, _ fr: String) -> String {
        return isFrench ? fr : en
    }
}
