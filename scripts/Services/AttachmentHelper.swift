import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

extension NativeLifeBridge {
    static func resolveAttachmentURL(_ raw: String, root: URL) -> (url: URL?, error: String?) {
        var clean = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'`"))
        guard !clean.isEmpty else { return (nil, nil) }
        if clean.lowercased().hasPrefix("file://"), let fileURL = URL(string: clean), fileURL.isFileURL {
            clean = fileURL.path
        } else if clean.lowercased().hasPrefix("file://") {
            let stripped = String(clean.dropFirst(7))
            clean = stripped.removingPercentEncoding ?? stripped
        }
        if clean.hasPrefix("~/") {
            clean = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(String(clean.dropFirst(2))).path
        } else if clean == "~" {
            clean = FileManager.default.homeDirectoryForCurrentUser.path
        }
        let url: URL
        if clean.hasPrefix("/") {
            url = URL(fileURLWithPath: clean).standardizedFileURL
        } else {
            let rel = clean.hasPrefix("./") ? String(clean.dropFirst(2)) : clean
            url = root.appendingPathComponent(rel).standardizedFileURL
        }
        let baseName = url.lastPathComponent.lowercased()
        if baseName == ".env" || baseName.hasPrefix(".env.") {
            return (nil, "blocked secret file attachment '\(url.lastPathComponent)'")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return (nil, "attachment not found: \(clean)")
        }
        if isDir.boolValue {
            return (nil, "attachment cannot be a directory: \(clean)")
        }
        return (url, nil)
    }

    static func extractAttachmentsAndBody(
        spec: String,
        body: String,
        root: URL,
        specMinParts: Int
    ) -> (parts: [String], cleanBody: String, attachments: [URL], error: String?) {
        let allParts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let keptParts = Array(allParts.prefix(specMinParts))
        var rawAttachTokens: [String] = []

        if allParts.count > specMinParts {
            for extra in allParts.dropFirst(specMinParts) {
                for tok in extra.components(separatedBy: ",") {
                    let t = tok.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { rawAttachTokens.append(t) }
                }
            }
        }

        let lines = body.components(separatedBy: "\n")
        var bodyStart = 0
        var sawAttachLine = false
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if sawAttachLine {
                    bodyStart = idx + 1
                    continue
                }
                bodyStart = idx + 1
                continue
            }
            if let colon = trimmed.firstIndex(of: ":") {
                let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                if ["attach", "attachment", "attachments", "file", "piece-jointe", "pièce-jointe", "pj"].contains(key) {
                    let val = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    if !val.isEmpty {
                        rawAttachTokens.append(val)
                    }
                    sawAttachLine = true
                    bodyStart = idx + 1
                    continue
                }
            }
            break
        }

        let cleanBody = bodyStart < lines.count
            ? lines[bodyStart...].joined(separator: "\n").trimmingCharacters(in: .newlines)
            : ""

        var resolved: [URL] = []
        var seen = Set<String>()
        for tok in rawAttachTokens {
            let r = resolveAttachmentURL(tok, root: root)
            if let err = r.error {
                return (keptParts, cleanBody, [], err)
            }
            if let u = r.url, !seen.contains(u.path) {
                seen.insert(u.path)
                resolved.append(u)
            }
        }
        return (keptParts, cleanBody, resolved, nil)
    }

    static func formatAttachmentPreview(_ urls: [URL]) -> String {
        guard !urls.isEmpty else { return "" }
        let fm = FileManager.default
        let bcf = ByteCountFormatter()
        bcf.countStyle = .file
        let rows = urls.map { u -> String in
            let size = (try? fm.attributesOfItem(atPath: u.path)[.size] as? Int64) ?? 0
            return "  • \(u.lastPathComponent) (\(bcf.string(fromByteCount: size)))"
        }
        return "Attachments (\(urls.count)):\n" + rows.joined(separator: "\n")
    }

    static func mailAttachmentAppleScript(_ urls: [URL], varName: String, bodyIsEmpty: Bool) -> String {
        guard !urls.isEmpty else { return "" }
        let pos = bodyIsEmpty ? "at the end of content of \(varName)" : "at after the last paragraph"
        let lines = urls.map { u in
            let ep = escapeAppleScriptString(u.path)
            return "make new attachment with properties {file name:(POSIX file \"\(ep)\")} \(pos)"
        }
        if bodyIsEmpty {
            return lines.joined(separator: "\n            ")
        }
        return "tell content of \(varName)\n                \(lines.joined(separator: "\n                "))\n            end tell"
    }

}
