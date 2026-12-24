import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

extension NativeLifeBridge {
    // --- MAIL (Mail.app) ---

    private static let mailMediaMaxBytes: Int64 = 10 * 1024 * 1024
    private static let mailMediaMaxFiles: Int = 5

    private static func mailBoxAppleScriptExpr(_ rawMailbox: String) -> (expr: String, label: String) {
        let clean = rawMailbox.trimmingCharacters(in: .whitespacesAndNewlines)
        switch clean.lowercased() {
        case "", "inbox", "boite de reception", "boîte de réception":
            return ("inbox", "INBOX")
        case "sent", "envoyes", "envoyés":
            return ("sent mailbox", "Sent")
        case "drafts", "brouillons":
            return ("drafts mailbox", "Drafts")
        case "trash", "corbeille", "deleted":
            return ("trash mailbox", "Trash")
        case "junk", "spam", "indesirables", "indésirables":
            return ("junk mailbox", "Junk")
        default:
            return ("mailbox \"\(escapeAppleScriptString(clean))\"", clean)
        }
    }

    private static func parseMailFlags(spec: String, tag: String) -> (cleanSpec: String, flags: Set<String>) {
        var flags: Set<String> = []
        for tok in tag.lowercased().components(separatedBy: CharacterSet.whitespacesAndNewlines) where !tok.isEmpty {
            flags.insert(tok.hasPrefix("#") ? String(tok.dropFirst()) : tok)
        }
        var clean = spec
        let rx = try! NSRegularExpression(pattern: #"(?i)(?:^|\s)#(ocr|images|image|img|no-ocr|noocr|attachments)(?=\s|$)"#)
        let matches = rx.matches(in: clean, range: NSRange(clean.startIndex..., in: clean)).reversed()
        for m in matches {
            if m.range(at: 1).location != NSNotFound {
                flags.insert((clean as NSString).substring(with: m.range(at: 1)).lowercased())
            }
            if let r = Range(m.range, in: clean) { clean.removeSubrange(r) }
        }
        return (clean.trimmingCharacters(in: .whitespacesAndNewlines), flags)
    }

    private static func sanitizeAttachmentFilename(_ raw: String, fallback: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? fallback : base
    }

    private static func formatFileSize(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        if bytes >= 1024 * 1024 { return String(format: "%.1f MB", Double(bytes) / 1_048_576.0) }
        if bytes >= 1024 { return "\(bytes / 1024) KB" }
        return "\(bytes) B"
    }

    private static func pruneOldMailMediaTempDirs() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("clipdump-mail-media", isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-7200)
        for item in items {
            let mtime = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if mtime < cutoff {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    private static func isBlockedMailAttachmentExt(_ url: URL) -> Bool {
        let blocked: Set<String> = [".exe", ".app", ".dmg", ".pkg", ".sh", ".command", ".bat", ".msi", ".zip", ".tar", ".gz", ".rar", ".7z"]
        return blocked.contains("." + url.pathExtension.lowercased())
    }

    static func mailRead(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let parts = query.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let q = (parts.first ?? "").lowercased()
        let box = mailBoxAppleScriptExpr(parts.count >= 2 ? parts[1] : "")
        let unreadOnly = (q == "unread" || q == "non-lus")
        let flaggedOnly = (q == "flagged" || q == "favoris")
        let count = max(1, min(30, Int(q) ?? 10))
        let filterClause = unreadOnly
            ? "(messages of \(box.expr) whose read status is false)"
            : (flaggedOnly ? "(messages of \(box.expr) whose flagged status is true)" : "(messages of \(box.expr))")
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
                set attCount to 0
                try
                    set attCount to count of mail attachments of m
                end try
                set attTag to ""
                if attCount > 0 then set attTag to " [📎 " & attCount & "]"
                set out to out & "- **" & subj & "**" & unreadTag & flg & attTag & " | " & snd & " | " & dt & linefeed
            end repeat
            return out
        end tell
        """
        let res = runAppleScript(script)
        guard res.ok else { return (false, "", "", "Mail read failed: \(res.err)") }
        let label = unreadOnly ? "unread" : (flaggedOnly ? "flagged" : "latest \(count)")
        return (true, "# MAIL \(box.label) (\(label))\nSource: dump-src\n\n\(res.out.isEmpty ? "(no messages found)" : res.out)", "\(box.label) · \(label)", "")
    }

    static func mailFind(spec: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let q = parts.first, !q.isEmpty else { return (false, "", "", "mail-find requires `<query> [| <count>] [| <mailbox>]`") }
        let limit = max(1, min(30, (parts.count >= 2 ? Int(parts[1]) : nil) ?? 15))
        let box = mailBoxAppleScriptExpr(parts.count >= 3 ? parts[2] : ((parts.count == 2 && Int(parts[1]) == nil) ? parts[1] : ""))
        let eq = escapeAppleScriptString(q)
        let script = """
        tell application "Mail"
            set msgs to (messages of \(box.expr) whose subject contains "\(eq)" or sender contains "\(eq)")
            set totalCount to count of msgs
            if totalCount is 0 then return ""
            set lim to \(limit)
            if totalCount < lim then set lim to totalCount
            set out to ""
            repeat with i from 1 to lim
                set m to item i of msgs
                set attCount to 0
                try
                    set attCount to count of mail attachments of m
                end try
                set attTag to ""
                if attCount > 0 then set attTag to " [📎 " & attCount & "]"
                set out to out & "- **" & (subject of m) & "**" & attTag & " | " & (sender of m) & " | " & (date received of m as string) & linefeed
            end repeat
            return out
        end tell
        """
        let res = runAppleScript(script)
        guard res.ok else { return (false, "", "", "Mail search failed: \(res.err)") }
        return (true, "# MAIL SEARCH: `\(q)` (\(box.label))\nSource: dump-src\n\n\(res.out.isEmpty ? "(no matching emails)" : res.out)", "search '\(q)'", "")
    }

    static func mailOpen(query: String, tag: String = "") -> (ok: Bool, payload: String, summary: String, imageURLs: [URL], error: String) {
        let parsed = parseMailFlags(spec: query, tag: tag)
        let parts = parsed.cleanSpec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let q = parts.first ?? ""
        guard !q.isEmpty else { return (false, "", "", [], "mail-open requires `<subject_or_sender> [| <mailbox>] [#ocr] [#images] [#no-ocr]`") }

        let box = mailBoxAppleScriptExpr(parts.count >= 2 ? parts[1] : "")
        let wantImages = parsed.flags.contains("images") || parsed.flags.contains("image") || parsed.flags.contains("img")
        let disableOCR = parsed.flags.contains("no-ocr") || parsed.flags.contains("noocr")
        let doOCR = !disableOCR

        pruneOldMailMediaTempDirs()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipdump-mail-media", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            if !wantImages {
                try? FileManager.default.removeItem(at: tempDir)
            }
        }

        let eq = escapeAppleScriptString(q)
        let tmpDirEsc = escapeAppleScriptString(tempDir.path)
        let sep = "\u{001F}"
        let bodyMarker = "<<<CLIPDUMP_MAIL_BODY>>>"
        let script = """
        tell application "Mail"
            set msgs to (messages of \(box.expr) whose subject contains "\(eq)" or sender contains "\(eq)")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            set attLines to ""
            set atts to mail attachments of m
            set maxAtt to count of atts
            if maxAtt > \(mailMediaMaxFiles) then set maxAtt to \(mailMediaMaxFiles)
            repeat with i from 1 to maxAtt
                set a to item i of atts
                set aName to name of a
                set aMime to ""
                try
                    set aMime to MIME type of a
                end try
                set aSize to 0
                try
                    set aSize to file size of a
                end try
                set savedPath to ""
                if (\(doOCR ? "true" : "false") or \(wantImages ? "true" : "false")) and aSize <= \(mailMediaMaxBytes) then
                    try
                        set outFile to "\(tmpDirEsc)/" & i & "_" & aName
                        save a in POSIX file outFile
                        set savedPath to outFile
                    end try
                end if
                set attLines to attLines & aName & "\(sep)" & aMime & "\(sep)" & aSize & "\(sep)" & savedPath & linefeed
            end repeat
            set totalAtt to count of atts
            return "Subject: " & (subject of m) & linefeed & "From: " & (sender of m) & linefeed & "Date: " & (date received of m as string) & linefeed & "Mailbox: \(box.label)" & linefeed & "TotalAttachments: " & totalAtt & linefeed & "ATTACHMENTS:" & linefeed & attLines & "\(bodyMarker)" & linefeed & (content of m)
        end tell
        """
        let res = runAppleScript(script)
        guard res.ok else { return (false, "", "", [], "Mail open failed: \(res.err)") }

        let halves = res.out.components(separatedBy: bodyMarker)
        let headerPart = halves.first ?? ""
        let bodyPart = halves.count >= 2 ? halves[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let clippedBody = String(bodyPart.prefix(12_000))

        var metaLines: [String] = []
        var attachmentRows: [String] = []
        var inAtts = false
        for line in headerPart.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "ATTACHMENTS:" { inAtts = true; continue }
            if inAtts {
                if !trimmed.isEmpty { attachmentRows.append(trimmed) }
            } else if !trimmed.isEmpty {
                metaLines.append(trimmed)
            }
        }

        var attSections: [String] = []
        var exportedImages: [URL] = []
        var ocrCount = 0

        for (idx, row) in attachmentRows.enumerated() {
            let cols = row.components(separatedBy: sep)
            let name = cols.count >= 1 ? sanitizeAttachmentFilename(cols[0], fallback: "attachment_\(idx + 1)") : "attachment_\(idx + 1)"
            let mime = cols.count >= 2 ? cols[1].trimmingCharacters(in: .whitespaces) : ""
            let size = cols.count >= 3 ? (Int64(cols[2]) ?? 0) : 0
            let savedPath = cols.count >= 4 ? cols[3].trimmingCharacters(in: .whitespaces) : ""
            var header = "- **\(name)**" + (mime.isEmpty ? "" : " (`\(mime)`)") + (size > 0 ? " · \(formatFileSize(size))" : "")

            if !savedPath.isEmpty && FileManager.default.fileExists(atPath: savedPath) {
                let url = URL(fileURLWithPath: savedPath)
                let isImg = isImageFile(url) || mime.lowercased().hasPrefix("image/")
                let isPdf = isPDFFile(url) || mime.lowercased() == "application/pdf"
                if isBlockedMailAttachmentExt(url) {
                    header += " *(skipped)*"
                } else if isImg {
                    if wantImages { exportedImages.append(url) }
                    if doOCR {
                        let ocr = extractImageOCRText(from: url).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !ocr.isEmpty {
                            ocrCount += 1
                            header += " · OCR:\n  ```\n  \(String(ocr.prefix(2000)).replacingOccurrences(of: "\n", with: "\n  "))\n  ```"
                        } else {
                            header += " *(no text detected)*"
                        }
                    }
                } else if isPdf && doOCR {
                    let pdf = extractPDFText(from: url, pageRange: 1...3)
                    let pdfTxt = pdf.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !pdfTxt.isEmpty {
                        ocrCount += 1
                        header += " · PDF (p1–3/\(pdf.pageCount)):\n  ```\n  \(String(pdfTxt.prefix(2500)).replacingOccurrences(of: "\n", with: "\n  "))\n  ```"
                    }
                }
            }
            attSections.append(header)
        }

        var payloadParts: [String] = [
            "# MAIL MESSAGE",
            "Source: dump-src",
            metaLines.joined(separator: "\n")
        ]
        if !attSections.isEmpty {
            payloadParts.append("## Attachments\n" + attSections.joined(separator: "\n"))
        }
        payloadParts.append("---\n" + (clippedBody.isEmpty ? "(empty body)" : clippedBody))
        if !exportedImages.isEmpty {
            payloadParts.append("*(Copied \(exportedImages.count) image attachment(s) alongside text to pasteboard.)*")
        }

        let summaryExtra = ocrCount > 0 ? " · \(ocrCount) OCR" : (exportedImages.isEmpty ? "" : " · \(exportedImages.count) img")
        return (true, payloadParts.joined(separator: "\n\n"), "opened '\(q)'\(summaryExtra)", exportedImages, "")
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
