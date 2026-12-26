import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

enum SystemPrivacyKind {
    case calendars
    case reminders
    case contacts
    case fullDiskAccess
}

enum SystemPrivacyState: String {
    case granted
    case writeOnly
    case notDetermined
    case denied
    case restricted

    var isGranted: Bool { self == .granted }

    var displayText: String {
        switch self {
        case .granted:       return L10n.t("Granted", "Autorisé")
        case .writeOnly:     return L10n.t("Write Only", "Écriture seule")
        case .notDetermined: return L10n.t("Not Requested", "Non demandé")
        case .denied:        return L10n.t("Denied", "Refusé")
        case .restricted:    return L10n.t("Restricted", "Restreint")
        }
    }

    var color: NSColor {
        switch self {
        case .granted:       return .systemGreen
        case .writeOnly:     return .systemOrange
        case .notDetermined: return .secondaryLabelColor
        case .denied:        return .systemRed
        case .restricted:    return .systemOrange
        }
    }
}

struct SystemPrivacyRow {
    let kind: SystemPrivacyKind
    let title: String
    let subtitle: String
    let state: SystemPrivacyState
    let settingsURL: String
    let symbol: String

    var granted: Bool { state.isGranted }
    var canRequestDirectly: Bool {
        state == .notDetermined && kind != .fullDiskAccess
    }
}

enum SystemPrivacyStatus {
    static func snapshot() -> [SystemPrivacyRow] {
        let calStatus = EKEventStore.authorizationStatus(for: .event)
        let calState: SystemPrivacyState = {
            if #available(macOS 14.0, *) {
                switch calStatus {
                case .fullAccess, .authorized: return .granted
                case .writeOnly:               return .writeOnly
                case .notDetermined:           return .notDetermined
                case .denied:                  return .denied
                case .restricted:              return .restricted
                @unknown default:              return .denied
                }
            } else {
                switch calStatus {
                case .authorized:    return .granted
                case .notDetermined: return .notDetermined
                case .denied:        return .denied
                case .restricted:    return .restricted
                default:             return .denied
                }
            }
        }()

        let remStatus = EKEventStore.authorizationStatus(for: .reminder)
        let remState: SystemPrivacyState = {
            if #available(macOS 14.0, *) {
                switch remStatus {
                case .fullAccess, .authorized: return .granted
                case .writeOnly:               return .writeOnly
                case .notDetermined:           return .notDetermined
                case .denied:                  return .denied
                case .restricted:              return .restricted
                @unknown default:              return .denied
                }
            } else {
                switch remStatus {
                case .authorized:    return .granted
                case .notDetermined: return .notDetermined
                case .denied:        return .denied
                case .restricted:    return .restricted
                default:             return .denied
                }
            }
        }()

        let contStatus = CNContactStore.authorizationStatus(for: .contacts)
        let contState: SystemPrivacyState = {
            switch contStatus {
            case .authorized:    return .granted
            case .notDetermined: return .notDetermined
            case .denied:        return .denied
            case .restricted:    return .restricted
            @unknown default:    return .denied
            }
        }()

        let chatDB = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path
        let fdaState: SystemPrivacyState = FileManager.default.isReadableFile(atPath: chatDB) ? .granted : .denied

        let calSub = calState == .writeOnly
            ? L10n.t("Switch to Full Access in Settings to read/delete events", "Passez en Accès complet pour lire/supprimer")
            : L10n.t("Required for @@calendar-* commands", "Requis pour @@calendar-*")
        let remSub = remState == .writeOnly
            ? L10n.t("Switch to Full Access in Settings to read/edit reminders", "Passez en Accès complet pour lire/modifier")
            : L10n.t("Required for @@reminders-* commands", "Requis pour @@reminders-*")

        return [
            SystemPrivacyRow(
                kind: .calendars,
                title: L10n.t("Calendars", "Calendriers"),
                subtitle: calSub,
                state: calState,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
                symbol: "calendar"
            ),
            SystemPrivacyRow(
                kind: .reminders,
                title: L10n.t("Reminders", "Rappels"),
                subtitle: remSub,
                state: remState,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders",
                symbol: "checklist"
            ),
            SystemPrivacyRow(
                kind: .contacts,
                title: L10n.t("Contacts", "Contacts"),
                subtitle: L10n.t("Name lookup for @@contacts, @@mail & @@messages", "Recherche de noms pour mail/messages"),
                state: contState,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts",
                symbol: "person.crop.circle"
            ),
            SystemPrivacyRow(
                kind: .fullDiskAccess,
                title: L10n.t("Full Disk Access", "Accès complet au disque"),
                subtitle: L10n.t("Optional: read Messages history & image attachments (chat.db)", "Optionnel : lire l'historique Messages"),
                state: fdaState,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
                symbol: "internaldrive"
            )
        ]
    }

    static func signature(_ rows: [SystemPrivacyRow]? = nil) -> String {
        let list = rows ?? snapshot()
        return list.map { "\($0.title)=\($0.state.rawValue)" }.joined(separator: ",")
    }

    static func requestAccess(for kind: SystemPrivacyKind, completion: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            switch kind {
            case .calendars:
                let store = EKEventStore()
                _ = NativeLifeBridge.requestEventsAccess(store)
            case .reminders:
                let store = EKEventStore()
                _ = NativeLifeBridge.requestRemindersAccess(store)
            case .contacts:
                let store = CNContactStore()
                _ = NativeLifeBridge.requestContactsAccess(store)
            case .fullDiskAccess:
                break
            }
            DispatchQueue.main.async {
                completion()
            }
        }
    }
}
