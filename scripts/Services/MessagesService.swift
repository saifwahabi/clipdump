import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

extension NativeLifeBridge {
    // --- MESSAGES (Messages.app + optional read-only chat.db) ---

    private static func resolveMessageRecipient(_ raw: String) -> (handle: String, displayName: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("@") || trimmed.range(of: #"^\+?[\d\s()-]{6,}$"#, options: .regularExpression) != nil {
            return (trimmed.replacingOccurrences(of: " ", with: ""), trimmed)
        }
        if let first = resolveContactHandles(query: trimmed).first {
            if let phone = first.phones.first { return (phone.replacingOccurrences(of: " ", with: ""), "\(first.name) (\(phone))") }
            if let email = first.emails.first { return (email, "\(first.name) (\(email))") }
        }
        return (trimmed, trimmed)
    }

    static func messagesDraft(target: String, body: String, root: URL, dryRun: Bool, allowInteractive: Bool = true, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parsed = extractAttachmentsAndBody(spec: target, body: body, root: root, specMinParts: 1)
        if let err = parsed.error { return (false, "", err) }
        let rec = resolveMessageRecipient(parsed.parts.first ?? "")
        guard !rec.handle.isEmpty else { return (false, "", "messages-draft requires `<name_or_phone> [| <attach_path>]` with body or `attach:` lines below") }
        let attachTag = parsed.attachments.isEmpty ? "" : " · \(parsed.attachments.count) attachment(s)"
        if dryRun { return (true, "dry-run draft to \(rec.displayName)\(attachTag)", "") }
        let attachPreview = formatAttachmentPreview(parsed.attachments)
        let previewBody = (attachPreview.isEmpty ? "" : "\(attachPreview)\n\n") + parsed.cleanBody
        let auth = authorizeAIAction(
            category: .messagesDraft,
            title: L10n.t("Open Message Draft?", "Ouvrir le brouillon Message ?"),
            subtitle: "To: \(rec.displayName)",
            body: previewBody,
            confirmLabel: L10n.t("Open Draft", "Ouvrir"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        if !parsed.attachments.isEmpty {
            var openedViaShare = false
            let shareBlock = {
                if let service = NSSharingService(named: .composeMessage) {
                    var items: [Any] = []
                    if !parsed.cleanBody.isEmpty { items.append(parsed.cleanBody) }
                    items.append(contentsOf: parsed.attachments)
                    if service.canPerform(withItems: items) {
                        service.recipients = [rec.handle]
                        service.perform(withItems: items)
                        openedViaShare = true
                    }
                }
            }
            if Thread.isMainThread { shareBlock() } else { DispatchQueue.main.sync { shareBlock() } }
            if openedViaShare {
                return (true, "draft opened for \(rec.displayName)\(attachTag)", "")
            }
            // Fallback: copy attachment file URLs to clipboard and open sms:// draft
            let copyFiles = {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(parsed.attachments as [NSURL])
            }
            if Thread.isMainThread { copyFiles() } else { DispatchQueue.main.sync { copyFiles() } }
        }

        var comps = URLComponents()
        comps.scheme = "sms"
        comps.host = "open"
        comps.queryItems = [
            URLQueryItem(name: "addresses", value: rec.handle),
            URLQueryItem(name: "body", value: parsed.cleanBody)
        ]
        guard let url = comps.url else { return (false, "", "could not build sms:// URL for '\(rec.handle)'") }
        let ok = NSWorkspace.shared.open(url)
        let extra = parsed.attachments.isEmpty ? "" : " · attachment(s) copied to clipboard (⌘V)"
        return ok ? (true, "draft opened for \(rec.displayName)\(extra)", "") : (false, "", "failed to open Messages.app")
    }

    static func messagesSend(target: String, body: String, root: URL, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parsed = extractAttachmentsAndBody(spec: target, body: body, root: root, specMinParts: 1)
        if let err = parsed.error { return (false, "", err) }
        let rec = resolveMessageRecipient(parsed.parts.first ?? "")
        guard !rec.handle.isEmpty, (!parsed.cleanBody.isEmpty || !parsed.attachments.isEmpty) else {
            return (false, "", "messages-send requires `<name_or_phone>` with message text or `attach:` file(s)")
        }
        let attachTag = parsed.attachments.isEmpty ? "" : " · \(parsed.attachments.count) attachment(s)"
        if dryRun { return (true, "dry-run send to \(rec.displayName)\(attachTag)", "") }
        let attachPreview = formatAttachmentPreview(parsed.attachments)
        let previewBody = "To: \(rec.displayName)\nHandle: \(rec.handle)" + (attachPreview.isEmpty ? "" : "\n\(attachPreview)") + (parsed.cleanBody.isEmpty ? "" : "\n\n\(parsed.cleanBody)")
        let auth = authorizeAIAction(
            category: .messagesSend,
            title: L10n.t("Send Message via Messages.app?", "Envoyer ce message via Messages ?"),
            subtitle: L10n.t("Messages cannot be undone. Confirm exact recipient, text, and attachments.", "Vérifiez le destinataire et le texte exact."),
            body: previewBody,
            confirmLabel: L10n.t("Send Message", "Envoyer"), allowInteractive: allowInteractive, isWarning: true, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        var sendLines: [String] = []
        if !parsed.cleanBody.isEmpty {
            sendLines.append("send \"\(escapeAppleScriptString(parsed.cleanBody))\" to targetBuddy")
        }
        for u in parsed.attachments {
            sendLines.append("send (POSIX file \"\(escapeAppleScriptString(u.path))\") to targetBuddy")
        }
        let script = """
        tell application "Messages"
            set targetService to 1st account whose service type = iMessage
            set targetBuddy to participant "\(escapeAppleScriptString(rec.handle))" of targetService
            \(sendLines.joined(separator: "\n            "))
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "sent to \(rec.displayName)\(attachTag)", "") : (false, "", "Messages send failed (try @@messages-draft for SMS): \(res.err)")
    }

    static func messagesQuerySQLite(filter: String, limit: Int) -> (ok: Bool, payload: String, summary: String, error: String) {
        let dbPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path
        guard FileManager.default.isReadableFile(atPath: dbPath) else {
            return (false, "", "", "Messages history requires Full Disk Access (System Settings > Privacy & Security > Full Disk Access > enable Clip Dump/Terminal). Drafts & sends work without it.")
        }
        let safeFilter = filter.replacingOccurrences(of: "'", with: "''")
        let whereClause = safeFilter.isEmpty ? "" : "AND (m.text LIKE '%\(safeFilter)%' OR h.id LIKE '%\(safeFilter)%')"
        let sql = """
        SELECT datetime(m.date/1000000000 + strftime('%s','2001-01-01'), 'unixepoch', 'localtime'),
               CASE WHEN m.is_from_me=1 THEN 'Me' ELSE COALESCE(h.id,'Unknown') END,
               REPLACE(REPLACE(COALESCE(m.text,''), char(10), ' '), char(13), ' ')
        FROM message m
        LEFT JOIN handle h ON m.handle_id = h.ROWID
        WHERE m.text IS NOT NULL AND m.text != '' \(whereClause)
        ORDER BY m.date DESC
        LIMIT \(max(1, min(50, limit)));
        """
        let res = runProcess("/usr/bin/sqlite3", args: ["-readonly", "-separator", "\u{001F}", dbPath, sql], timeout: 10)
        guard res.ok else {
            return (false, "", "", "Messages read blocked (enable Full Disk Access): \(res.err)")
        }
        var lines: [String] = []
        for row in res.out.components(separatedBy: "\n") where !row.isEmpty {
            let cols = row.components(separatedBy: "\u{001F}")
            guard cols.count >= 3 else { continue }
            lines.append("- [\(cols[0])] **\(cols[1])**: \(cols[2].prefix(240))")
        }
        let label = filter.isEmpty ? "latest \(limit)" : "search '\(filter)'"
        return (true, "# MESSAGES (\(label) · \(lines.count))\nSource: dump-src\n\n\(lines.isEmpty ? "(no messages found)" : lines.joined(separator: "\n"))", "\(lines.count) msg(s)", "")
    }
}
