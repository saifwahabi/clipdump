import Foundation
import AppKit

final class ClipboardSourceStore {
    let path: URL
    var sources: [String: [String: Any]] = [:]

    init(root: URL) {
        self.path = root.appendingPathComponent(sourcesStateFile)
        load()
    }

    func load() {
        guard FileManager.default.fileExists(atPath: path.path),
              let data = try? Data(contentsOf: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let s = json["sources"] as? [String: [String: Any]] else {
            sources = [:]
            return
        }
        self.sources = s
    }

    func save() {
        try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let payload: [String: Any] = ["sources": sources]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: path)
        }
    }

    func recordSeen(source: String) -> Bool {
        let name = source.trimmingCharacters(in: CharacterSet.whitespaces).isEmpty ? "unknown" : source.trimmingCharacters(in: CharacterSet.whitespaces)
        let now = ISO8601DateFormatter().string(from: Date())
        var entry = sources[name] ?? [
            "enabled": true,
            "count": 0,
            "first_seen": now,
            "last_seen": now
        ]
        let currentCount = entry["count"] as? Int ?? 0
        entry["count"] = currentCount + 1
        entry["last_seen"] = now
        sources[name] = entry
        save()
        return entry["enabled"] as? Bool ?? true
    }

    func setEnabled(_ source: String, _ enabled: Bool) {
        let name = source.trimmingCharacters(in: CharacterSet.whitespaces).isEmpty ? "unknown" : source.trimmingCharacters(in: CharacterSet.whitespaces)
        var entry = sources[name] ?? [
            "count": 0,
            "first_seen": ISO8601DateFormatter().string(from: Date()),
            "last_seen": ISO8601DateFormatter().string(from: Date())
        ]
        entry["enabled"] = enabled
        sources[name] = entry
        save()
    }

    func sortedSources() -> [(String, [String: Any])] {
        return sources.sorted {
            let c0 = ($0.value["count"] as? Int) ?? 0
            let c1 = ($1.value["count"] as? Int) ?? 0
            if c0 != c1 { return c0 > c1 }
            return $0.key.lowercased() < $1.key.lowercased()
        }
    }
}

func canonicalSourceName(_ rawName: String, bundleId: String = "") -> String {
    let lowName = rawName.lowercased()
    let lowBundle = bundleId.lowercased()

    if lowName.contains("dump-src") || lowBundle.contains("dump-src") { return "dump-src" }
    if lowName.contains("code") || lowBundle.contains("vscode") || lowBundle.contains("com.microsoft.vscode") { return "VS Code" }
    if lowName.contains("cursor") || lowBundle.contains("todesktop.230313mzl4w4u92") { return "Cursor" }
    if lowName.contains("zed") || lowBundle.contains("dev.zed.zed") { return "Zed" }
    if lowName.contains("obsidian") || lowBundle.contains("md.obsidian") { return "Obsidian" }
    if lowName.contains("ghostty") || lowBundle.contains("com.mitchellh.ghostty") { return "Ghostty" }
    if lowName.contains("warp") || lowBundle.contains("dev.warp.warp-stable") { return "Warp" }
    if lowName.contains("iterm") || lowBundle.contains("com.googlecode.iterm2") { return "iTerm2" }
    if lowName.contains("terminal") || lowBundle.contains("com.apple.terminal") { return "Terminal" }
    if lowName.contains("helium") || lowBundle.contains("helium") { return "Helium" }
    if lowName.contains("arc") || lowBundle.contains("company.thebrowser.browser") { return "Arc" }
    if lowName.contains("safari") || lowBundle.contains("com.apple.safari") { return "Safari" }
    if lowName.contains("chrome") || lowBundle.contains("com.google.chrome") { return "Google Chrome" }

    if !rawName.trimmingCharacters(in: CharacterSet.whitespaces).isEmpty { return rawName.trimmingCharacters(in: CharacterSet.whitespaces) }
    if !bundleId.trimmingCharacters(in: CharacterSet.whitespaces).isEmpty { return bundleId.trimmingCharacters(in: CharacterSet.whitespaces) }
    return "unknown"
}

func detectClipboardSource(text: String = "") -> String {
    if let match = text.range(of: #"(?m)^Source:\s*([^\n]+)$"#, options: NSString.CompareOptions.regularExpression) {
        let line = String(text[match])
        let value = line.replacingOccurrences(of: #"^Source:\s*"#, with: "", options: NSString.CompareOptions.regularExpression).trimmingCharacters(in: CharacterSet.whitespaces)
        if !value.isEmpty { return canonicalSourceName(value) }
    }

    let pb = NSPasteboard.general
    if let marker = pb.string(forType: NSPasteboard.PasteboardType("org.nspasteboard.source")) {
        let trimmed = marker.trimmingCharacters(in: CharacterSet.whitespaces)
        if !trimmed.isEmpty { return canonicalSourceName(trimmed, bundleId: trimmed) }
    }

    if let app = NSWorkspace.shared.frontmostApplication {
        let name = app.localizedName ?? ""
        let bundle = app.bundleIdentifier ?? ""
        return canonicalSourceName(name, bundleId: bundle)
    }

    return "unknown"
}
