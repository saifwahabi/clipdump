import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

// MARK: - 2B. Navigation & Launcher Suite (Open Links, Maps, Web Search, Reveal, Apps, Shortcuts)

extension NativeLifeBridge {
    private static let allowedOpenSchemes: Set<String> = [
        "http", "https", "obsidian", "maps", "mailto",
        "x-apple.systempreferences", "sms", "imessage", "facetime", "tel"
    ]

    private static func openOnMain(_ url: URL, appName: String = "") -> (ok: Bool, err: String) {
        let cleanApp = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanApp.isEmpty {
            let res = runProcess("/usr/bin/open", args: ["-a", cleanApp, url.absoluteString], timeout: 10)
            return (res.ok, res.err)
        }
        var ok = false
        let block = { ok = NSWorkspace.shared.open(url) }
        if Thread.isMainThread { block() } else { DispatchQueue.main.sync { block() } }
        return (ok, ok ? "" : "macOS could not open URL")
    }

    private static func urlEncode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func openLink(spec: String, root: URL, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard var rawURL = parts.first, !rawURL.isEmpty else {
            return (false, "", "open requires `<url_or_deeplink> [| <AppName>]`")
        }
        let appName = parts.count >= 2 ? parts[1] : ""
        // Auto-prefix https:// for bare domains like "github.com/user"
        if !rawURL.contains("://") && !rawURL.hasPrefix("mailto:") && !rawURL.hasPrefix("tel:") && !rawURL.hasPrefix("sms:") && rawURL.contains(".") && !rawURL.contains(" ") {
            rawURL = "https://" + rawURL
        }
        guard let url = URL(string: rawURL), let scheme = url.scheme?.lowercased() else {
            return (false, "", "invalid URL: '\(rawURL)'")
        }
        guard allowedOpenSchemes.contains(scheme) else {
            return (false, "", "blocked URL scheme '\(scheme):' for safety")
        }
        if dryRun {
            return (true, "dry-run open: \(url.absoluteString)", "")
        }
        // Always confirm external http(s) links to guard against phishing/redirects
        if scheme == "http" || scheme == "https" {
            let host = url.host ?? "(unknown host)"
            let targetApp = appName.isEmpty ? "default browser" : appName
            let auth = authorizeAIAction(
                category: .linksAndShortcuts,
                title: L10n.t("Open External Link?", "Ouvrir ce lien externe ?"),
                subtitle: L10n.t("Host: \(host) -> \(targetApp)", "Domaine : \(host) -> \(targetApp)"),
                body: url.absoluteString,
                confirmLabel: L10n.t("Open Link", "Ouvrir"),
                allowInteractive: allowInteractive, batch: batch
            )
            guard auth.allowed else {
                return (false, "", auth.reason)
            }
        }
        let res = openOnMain(url, appName: appName)
        return res.ok ? (true, url.absoluteString, "") : (false, "", "failed to open link: \(res.err)")
    }

    static func revealInFinder(pathRaw: String, root: URL, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        var clean = pathRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        if clean.isEmpty { clean = "." }
        if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
        guard !clean.hasPrefix("/"), !clean.components(separatedBy: "/").contains("..") else {
            return (false, "", "reveal path must stay relative inside workspace")
        }
        let target = root.appendingPathComponent(clean).standardizedFileURL
        guard target.path.hasPrefix(root.standardizedFileURL.path) else {
            return (false, "", "reveal target escapes workspace")
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            return (false, "", "file/folder does not exist: \(clean)")
        }
        if dryRun { return (true, "dry-run reveal: \(clean)", "") }
        let block = { NSWorkspace.shared.activateFileViewerSelecting([target]) }
        if Thread.isMainThread { block() } else { DispatchQueue.main.sync { block() } }
        return (true, clean, "")
    }

    static func openApp(nameRaw: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let appName = nameRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        guard !appName.isEmpty else { return (false, "", "app-open requires `<AppName>`") }
        if dryRun { return (true, "dry-run launch: \(appName)", "") }
        let res = runProcess("/usr/bin/open", args: ["-a", appName], timeout: 10)
        return res.ok ? (true, "launched \(appName)", "") : (false, "", "could not open app '\(appName)': \(res.err)")
    }

    static func openMapsPlace(query: String, tag: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "maps requires `<place_or_address>`") }
        let useApple = (tag.lowercased() == "apple")
        let urlStr = useApple
            ? "maps://?q=\(urlEncode(q))"
            : "https://www.google.com/maps/search/?api=1&query=\(urlEncode(q))"
        guard let url = URL(string: urlStr) else { return (false, "", "could not encode maps URL") }
        if dryRun { return (true, "dry-run maps: \(q)", "") }
        let res = openOnMain(url)
        let provider = useApple ? "Apple Maps" : "Google Maps"
        return res.ok ? (true, "\(provider): \(q)", "") : (false, "", "failed to open \(provider): \(res.err)")
    }

    static func openMapsRoute(spec: String, tag: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let routePart = parts.first, !routePart.isEmpty else {
            return (false, "", "maps-route requires `<from> -> <to> [| transit|walk|drive]` (or just `<to>`)")
        }
        let rawMode = (parts.count >= 2 ? parts[1] : "transit").lowercased()
        let mode: String
        let appleFlag: String
        switch rawMode {
        case "walk", "walking", "pied", "marche", "w":
            mode = "walking"; appleFlag = "w"
        case "drive", "driving", "car", "voiture", "d":
            mode = "driving"; appleFlag = "d"
        default:
            mode = "transit"; appleFlag = "r"
        }

        let origin: String
        let dest: String
        if let r = routePart.range(of: "->") {
            origin = String(routePart[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            dest = String(routePart[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        } else if let r = routePart.range(of: " to ", options: .caseInsensitive) {
            origin = String(routePart[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            dest = String(routePart[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        } else if let r = routePart.range(of: " vers ", options: .caseInsensitive) {
            origin = String(routePart[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            dest = String(routePart[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        } else {
            origin = ""
            dest = routePart
        }
        guard !dest.isEmpty else { return (false, "", "maps-route destination cannot be empty") }

        let useApple = (tag.lowercased() == "apple")
        let urlStr: String
        if useApple {
            urlStr = origin.isEmpty
                ? "maps://?daddr=\(urlEncode(dest))&dirflg=\(appleFlag)"
                : "maps://?saddr=\(urlEncode(origin))&daddr=\(urlEncode(dest))&dirflg=\(appleFlag)"
        } else {
            urlStr = origin.isEmpty
                ? "https://www.google.com/maps/dir/?api=1&destination=\(urlEncode(dest))&travelmode=\(mode)"
                : "https://www.google.com/maps/dir/?api=1&origin=\(urlEncode(origin))&destination=\(urlEncode(dest))&travelmode=\(mode)"
        }
        guard let url = URL(string: urlStr) else { return (false, "", "could not encode directions URL") }
        let label = origin.isEmpty ? "-> \(dest) (\(mode))" : "\(origin) -> \(dest) (\(mode))"
        if dryRun { return (true, "dry-run route: \(label)", "") }
        let res = openOnMain(url)
        let provider = useApple ? "Apple Maps" : "Google Maps"
        return res.ok ? (true, "\(provider): \(label)", "") : (false, "", "failed to open \(provider): \(res.err)")
    }

    static func openWebSearch(spec: String, tag: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let q = parts.first, !q.isEmpty else {
            return (false, "", "web-search requires `<query> [| <AppName>] [#google|#youtube|#maps|#github|#perplexity]`")
        }
        let appName = parts.count >= 2 ? parts[1] : ""
        let engine = tag.lowercased()
        let urlStr: String
        switch engine {
        case "youtube", "yt":
            urlStr = "https://www.youtube.com/results?search_query=\(urlEncode(q))"
        case "maps", "map":
            urlStr = "https://www.google.com/maps/search/?api=1&query=\(urlEncode(q))"
        case "github", "gh":
            urlStr = "https://github.com/search?q=\(urlEncode(q))"
        case "perplexity", "pplx":
            urlStr = "https://www.perplexity.ai/search?q=\(urlEncode(q))"
        default:
            urlStr = "https://www.google.com/search?q=\(urlEncode(q))"
        }
        guard let url = URL(string: urlStr) else { return (false, "", "could not encode search URL") }
        if dryRun { return (true, "dry-run search: \(q)", "") }
        let res = openOnMain(url, appName: appName)
        return res.ok ? (true, "\(engine.isEmpty ? "google" : engine): \(q)", "") : (false, "", "web search failed: \(res.err)")
    }

    static func runAppleShortcut(nameRaw: String, inputText: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let name = nameRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        guard !name.isEmpty else { return (false, "", "shortcut requires `<ShortcutName>`") }
        if dryRun { return (true, "dry-run shortcut: \(name)", "") }
        let bodyPreview = inputText.isEmpty ? "Shortcut: \(name)" : "Shortcut: \(name)\n\nInput:\n\(inputText)"
        let auth = authorizeAIAction(
            category: .linksAndShortcuts,
            title: L10n.t("Run Apple Shortcut?", "Exécuter le raccourci Apple ?"),
            subtitle: L10n.t("Executes '\(name)' via macOS Shortcuts.", "Lance « \(name) » via Raccourcis macOS."),
            body: bodyPreview,
            confirmLabel: L10n.t("Run Shortcut", "Exécuter"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        var args = ["run", name]
        var tempURL: URL? = nil
        if !inputText.isEmpty {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("clipdump-sc-\(UUID().uuidString.prefix(8)).txt")
            do {
                try inputText.write(to: tmp, atomically: true, encoding: .utf8)
                args.append(contentsOf: ["--input-path", tmp.path])
                tempURL = tmp
            } catch {
                return (false, "", "could not prepare shortcut input: \(error.localizedDescription)")
            }
        }
        defer {
            if let tmp = tempURL { try? FileManager.default.removeItem(at: tmp) }
        }
        let res = runProcess("/usr/bin/shortcuts", args: args, timeout: 60)
        return res.ok ? (true, "ran shortcut '\(name)'", "") : (false, "", "shortcut failed: \(res.err)")
    }
}
