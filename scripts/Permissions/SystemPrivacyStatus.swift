import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

// MARK: - 2C. Live macOS Privacy Permission Status Helper

struct SystemPrivacyRow {
    let title: String
    let subtitle: String
    let granted: Bool
    let settingsURL: String
    let symbol: String
}

enum SystemPrivacyStatus {
    static func snapshot() -> [SystemPrivacyRow] {
        let calStatus = EKEventStore.authorizationStatus(for: .event)
        let calOK: Bool
        if #available(macOS 14.0, *) { calOK = (calStatus == .fullAccess) }
        else { calOK = (calStatus == .authorized) }

        let remStatus = EKEventStore.authorizationStatus(for: .reminder)
        let remOK: Bool
        if #available(macOS 14.0, *) { remOK = (remStatus == .fullAccess) }
        else { remOK = (remStatus == .authorized) }

        let contOK = (CNContactStore.authorizationStatus(for: .contacts) == .authorized)
        let chatDB = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path
        let fdaOK = FileManager.default.isReadableFile(atPath: chatDB)

        return [
            SystemPrivacyRow(
                title: L10n.t("Calendars", "Calendriers"),
                subtitle: L10n.t("Required for @@calendar-* commands", "Requis pour @@calendar-*"),
                granted: calOK,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
                symbol: "calendar"
            ),
            SystemPrivacyRow(
                title: L10n.t("Reminders", "Rappels"),
                subtitle: L10n.t("Required for @@reminders-* commands", "Requis pour @@reminders-*"),
                granted: remOK,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders",
                symbol: "checklist"
            ),
            SystemPrivacyRow(
                title: L10n.t("Contacts", "Contacts"),
                subtitle: L10n.t("Name lookup for @@contacts, @@mail & @@messages", "Recherche de noms pour mail/messages"),
                granted: contOK,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts",
                symbol: "person.crop.circle"
            ),
            SystemPrivacyRow(
                title: L10n.t("Full Disk Access", "Accès complet au disque"),
                subtitle: L10n.t("Optional: read Messages history (chat.db)", "Optionnel : lire l'historique Messages"),
                granted: fdaOK,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
                symbol: "internaldrive"
            )
        ]
    }
}
