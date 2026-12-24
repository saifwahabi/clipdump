import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

extension NativeLifeBridge {
    // --- MAIL (Mail.app) ---

    static func mailRead(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let unreadOnly = (q == "unread" || q == "non-lus")
        let flaggedOnly = (q == "flagged" || q == "favoris")
        let count = max(1, min(30, Int(q) ?? 10))
        let filterClause = unreadOnly
            ? "(messages of inbox whose read status is false)"
            : (flaggedOnly ? "(messages of inbox whose flagged status is true)" : "(messages of inbox)")
        let script = """
        tell application "Mail"
            set msgs to \(filterClause)
            set totalCount to count of msgs
            if totalCount is 0 then return ""
            set lim to \(count)
            if totalCount < lim then set lim to totalCount
            set out to ""
            repeat with i from 1 to lim
                set m to item i of msgs
                set subj to subject of m
                set snd to sender of m
                set dt to date received of m as string
                set flg to ""
                if flagged status of m is true then set flg to " [FLAG]"
                set unreadTag to ""
                if read status of m is false then set unreadTag to " [UNREAD]"
                set out to out & "- **" & subj & "**" & unreadTag & flg & " | " & snd & " | " & dt & linefeed
            end repeat
            return out
        end tell
        """
        let res = runAppleScript(script)
        guard res.ok else { return (false, "", "", "Mail read failed: \(res.err)") }
        let label = unreadOnly ? "unread" : (flaggedOnly ? "flagged" : "latest \(count)")
        return (true, "# MAIL INBOX (\(label))\nSource: dump-src\n\n\(res.out.isEmpty ? "(no messages found)" : res.out)", label, "")
    }

    static func mailFind(spec: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let q = parts.first, !q.isEmpty else { return (false, "", "", "mail-find requires `<query> [| <count>]`") }
        let limit = max(1, min(30, (parts.count >= 2 ? Int(parts[1]) : nil) ?? 15))
        let eq = escapeAppleScriptString(q)
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(eq)" or sender contains "\(eq)")
            set totalCount to count of msgs
            if totalCount is 0 then return ""
            set lim to \(limit)
            if totalCount < lim then set lim to totalCount
            set out to ""
            repeat with i from 1 to lim
                set m to item i of msgs
                set out to out & "- **" & (subject of m) & "** | " & (sender of m) & " | " & (date received of m as string) & linefeed
            end repeat
            return out
        end tell
        """
        let res = runAppleScript(script)
        guard res.ok else { return (false, "", "", "Mail search failed: \(res.err)") }
        return (true, "# MAIL SEARCH: `\(q)`\nSource: dump-src\n\n\(res.out.isEmpty ? "(no matching emails)" : res.out)", "search '\(q)'", "")
    }

    static func mailOpen(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "", "mail-open requires `<subject_or_sender>`") }
        let eq = escapeAppleScriptString(q)
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(eq)" or sender contains "\(eq)")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            return "Subject: " & (subject of m) & linefeed & "From: " & (sender of m) & linefeed & "Date: " & (date received of m as string) & linefeed & "---" & linefeed & (content of m)
        end tell
        """
        let res = runAppleScript(script)
        guard res.ok else { return (false, "", "", "Mail open failed: \(res.err)") }
        let clipped = String(res.out.prefix(12_000))
        return (true, "# MAIL MESSAGE\nSource: dump-src\n\n\(clipped)", "opened '\(q)'", "")
    }

    static func mailDraft(spec: String, body: String, root: URL, dryRun: Bool, allowInteractive: Bool = true, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parsed = extractAttachmentsAndBody(spec: spec, body: body, root: root, specMinParts: 2)
        if let err = parsed.error { return (false, "", err) }
        guard parsed.parts.count >= 2, !parsed.parts[0].isEmpty else {
            return (false, "", "mail-draft requires `<to> | <subject> [| <attach_path>]` (or `attach: <path>` lines in body)")
        }
        var toAddr = parsed.parts[0]
        if !toAddr.contains("@"), let firstEmail = resolveContactHandles(query: toAddr).first?.emails.first {
            toAddr = firstEmail
        }
        let subject = parsed.parts[1]
        let attachTag = parsed.attachments.isEmpty ? "" : " · \(parsed.attachments.count) attachment(s)"
        if dryRun { return (true, "dry-run draft to \(toAddr)\(attachTag)", "") }
        let attachPreview = formatAttachmentPreview(parsed.attachments)
        let previewBody = "Subject: \(subject)" + (attachPreview.isEmpty ? "" : "\n\(attachPreview)") + "\n\n\(parsed.cleanBody)"
        let auth = authorizeAIAction(
            category: .mailDraft,
            title: L10n.t("Open Mail Draft?", "Ouvrir le brouillon Mail ?"),
            subtitle: "To: \(toAddr)",
            body: previewBody,
            confirmLabel: L10n.t("Open Draft", "Ouvrir"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        let mailBody = parsed.cleanBody.isEmpty && !parsed.attachments.isEmpty ? "\n" : parsed.cleanBody
        let attachScript = mailAttachmentAppleScript(parsed.attachments, varName: "msg", bodyIsEmpty: mailBody.isEmpty)
        let script = """
        tell application "Mail"
            activate
            set msg to make new outgoing message with properties {subject:"\(escapeAppleScriptString(subject))", content:"\(escapeAppleScriptString(mailBody))", visible:true}
            tell msg
                make new to recipient at end of to recipients with properties {address:"\(escapeAppleScriptString(toAddr))"}
            end tell
            \(attachScript)
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "draft to \(toAddr): \(subject)\(attachTag)", "") : (false, "", "Mail draft failed: \(res.err)")
    }

    static func mailReply(query: String, body: String, root: URL, dryRun: Bool, allowInteractive: Bool = true, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parsed = extractAttachmentsAndBody(spec: query, body: body, root: root, specMinParts: 1)
        if let err = parsed.error { return (false, "", err) }
        let q = (parsed.parts.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "mail-reply requires `<subject_or_sender>` with reply body below") }
        let attachTag = parsed.attachments.isEmpty ? "" : " · \(parsed.attachments.count) attachment(s)"
        if dryRun { return (true, "dry-run reply to \(q)\(attachTag)", "") }
        let attachPreview = formatAttachmentPreview(parsed.attachments)
        let previewBody = (attachPreview.isEmpty ? "" : "\(attachPreview)\n\n") + parsed.cleanBody
        let auth = authorizeAIAction(
            category: .mailDraft,
            title: L10n.t("Open Mail Reply Draft?", "Ouvrir un brouillon de réponse ?"),
            subtitle: "Match: \(q)",
            body: previewBody,
            confirmLabel: L10n.t("Open Reply", "Ouvrir"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        let eq = escapeAppleScriptString(q)
        let eb = escapeAppleScriptString(parsed.cleanBody)
        let attachScript = mailAttachmentAppleScript(parsed.attachments, varName: "r", bodyIsEmpty: false)
        let script = """
        tell application "Mail"
            activate
            set msgs to (messages of inbox whose subject contains "\(eq)" or sender contains "\(eq)")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            set r to reply m with opening window
            set content of r to ("\(eb)" & return & return & (content of r))
            \(attachScript)
            return subject of m
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "reply draft opened: \(res.out)\(attachTag)", "") : (false, "", "Mail reply failed: \(res.err)")
    }

    static func mailSend(spec: String, body: String, root: URL, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parsed = extractAttachmentsAndBody(spec: spec, body: body, root: root, specMinParts: 2)
        if let err = parsed.error { return (false, "", err) }
        guard parsed.parts.count >= 2, !parsed.parts[0].isEmpty else {
            return (false, "", "mail-send requires `<to> | <subject> [| <attach_path>]` (or `attach: <path>` lines in body)")
        }
        var toAddr = parsed.parts[0]
        if !toAddr.contains("@"), let firstEmail = resolveContactHandles(query: toAddr).first?.emails.first {
            toAddr = firstEmail
        }
        let subject = parsed.parts[1]
        let attachTag = parsed.attachments.isEmpty ? "" : " · \(parsed.attachments.count) attachment(s)"
        if dryRun { return (true, "dry-run send to \(toAddr)\(attachTag)", "") }
        let attachPreview = formatAttachmentPreview(parsed.attachments)
        let previewBody = "To: \(toAddr)\nSubject: \(subject)" + (attachPreview.isEmpty ? "" : "\n\(attachPreview)") + "\n\n\(parsed.cleanBody)"
        let auth = authorizeAIAction(
            category: .mailDestructive,
            title: L10n.t("Send Email via Mail.app?", "Envoyer cet email via Mail.app ?"),
            subtitle: L10n.t("External email cannot be undone. Verify recipient, subject, and attachments.", "Un email envoyé est irréversible."),
            body: previewBody,
            confirmLabel: L10n.t("Send Email", "Envoyer"), allowInteractive: allowInteractive, isWarning: true, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        let mailBody = parsed.cleanBody.isEmpty && !parsed.attachments.isEmpty ? "\n" : parsed.cleanBody
        let attachScript = mailAttachmentAppleScript(parsed.attachments, varName: "msg", bodyIsEmpty: mailBody.isEmpty)
        let script = """
        tell application "Mail"
            set msg to make new outgoing message with properties {subject:"\(escapeAppleScriptString(subject))", content:"\(escapeAppleScriptString(mailBody))", visible:false}
            tell msg
                make new to recipient at end of to recipients with properties {address:"\(escapeAppleScriptString(toAddr))"}
            end tell
            \(attachScript)
            delay 0.1
            send msg
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "sent to \(toAddr): \(subject)\(attachTag)", "") : (false, "", "Mail send failed: \(res.err)")
    }

    static func mailMark(spec: String, dryRun: Bool, allowInteractive: Bool = true, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return (false, "", "mail-mark requires `<subject_or_sender> | read|unread|flag|unflag`") }
        let q = escapeAppleScriptString(parts[0])
        let propStmt: String
        switch parts[1].lowercased() {
        case "read", "lu":         propStmt = "set read status of m to true"
        case "unread", "non-lu":   propStmt = "set read status of m to false"
        case "flag", "favori":     propStmt = "set flagged status of m to true"
        case "unflag":             propStmt = "set flagged status of m to false"
        default: return (false, "", "unknown mail mark '\(parts[1])' (use read|unread|flag|unflag)")
        }
        if dryRun { return (true, "dry-run mark \(parts[1])", "") }
        let auth = authorizeAIAction(
            category: .mailDraft,
            title: L10n.t("Mark Email?", "Marquer l'email ?"),
            subtitle: parts[1],
            body: "Match: \(parts[0])\nAction: \(parts[1])",
            confirmLabel: L10n.t("Apply", "Appliquer"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(q)" or sender contains "\(q)")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            \(propStmt)
            return subject of m
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "\(parts[1]): \(res.out)", "") : (false, "", "Mail mark failed: \(res.err)")
    }

    static func mailMove(spec: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let sep = spec.contains("->") ? "->" : (spec.contains(" vers ") ? " vers " : "|")
        let parts = spec.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return (false, "", "mail-move requires `<subject_or_sender> -> <mailbox>`") }
        if dryRun { return (true, "dry-run move '\(parts[0])' -> \(parts[1])", "") }
        let auth = authorizeAIAction(
            category: .mailDestructive,
            title: L10n.t("Move Email?", "Déplacer l'email ?"),
            subtitle: "-> \(parts[1])", body: "Match: \(parts[0])\nTarget mailbox: \(parts[1])",
            confirmLabel: L10n.t("Move", "Déplacer"), allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(escapeAppleScriptString(parts[0]))" or sender contains "\(escapeAppleScriptString(parts[0]))")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            set mailbox of m to mailbox "\(escapeAppleScriptString(parts[1]))"
            return subject of m
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "moved '\(res.out)' -> \(parts[1])", "") : (false, "", "Mail move failed: \(res.err)")
    }

    static func mailDelete(query: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "mail-delete requires `<subject_or_sender>`") }
        if dryRun { return (true, "dry-run delete: \(q)", "") }
        let auth = authorizeAIAction(
            category: .mailDestructive,
            title: L10n.t("Move Email to Trash?", "Mettre l'email à la corbeille ?"),
            subtitle: L10n.t("Deletes first matching inbox email.", "Supprime le premier email correspondant."),
            body: "Match: \(q)", confirmLabel: L10n.t("Trash Email", "Supprimer"),
            allowInteractive: allowInteractive, isWarning: true, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(escapeAppleScriptString(q))" or sender contains "\(escapeAppleScriptString(q))")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            set s to subject of m
            delete m
            return s
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "trashed '\(res.out)'", "") : (false, "", "Mail delete failed: \(res.err)")
    }

}
