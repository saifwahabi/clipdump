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

    private static let msgMediaMaxBytes: Int64 = 10 * 1024 * 1024
    private static let msgMaxOCRImages: Int = 5
    private static let msgMaxPDFs: Int = 3

    private static func parseMessageFlags(spec: String, tag: String) -> (cleanSpec: String, flags: Set<String>) {
        var flags: Set<String> = []
        for tok in tag.lowercased().components(separatedBy: CharacterSet.whitespacesAndNewlines) where !tok.isEmpty {
            flags.insert(tok.hasPrefix("#") ? String(tok.dropFirst()) : tok)
        }
        var clean = spec
        let rx = try! NSRegularExpression(pattern: #"(?i)(?:^|\s)#(ocr|images|image|img|no-ocr|noocr)(?=\s|$)"#)
        let matches = rx.matches(in: clean, range: NSRange(clean.startIndex..., in: clean)).reversed()
        for m in matches {
            if m.range(at: 1).location != NSNotFound {
                flags.insert((clean as NSString).substring(with: m.range(at: 1)).lowercased())
            }
            if let r = Range(m.range, in: clean) { clean.removeSubrange(r) }
        }
        return (clean.trimmingCharacters(in: .whitespacesAndNewlines), flags)
    }

    private static func hexToData(_ hex: String) -> Data? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count % 2 == 0 else { return nil }
        var data = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }

    private static func decodeAttributedBodyHex(_ hex: String) -> String {
        guard let data = hexToData(hex), !data.isEmpty else { return "" }
        // Modern Apple typedstream format stores UTF-8 string bytes right after NSString/NSMutableString marker + 0x01 + length
        if let markerRange = data.range(of: Data("NSString".utf8)) ?? data.range(of: Data("NSMutableString".utf8)) {
            let tail = data[markerRange.upperBound...]
            if let plusIdx = tail.firstIndex(of: 0x2B) { // '+'
                var lenIdx = data.index(after: plusIdx)
                if lenIdx < data.endIndex {
                    let firstLen = Int(data[lenIdx])
                    var length = firstLen
                    lenIdx = data.index(after: lenIdx)
                    if firstLen == 0x81, lenIdx + 2 <= data.endIndex {
                        length = Int(data[lenIdx]) | (Int(data[data.index(after: lenIdx)]) << 8)
                        lenIdx = data.index(lenIdx, offsetBy: 2)
                    } else if firstLen == 0x82, lenIdx + 4 <= data.endIndex {
                        length = Int(data[lenIdx])
                            | (Int(data[data.index(lenIdx, offsetBy: 1)]) << 8)
                            | (Int(data[data.index(lenIdx, offsetBy: 2)]) << 16)
                            | (Int(data[data.index(lenIdx, offsetBy: 3)]) << 24)
                        lenIdx = data.index(lenIdx, offsetBy: 4)
                    }
                    if length > 0 && lenIdx + length <= data.endIndex {
                        let slice = data[lenIdx..<(lenIdx + length)]
                        if let str = String(data: slice, encoding: .utf8) {
                            return str.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                }
            }
        }
        // Fallback: NSKeyedUnarchiver if archive format is used
        if let attr = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSAttributedString.self, from: data) {
            return attr.string.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func buildHandleDisplayNameCache() -> [String: String] {
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return [:] }
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor
        ]
        var map: [String: String] = [:]
        let req = CNContactFetchRequest(keysToFetch: keys)
        try? store.enumerateContacts(with: req) { c, _ in
            let name = "\(c.givenName) \(c.familyName)".trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return }
            for e in c.emailAddresses {
                map[(e.value as String).lowercased()] = name
            }
            for p in c.phoneNumbers {
                let digits = p.value.stringValue.filter { $0.isNumber }
                if digits.count >= 6 {
                    map[String(digits.suffix(8))] = name
                }
            }
        }
        return map
    }

    private static func resolveHandleLabel(_ handle: String, cache: [String: String]) -> String {
        if handle == "Me" || handle == "Unknown" || cache.isEmpty { return handle }
        if let name = cache[handle.lowercased()] { return "\(name) (\(handle))" }
        let digits = handle.filter { $0.isNumber }
        if digits.count >= 6, let name = cache[String(digits.suffix(8))] {
            return "\(name) (\(handle))"
        }
        return handle
    }

    private static func msgFileSize(_ bytes: Int64) -> String {
        if bytes <= 0 { return "" }
        if bytes >= 1024 * 1024 { return String(format: "%.1f MB", Double(bytes) / 1_048_576.0) }
        if bytes >= 1024 { return "\(bytes / 1024) KB" }
        return "\(bytes) B"
    }

    static func messagesQuerySQLite(filter rawFilter: String, limit: Int, tag: String = "") -> (ok: Bool, payload: String, summary: String, imageURLs: [URL], error: String) {
        let parsed = parseMessageFlags(spec: rawFilter, tag: tag)
        let filter = parsed.cleanSpec
        let wantImages = parsed.flags.contains("images") || parsed.flags.contains("image") || parsed.flags.contains("img")
        let disableOCR = parsed.flags.contains("no-ocr") || parsed.flags.contains("noocr")
        let doOCR = !disableOCR

        let dbPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path
        guard FileManager.default.isReadableFile(atPath: dbPath) else {
            return (false, "", "", [], "Messages history requires Full Disk Access (System Settings > Privacy & Security > Full Disk Access > enable Clip Dump/Terminal). Drafts & sends work without it.")
        }
        let safeFilter = filter.replacingOccurrences(of: "'", with: "''")
        let whereClause = safeFilter.isEmpty ? "" : "AND (m.text LIKE '%\(safeFilter)%' OR h.id LIKE '%\(safeFilter)%')"
        let rowSep = "\u{001E}"
        let colSep = "\u{001F}"
        let sql = """
        SELECT m.ROWID,
               datetime(m.date/1000000000 + strftime('%s','2001-01-01'), 'unixepoch', 'localtime'),
               CASE WHEN m.is_from_me=1 THEN 'Me' ELSE COALESCE(h.id,'Unknown') END,
               REPLACE(REPLACE(COALESCE(m.text,''), char(10), ' '), char(13), ' '),
               CASE WHEN (m.text IS NULL OR m.text = '') AND m.attributedBody IS NOT NULL THEN hex(m.attributedBody) ELSE '' END,
               COALESCE(m.cache_has_attachments, 0)
        FROM message m
        LEFT JOIN handle h ON m.handle_id = h.ROWID
        WHERE ((m.text IS NOT NULL AND m.text != '') OR m.attributedBody IS NOT NULL OR m.cache_has_attachments = 1) \(whereClause)
        ORDER BY m.date DESC
        LIMIT \(max(1, min(50, limit)));
        """
        let res = runProcess("/usr/bin/sqlite3", args: ["-readonly", "-separator", colSep, "-newline", rowSep, dbPath, sql], timeout: 10)
        guard res.ok else {
            return (false, "", "", [], "Messages read blocked (enable Full Disk Access): \(res.err)")
        }

        struct MsgRow {
            let rowId: String
            let dateStr: String
            let sender: String
            let text: String
            let hasAttachments: Bool
        }

        var rows: [MsgRow] = []
        var attachMsgIds: [String] = []
        let handleCache = buildHandleDisplayNameCache()

        for rawRow in res.out.components(separatedBy: rowSep) {
            let row = rawRow.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !row.isEmpty else { continue }
            let cols = row.components(separatedBy: colSep)
            guard cols.count >= 6 else { continue }
            let rowId = cols[0].trimmingCharacters(in: .whitespaces)
            let dateStr = cols[1]
            let sender = resolveHandleLabel(cols[2], cache: handleCache)
            var text = cols[3].trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty && !cols[4].isEmpty {
                text = decodeAttributedBodyHex(cols[4]).replacingOccurrences(of: "\n", with: " ")
            }
            let hasAtt = (cols[5].trimmingCharacters(in: .whitespaces) == "1")
            if text.isEmpty && !hasAtt { continue }
            if hasAtt && Int64(rowId) != nil { attachMsgIds.append(rowId) }
            rows.append(MsgRow(rowId: rowId, dateStr: dateStr, sender: sender, text: text, hasAttachments: hasAtt))
        }

        struct AttInfo {
            let filename: String
            let mime: String
            let transferName: String
            let totalBytes: Int64
        }
        var attByMsg: [String: [AttInfo]] = [:]
        if !attachMsgIds.isEmpty {
            let idList = attachMsgIds.joined(separator: ",")
            let attSQL = """
            SELECT maj.message_id,
                   COALESCE(a.filename, ''),
                   COALESCE(a.mime_type, ''),
                   COALESCE(a.transfer_name, ''),
                   COALESCE(a.total_bytes, 0)
            FROM message_attachment_join maj
            JOIN attachment a ON maj.attachment_id = a.ROWID
            WHERE maj.message_id IN (\(idList));
            """
            let attRes = runProcess("/usr/bin/sqlite3", args: ["-readonly", "-separator", colSep, "-newline", rowSep, dbPath, attSQL], timeout: 10)
            if attRes.ok {
                for rawRow in attRes.out.components(separatedBy: rowSep) {
                    let row = rawRow.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !row.isEmpty else { continue }
                    let cols = row.components(separatedBy: colSep)
                    guard cols.count >= 5 else { continue }
                    let info = AttInfo(
                        filename: cols[1],
                        mime: cols[2],
                        transferName: cols[3],
                        totalBytes: Int64(cols[4].trimmingCharacters(in: .whitespaces)) ?? 0
                    )
                    attByMsg[cols[0].trimmingCharacters(in: .whitespaces), default: []].append(info)
                }
            }
        }

        var lines: [String] = []
        var exportedImages: [URL] = []
        var ocrUsedCount = 0
        var pdfUsedCount = 0

        for r in rows {
            let bodyText = r.text.isEmpty ? "*(attachment)*" : String(r.text.prefix(320))
            var entry = "- [\(r.dateStr)] **\(r.sender)**: \(bodyText)"
            if let atts = attByMsg[r.rowId], !atts.isEmpty {
                for a in atts {
                    let expanded = (a.filename as NSString).expandingTildeInPath
                    let url = URL(fileURLWithPath: expanded)
                    let displayName = a.transferName.isEmpty ? url.lastPathComponent : a.transferName
                    let sizeLabel = msgFileSize(a.totalBytes)
                    let meta = [a.mime, sizeLabel].filter { !$0.isEmpty }.joined(separator: " · ")
                    let isImg = isImageFile(url) || a.mime.lowercased().hasPrefix("image/")
                    let isPdf = isPDFFile(url) || a.mime.lowercased() == "application/pdf"
                    var attLine = "\n  - 📎 `\(displayName)`" + (meta.isEmpty ? "" : " (\(meta))")

                    let readable = !a.filename.isEmpty && FileManager.default.isReadableFile(atPath: expanded)
                    let underLimit = a.totalBytes <= 0 || a.totalBytes <= msgMediaMaxBytes
                    if readable && underLimit {
                        if isImg {
                            if wantImages && exportedImages.count < msgMaxOCRImages {
                                exportedImages.append(url)
                            }
                            if doOCR && ocrUsedCount < msgMaxOCRImages {
                                ocrUsedCount += 1
                                let ocr = extractImageOCRText(from: url).trimmingCharacters(in: .whitespacesAndNewlines)
                                if !ocr.isEmpty {
                                    let flat = String(ocr.prefix(1200)).replacingOccurrences(of: "\n", with: " | ")
                                    attLine += " · OCR: \"\(flat)\""
                                } else {
                                    attLine += " *(no text detected)*"
                                }
                            }
                        } else if isPdf && doOCR && pdfUsedCount < msgMaxPDFs {
                            pdfUsedCount += 1
                            let pdf = extractPDFText(from: url, pageRange: 1...3)
                            let txt = pdf.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !txt.isEmpty {
                                let flat = String(txt.prefix(1200)).replacingOccurrences(of: "\n", with: " | ")
                                attLine += " · PDF (p1–3/\(pdf.pageCount)): \"\(flat)\""
                            }
                        }
                    } else if !readable && isImg {
                        attLine += " *(file unavailable locally)*"
                    }
                    entry += attLine
                }
            }
            lines.append(entry)
        }

        let label = filter.isEmpty ? "latest \(limit)" : "search '\(filter)'"
        var footer = ""
        if !exportedImages.isEmpty {
            footer = "\n\n*(Copied \(exportedImages.count) image attachment(s) alongside text to pasteboard.)*"
        }
        let summaryParts = ["\(lines.count) msg(s)"]
            + (ocrUsedCount > 0 ? ["\(ocrUsedCount) OCR"] : [])
            + (!exportedImages.isEmpty ? ["\(exportedImages.count) img"] : [])
        return (true, "# MESSAGES (\(label) · \(lines.count))\nSource: dump-src\n\n\(lines.isEmpty ? "(no messages found)" : lines.joined(separator: "\n"))\(footer)", summaryParts.joined(separator: " · "), exportedImages, "")
    }
}
