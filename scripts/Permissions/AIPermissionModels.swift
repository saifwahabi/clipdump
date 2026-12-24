import Foundation

enum AIPermissionMode: String, Codable, CaseIterable {
    case allow = "allow"
    case notify = "notify"
    case ask = "ask"
    case block = "block"

    var displayTitle: String {
        switch self {
        case .allow:  return L10n.t("Allow", "Autoriser")
        case .notify: return L10n.t("Notify", "Notifier")
        case .ask:    return L10n.t("Ask", "Demander")
        case .block:  return L10n.t("Block", "Bloquer")
        }
    }
}

enum AIPermissionCategory: String, Codable, CaseIterable {
    case calendarWrite = "calendarWrite"
    case calendarDelete = "calendarDelete"
    case remindersWrite = "remindersWrite"
    case remindersDelete = "remindersDelete"
    case mailDraft = "mailDraft"
    case mailDestructive = "mailDestructive"
    case messagesDraft = "messagesDraft"
    case messagesSend = "messagesSend"
    case contacts = "contacts"
    case linksAndShortcuts = "linksAndShortcuts"
    case apiAndWs = "apiAndWs"

    var displayTitle: String {
        switch self {
        case .calendarWrite:     return L10n.t("Calendar Add / Edit / Move", "Calendrier Ajouter / Modifier")
        case .calendarDelete:    return L10n.t("Calendar Delete", "Calendrier Supprimer")
        case .remindersWrite:    return L10n.t("Reminders Add / Edit / Done", "Rappels Ajouter / Modifier")
        case .remindersDelete:   return L10n.t("Reminders Delete", "Rappels Supprimer")
        case .mailDraft:         return L10n.t("Mail Drafts / Reply / Mark", "Mail Brouillons / Réponses")
        case .mailDestructive:   return L10n.t("Mail Send / Move / Delete", "Mail Envoyer / Supprimer")
        case .messagesDraft:     return L10n.t("Messages Draft", "Messages Brouillons")
        case .messagesSend:      return L10n.t("Messages Send", "Messages Envoi")
        case .contacts:          return L10n.t("Contacts Add / Edit / Delete", "Contacts Modifier / Supprimer")
        case .linksAndShortcuts: return L10n.t("Links & Shortcuts", "Liens et raccourcis")
        case .apiAndWs:          return L10n.t("API & WebSocket", "API et WebSocket")
        }
    }

    var subtitle: String {
        switch self {
        case .calendarWrite:     return "@@calendar-add · edit · move"
        case .calendarDelete:    return "@@calendar-delete"
        case .remindersWrite:    return "@@reminders-add · edit · move · done · undo"
        case .remindersDelete:   return "@@reminders-delete"
        case .mailDraft:         return "@@mail-draft · reply · mark"
        case .mailDestructive:   return "@@mail-send · move · delete"
        case .messagesDraft:     return "@@messages-draft"
        case .messagesSend:      return "@@messages-send"
        case .contacts:          return "@@contacts-add · edit · delete"
        case .linksAndShortcuts: return "@@open (http/https) · @@shortcut"
        case .apiAndWs:          return "@@api (mutating) · @@ws"
        }
    }

    var symbolName: String {
        switch self {
        case .calendarWrite:     return "calendar.badge.plus"
        case .calendarDelete:    return "calendar.badge.minus"
        case .remindersWrite:    return "checklist"
        case .remindersDelete:   return "trash"
        case .mailDraft:         return "envelope.open"
        case .mailDestructive:   return "paperplane.fill"
        case .messagesDraft:     return "message"
        case .messagesSend:      return "message.badge.filled.fill"
        case .contacts:          return "person.crop.circle"
        case .linksAndShortcuts: return "link"
        case .apiAndWs:          return "network"
        }
    }

    var defaultMode: AIPermissionMode {
        switch self {
        case .calendarWrite, .remindersWrite:
            return .notify
        case .mailDraft, .messagesDraft:
            return .allow
        case .calendarDelete, .remindersDelete, .mailDestructive, .messagesSend, .contacts, .linksAndShortcuts, .apiAndWs:
            return .ask
        }
    }

    static func category(forKind kind: String) -> AIPermissionCategory? {
        return ActionRegistry.permissionCategory(for: kind)
    }
}
