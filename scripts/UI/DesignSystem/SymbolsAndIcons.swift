import Foundation
import AppKit
import QuartzCore

func makeSymbol(_ name: String, pointSize: CGFloat = 15, weight: NSFont.Weight = .medium, color: NSColor? = nil) -> NSImage? {
    guard #available(macOS 11.0, *) else { return nil }
    var image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
    if #available(macOS 12.0, *), let img = image {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        image = img.withSymbolConfiguration(config)
    }
    if let color = color, let img = image {
        let tinted = NSImage(size: img.size, flipped: false) { rect in
            img.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.isTemplate = false
        return tinted
    }
    return image
}

func abbreviateHomePath(_ path: String) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    if path == home { return "~" }
    if path.hasPrefix(home + "/") {
        return "~" + String(path.dropFirst(home.count))
    }
    return path
}

func relativeTimeString(from date: Date) -> String {
    let diff = Date().timeIntervalSince(date)
    if diff < 45 { return L10n.t("Just now", "À l'instant") }
    let fmt = RelativeDateTimeFormatter()
    fmt.locale = Locale(identifier: L10n.isFrench ? "fr" : "en")
    fmt.unitsStyle = .short
    return fmt.localizedString(for: date, relativeTo: Date())
}

private var appIconCache: [String: NSImage] = [:]
private var fileIconCache: [String: NSImage] = [:]

func cachedFileIcon(forPath path: String) -> NSImage {
    if let cached = fileIconCache[path] { return cached }
    let icon = NSWorkspace.shared.icon(forFile: path)
    fileIconCache[path] = icon
    return icon
}

func findAppIcon(named name: String) -> NSImage {
    let low = name.lowercased()
    if let cached = appIconCache[low] { return cached }
    let resolved: NSImage = {
        if let running = NSWorkspace.shared.runningApplications.first(where: { ($0.localizedName ?? "").lowercased() == low }),
           let icon = running.icon {
            return icon
        }
        let candidates = [
            "/Applications/\(name).app",
            "/System/Applications/\(name).app",
            "/System/Applications/Utilities/\(name).app",
            "\(FileManager.default.homeDirectoryForCurrentUser.path)/Applications/\(name).app"
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        if #available(macOS 12.0, *) {
            return NSWorkspace.shared.icon(for: .application)
        }
        return NSImage(named: NSImage.multipleDocumentsName) ?? NSImage()
    }()
    appIconCache[low] = resolved
    return resolved
}
