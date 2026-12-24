import Foundation
import AppKit
import CryptoKit

let prunedDirectories: Set<String> = [
    ".git", "node_modules", ".next", "dist", "build", ".turbo",
    ".cache", "coverage", "__pycache__", ".mypy_cache", ".pytest_cache",
    ".venv", "venv"
]

let excludedParts: Set<String> = [
    ".git", "backup", "node_modules", "dist", "build", ".next", ".turbo",
    ".cache", "coverage", "__pycache__", ".mypy_cache", ".pytest_cache"
]

let neverOverwrite: Set<String> = [
    ".env", ".env.local", ".env.production", ".env.development",
    "package-lock.json", "yarn.lock", "pnpm-lock.yaml"
]

let allowedDocExts: Set<String> = [".md", ".mdx", ".txt"]
let allowedGitSubcommands: Set<String> = ["status", "branch", "add", "commit", "checkpoint", "diff", "log"]
let sourcesStateFile = ".clipboard-router/clipboard-sources.json"
let pollInterval: TimeInterval = 0.2

extension Notification.Name {
    static let routerEventsDidChange = Notification.Name("ClipboardRouterEventsDidChange")
    static let routerWorkspacesDidChange = Notification.Name("ClipboardRouterWorkspacesDidChange")
    static let routerStateDidChange = Notification.Name("ClipboardRouterStateDidChange")
    static let routerSettingsDidChange = Notification.Name("ClipboardRouterSettingsDidChange")
    static let routerSkillsDidChange = Notification.Name("ClipboardRouterSkillsDidChange")
    static let routerPlansDidChange = Notification.Name("ClipboardRouterPlansDidChange")
}

func sha256Hex(_ string: String) -> String {
    let hash = SHA256.hash(data: Data(string.utf8))
    return hash.compactMap { String(format: "%02x", $0) }.joined()
}

func normalizeText(_ raw: String) -> String {
    // Preserve typographic dashes (-, -, -) so files containing them are never corrupted
    // or mismatched during `## @@replace:`. Dash folding happens strictly in Tier 3/4 fuzzy matching.
    return raw
        .replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
        .replacingOccurrences(of: "\u{00A0}", with: " ")
        .replacingOccurrences(of: "\u{200B}", with: "")
}

func findGitRoot(from start: URL) -> URL {
    var cur = start
    while cur.path != "/" {
        if FileManager.default.fileExists(atPath: cur.appendingPathComponent(".git").path) {
            return cur
        }
        cur = cur.deletingLastPathComponent()
    }
    return start
}

func appSupportDirectory() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    let dir = base.appendingPathComponent("ClipDump", isDirectory: true)
    let legacyDir = base.appendingPathComponent("ClipboardRouter", isDirectory: true)
    if !FileManager.default.fileExists(atPath: dir.path) && FileManager.default.fileExists(atPath: legacyDir.path) {
        try? FileManager.default.moveItem(at: legacyDir, to: dir)
    }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func parseShellArgs(_ input: String) -> [String] {
    var args: [String] = []
    var current = ""
    var inSingle = false
    var inDouble = false
    var escaped = false
    var hasToken = false

    for ch in input {
        if escaped {
            current.append(ch)
            escaped = false
            hasToken = true
            continue
        }
        if ch == "\\" && !inSingle {
            escaped = true
            hasToken = true
            continue
        }
        if ch == "\"" && !inSingle {
            inDouble.toggle()
            hasToken = true
            continue
        }
        if ch == "'" && !inDouble {
            inSingle.toggle()
            hasToken = true
            continue
        }
        if ch.isWhitespace && !inSingle && !inDouble {
            if hasToken {
                args.append(current)
                current = ""
                hasToken = false
            }
            continue
        }
        current.append(ch)
        hasToken = true
    }
    if hasToken {
        args.append(current)
    }
    return args
}

func estimateTokens(_ charCount: Int) -> Int {
    return max(1, charCount / 4)
}

func formatTokenCount(_ count: Int) -> String {
    if count >= 1_000_000 {
        return String(format: "%.1fM", Double(count) / 1_000_000.0)
    } else if count >= 1_000 {
        return String(format: "%.1fk", Double(count) / 1_000.0)
    }
    return "\(count)"
}

func isBinary(data: Data) -> Bool {
    return data.prefix(4096).contains(0)
}

struct FrameContext {
    let root: URL
    let kind: String
    let rawRest: String
    let target: String
    let anchorMode: String
    let anchor: String
    let tag: String
    let body: String
    let index: Int
    let stamp: String
    let dryRun: Bool
    let source: String

    var digest: String {
        let content = "\(kind):\(rawRest)\n\(body)"
        return String(sha256Hex(content).prefix(6))
    }
}

struct FrameOutcome {
    let ok: Bool
    let badge: String
    let target: String
    let detail: String
    let outputLog: String
    let clipboardOutput: String
    let clipboardImageURLs: [URL]
    let copiedToClipboard: Bool
    let changes: [ActionChangeItem]
    let backupId: String
    let wasNewFile: Bool

    init(
        ok: Bool,
        badge: String,
        target: String,
        detail: String,
        outputLog: String = "",
        clipboardOutput: String = "",
        clipboardImageURLs: [URL] = [],
        copiedToClipboard: Bool = false,
        changes: [ActionChangeItem] = [],
        backupId: String = "",
        wasNewFile: Bool = false
    ) {
        self.ok = ok
        self.badge = badge
        self.target = target
        self.detail = detail
        self.outputLog = outputLog
        self.clipboardOutput = clipboardOutput
        self.clipboardImageURLs = clipboardImageURLs
        self.copiedToClipboard = copiedToClipboard || !clipboardOutput.isEmpty || !clipboardImageURLs.isEmpty
        self.changes = changes
        self.backupId = backupId
        self.wasNewFile = wasNewFile
    }
}

func clipSnippet(_ text: String, maxLines: Int = 120, maxChars: Int = 4000) -> String {
    let trimmed = text.trimmingCharacters(in: .newlines)
    guard !trimmed.isEmpty else { return "" }
    let lines = trimmed.components(separatedBy: "\n")
    var result = lines.prefix(maxLines).joined(separator: "\n")
    var truncated = lines.count > maxLines
    if result.count > maxChars {
        result = String(result.prefix(maxChars))
        truncated = true
    }
    return truncated ? result + "\n…" : result
}
