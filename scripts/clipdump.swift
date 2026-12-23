// ./scripts/clipdump.swift
// Compile CLI: swiftc -O scripts/clipdump.swift scripts/life.swift -o bin/clipdump
// Build .app:  ./scripts/build-app.sh

import Foundation
import AppKit
import UniformTypeIdentifiers
import Carbon
import CryptoKit
import PDFKit
import Vision
import QuartzCore
import EventKit

// MARK: - 1. Global Configurations & State Palette

let iconDefaultColor = NSColor.white
let iconPausedColor  = NSColor.white.withAlphaComponent(0.35)

enum RouterState: String {
    case normal   // Blue: Active monitoring (Default state)
    case paused   // White: Not active / standby
    case running  // Teal-Cyan (between blue & green): Running shell command
    case success  // Green: Action executed successfully on disk
    case copied   // Purple: Content copied to clipboard (read, filetree, grep, dump-src)
    case error    // Red: Action error / rejected
    case ignored  // Yellow: Not accepted / denied source / unrouted text

    var displayTitle: String {
        switch self {
        case .normal:  return "Watching"
        case .paused:  return "Paused"
        case .running: return "Running"
        case .success: return "Written"
        case .copied:  return "Copied"
        case .error:   return "Error"
        case .ignored: return "Ignored"
        }
    }
}

enum ActionColorChoice: String, Codable, CaseIterable {
    case cyan = "cyan"
    case blue = "blue"
    case purple = "purple"
    case emerald = "emerald"
    case amber = "amber"
    case coral = "coral"

    var displayTitle: String {
        switch self {
        case .cyan:    return L10n.t("Luminous Cyan-Teal", "Cyan-Turquoise Lumineux")
        case .blue:    return L10n.t("Electric Gemini Blue", "Bleu Électrique Gemini")
        case .purple:  return L10n.t("Radiant Purple", "Violet Rayonnant")
        case .emerald: return L10n.t("Emerald Green", "Vert Émeraude")
        case .amber:   return L10n.t("Amber Gold", "Or Ambré")
        case .coral:   return L10n.t("Coral Pink", "Rose Corail")
        }
    }

    var color: NSColor {
        switch self {
        case .cyan:    return NSColor(srgbRed: 0.14, green: 0.80, blue: 0.76, alpha: 1.0)
        case .blue:    return NSColor(srgbRed: 0.28, green: 0.58, blue: 1.00, alpha: 1.0)
        case .purple:  return NSColor(srgbRed: 0.74, green: 0.38, blue: 1.00, alpha: 1.0)
        case .emerald: return NSColor(srgbRed: 0.22, green: 0.86, blue: 0.48, alpha: 1.0)
        case .amber:   return NSColor(srgbRed: 1.00, green: 0.72, blue: 0.18, alpha: 1.0)
        case .coral:   return NSColor(srgbRed: 1.00, green: 0.38, blue: 0.48, alpha: 1.0)
        }
    }
}

func colorForState(_ state: RouterState) -> NSColor {
    switch state {
    case .normal:
        return NSColor(srgbRed: 0.28, green: 0.58, blue: 1.0, alpha: 1.0)  // Electric Gemini Blue (Default)
    case .paused:
        return NSColor(srgbRed: 0.82, green: 0.85, blue: 0.92, alpha: 1.0) // Luminous Silver-White (Standby)
    case .running:
        return CommandSettingsStore.shared.settings.actionColor.color       // Configurable Action Color
    case .success:
        return NSColor(srgbRed: 0.22, green: 0.86, blue: 0.48, alpha: 1.0) // Luminous Emerald Green (Disk Write)
    case .copied:
        return NSColor(srgbRed: 0.74, green: 0.38, blue: 1.0, alpha: 1.0)  // Radiant Purple (In Clipboard)
    case .error:
        return NSColor(srgbRed: 1.00, green: 0.28, blue: 0.32, alpha: 1.0) // Soft Ruby Red (Error)
    case .ignored:
        return NSColor(srgbRed: 1.00, green: 0.80, blue: 0.18, alpha: 1.0) // Radiant Amber Yellow (Ignored)
    }
}

func thinkingPulseColors() -> (low: NSColor, high: NSColor) {
    // Unmistakable greenish-blue pulse (aqua-teal <-> bright mint-emerald)
    let low = NSColor(srgbRed: 0.05, green: 0.78, blue: 0.85, alpha: 1.0)
    let high = NSColor(srgbRed: 0.14, green: 0.96, blue: 0.54, alpha: 1.0)
    return (low, high)
}

func applyFadeTransition(to layer: CALayer, duration: TimeInterval = 0.28, key: String = "clipdump.colorFade") {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    let transition = CATransition()
    transition.type = .fade
    transition.duration = duration
    transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    transition.isRemovedOnCompletion = true
    layer.add(transition, forKey: key)
}

func animateLayerBackground(_ layer: CALayer, to color: NSColor, duration: TimeInterval = 0.30) {
    layer.removeAnimation(forKey: "clipdump.bgPulse")
    let target = color.cgColor
    let current = layer.presentation()?.backgroundColor ?? layer.backgroundColor
    if current == target { return }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let from = current {
        let anim = CABasicAnimation(keyPath: "backgroundColor")
        anim.fromValue = from
        anim.toValue = target
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(anim, forKey: "clipdump.bgColor")
    }
    layer.backgroundColor = target
    CATransaction.commit()
}

func startLayerThinkingPulse(_ layer: CALayer) {
    let pair = thinkingPulseColors()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.backgroundColor = pair.low.cgColor
    layer.removeAnimation(forKey: "clipdump.bgColor")
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let pulse = CABasicAnimation(keyPath: "backgroundColor")
        pulse.fromValue = pair.low.cgColor
        pulse.toValue = pair.high.cgColor
        pulse.duration = 0.46
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(pulse, forKey: "clipdump.bgPulse")
    }
    CATransaction.commit()
}

final class TrayIconCache {
    static let shared = TrayIconCache()
    private var cache: [String: NSImage] = [:]
    private let queue = DispatchQueue(label: "clipdump.icon.cache")

    func entry(for color: NSColor, keyPrefix: String, canvasEdge: CGFloat = 18) -> (key: String, image: NSImage) {
        let edgeKey = Int(canvasEdge.rounded())
        let key: String
        if let rgb = color.usingColorSpace(.sRGB) {
            key = "\(keyPrefix)-\(edgeKey)-\(Int(rgb.redComponent * 1000))-\(Int(rgb.greenComponent * 1000))-\(Int(rgb.blueComponent * 1000))"
        } else {
            key = "\(keyPrefix)-\(edgeKey)"
        }
        let img = queue.sync { () -> NSImage in
            if let existing = cache[key] { return existing }
            let rendered = makeLuminousTrayIcon(color: color, canvasEdge: canvasEdge)
            cache[key] = rendered
            return rendered
        }
        return (key, img)
    }

    func entry(for state: RouterState, canvasEdge: CGFloat = 18) -> (key: String, image: NSImage) {
        return entry(for: colorForState(state), keyPrefix: state.rawValue, canvasEdge: canvasEdge)
    }

    func pulsePair(canvasEdge: CGFloat = 18) -> (low: (key: String, image: NSImage), high: (key: String, image: NSImage)) {
        let pair = thinkingPulseColors()
        return (
            entry(for: pair.low, keyPrefix: "pulse-low", canvasEdge: canvasEdge),
            entry(for: pair.high, keyPrefix: "pulse-high", canvasEdge: canvasEdge)
        )
    }

    func icon(for state: RouterState, canvasEdge: CGFloat = 18) -> NSImage {
        return entry(for: state, canvasEdge: canvasEdge).image
    }

    func clear() {
        queue.sync { cache.removeAll() }
    }
}

final class TrayIconView: NSView {
    private let iconLayer = CALayer()
    private let pulseLayer = CALayer()
    private var lastKey: String = ""
    private var isPulsing = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        iconLayer.contentsGravity = .resizeAspect
        iconLayer.isOpaque = false
        pulseLayer.contentsGravity = .resizeAspect
        pulseLayer.isOpaque = false
        pulseLayer.opacity = 0
        layer?.addSublayer(iconLayer)
        layer?.addSublayer(pulseLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { return nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.frame = bounds
        pulseLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        iconLayer.contentsScale = scale
        pulseLayer.contentsScale = scale
    }

    func setThinkingPulse(canvasEdge: CGFloat) {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let pair = TrayIconCache.shared.pulsePair(canvasEdge: canvasEdge)
        let pulseKey = "thinking-pulse-\(Int(canvasEdge.rounded()))"
        guard !isPulsing || lastKey != pulseKey else { return }
        isPulsing = true
        lastKey = pulseKey

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if iconLayer.contents != nil {
            applyFadeTransition(to: iconLayer, duration: 0.22, key: "clipdump.iconFade")
        }
        iconLayer.contentsScale = scale
        iconLayer.contents = pair.low.image.layerContents(forContentsScale: scale)
        pulseLayer.contentsScale = scale
        pulseLayer.contents = pair.high.image.layerContents(forContentsScale: scale)
        pulseLayer.removeAnimation(forKey: "clipdump.thinkingOpacity")
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pulseLayer.opacity = 0.5
        } else {
            pulseLayer.opacity = 0.25
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = 0.25
            anim.toValue = 1.0
            anim.duration = 0.46
            anim.autoreverses = true
            anim.repeatCount = .infinity
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulseLayer.add(anim, forKey: "clipdump.thinkingOpacity")
        }
        CATransaction.commit()
    }

    func setIcon(_ image: NSImage, cacheKey: String, animated: Bool = true, duration: TimeInterval = 0.28) {
        let wasPulsing = isPulsing
        if isPulsing {
            isPulsing = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pulseLayer.removeAnimation(forKey: "clipdump.thinkingOpacity")
            pulseLayer.opacity = 0.0
            CATransaction.commit()
        }
        guard wasPulsing || cacheKey != lastKey || iconLayer.contents == nil else { return }
        let hadPrevious = iconLayer.contents != nil
        lastKey = cacheKey
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let newContents = image.layerContents(forContentsScale: scale)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animated && hadPrevious {
            applyFadeTransition(to: iconLayer, duration: duration, key: "clipdump.iconFade")
        }
        iconLayer.contentsScale = scale
        iconLayer.contents = newContents
        CATransaction.commit()
    }
}

// Pruning (Build artifacts skipped; user dot-folders like .obsidian stay 100% visible)
let prunedDirectories: Set<String> = [
    ".git", "node_modules", ".next", "dist", "build", ".turbo",
    ".cache", "coverage", "__pycache__", ".mypy_cache", ".pytest_cache",
    ".venv", "venv"
]

let imageExts: Set<String> = [
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".bmp", ".tiff"
]

let pdfExts: Set<String> = [".pdf"]

let binaryExts: Set<String> = [
    ".ico", ".icns",
    ".zip", ".gz", ".tar", ".rar", ".7z", ".bz2", ".xz",
    ".exe", ".dll", ".so", ".dylib", ".bin", ".o", ".a", ".class",
    ".woff", ".woff2", ".ttf", ".otf", ".eot",
    ".mp3", ".mp4", ".wav", ".ogg", ".webm", ".mov", ".avi",
    ".sqlite", ".db"
]

func isImageFile(_ url: URL) -> Bool {
    return imageExts.contains("." + url.pathExtension.lowercased())
}

func isPDFFile(_ url: URL) -> Bool {
    return pdfExts.contains("." + url.pathExtension.lowercased())
}

func recognizeTextFromCGImage(_ cgImage: CGImage) -> String {
    guard #available(macOS 10.15, *) else { return "" }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    do {
        try handler.perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    } catch {
        return ""
    }
}

func extractImageOCRText(from url: URL) -> String {
    guard let img = NSImage(contentsOf: url) else { return "" }
    var rect = CGRect(origin: .zero, size: img.size)
    guard let cgImage = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return "" }
    return recognizeTextFromCGImage(cgImage)
}

func imageMetadataAndPNGData(for url: URL) -> (pngData: Data?, dimensions: String) {
    guard let img = NSImage(contentsOf: url) else { return (nil, "") }
    let rep = img.representations.first
    let w = (rep?.pixelsWide ?? 0) > 0 ? rep!.pixelsWide : Int(img.size.width)
    let h = (rep?.pixelsHigh ?? 0) > 0 ? rep!.pixelsHigh : Int(img.size.height)
    let dimStr = (w > 0 && h > 0) ? "\(w)x\(h)" : ""

    if url.pathExtension.lowercased() == "png", let raw = try? Data(contentsOf: url) {
        return (raw, dimStr)
    }
    if let tiff = img.tiffRepresentation,
       let bitmap = NSBitmapImageRep(data: tiff),
       let png = bitmap.representation(using: .png, properties: [:]) {
        return (png, dimStr)
    }
    return (try? Data(contentsOf: url), dimStr)
}

func extractPDFText(from url: URL, pageRange: ClosedRange<Int>? = nil) -> (text: String, pageCount: Int, usedOCR: Bool) {
    guard let doc = PDFDocument(url: url) else {
        return ("[UNREADABLE PDF]", 0, false)
    }
    let totalPages = doc.pageCount
    guard totalPages > 0 else { return ("[EMPTY PDF]", 0, false) }

    let startPage = max(1, pageRange?.lowerBound ?? 1)
    let endPage = min(totalPages, pageRange?.upperBound ?? totalPages)
    guard startPage <= endPage else { return ("", totalPages, false) }

    var sections: [String] = []
    var ocrPages = 0
    var usedOCR = false

    for pNum in startPage...endPage {
        guard let page = doc.page(at: pNum - 1) else { continue }
        var pageText = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if pageText.isEmpty && ocrPages < 25 {
            let thumb = page.thumbnail(of: NSSize(width: 1600, height: 2200), for: .mediaBox)
            var rect = CGRect(origin: .zero, size: thumb.size)
            if let cgImage = thumb.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                let ocr = recognizeTextFromCGImage(cgImage).trimmingCharacters(in: .whitespacesAndNewlines)
                if !ocr.isEmpty {
                    pageText = ocr
                    usedOCR = true
                }
            }
            ocrPages += 1
        }

        if totalPages > 1 {
            sections.append("--- Page \(pNum)/\(totalPages) ---\n\(pageText.isEmpty ? "[no text on page]" : pageText)")
        } else {
            sections.append(pageText.isEmpty ? "[no selectable text in PDF]" : pageText)
        }
    }

    return (sections.joined(separator: "\n\n"), totalPages, usedOCR)
}

func makeImagePasteboardItem(for url: URL) -> NSPasteboardItem {
    let item = NSPasteboardItem()
    item.setString(url.absoluteString, forType: .fileURL)
    let info = imageMetadataAndPNGData(for: url)
    if let png = info.pngData {
        item.setData(png, forType: .png)
    }
    return item
}

func writeDumpToPasteboard(text: String?, imageURLs: [URL]) {
    let pb = NSPasteboard.general
    pb.clearContents()

    let cleanText = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if cleanText.isEmpty && !imageURLs.isEmpty {
        if imageURLs.count == 1, let first = imageURLs.first {
            pb.writeObjects([makeImagePasteboardItem(for: first)])
        } else {
            pb.writeObjects(imageURLs.map { $0 as NSURL })
        }
        return
    }

    if !cleanText.isEmpty && imageURLs.isEmpty {
        pb.setString(cleanText, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        return
    }

    if !cleanText.isEmpty && !imageURLs.isEmpty {
        let textItem = NSPasteboardItem()
        textItem.setString(cleanText, forType: .string)
        textItem.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))

        var objects: [NSPasteboardWriting] = [textItem]
        if imageURLs.count == 1, let first = imageURLs.first {
            objects.append(makeImagePasteboardItem(for: first))
        } else {
            objects.append(contentsOf: imageURLs.map { $0 as NSURL })
        }
        pb.writeObjects(objects)
    }
}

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

// MARK: - 2. Terminal Styling & Diagnostics

struct Ansi {
    let enabled: Bool
    private func wrap(_ code: String, _ text: String) -> String {
        guard enabled else { return text }
        return "\u{001B}[\(code)m\(text)\u{001B}[0m"
    }
    func dim(_ t: String) -> String { wrap("2", t) }
    func bold(_ t: String) -> String { wrap("1", t) }
    func cyan(_ t: String) -> String { wrap("36", t) }
    func green(_ t: String) -> String { wrap("32", t) }
    func yellow(_ t: String) -> String { wrap("33", t) }
    func red(_ t: String) -> String { wrap("31", t) }
    func magenta(_ t: String) -> String { wrap("35", t) }
    func blue(_ t: String) -> String { wrap("34", t) }
}

var ui = Ansi(enabled: ProcessInfo.processInfo.environment["NO_COLOR"] == nil && isatty(STDOUT_FILENO) != 0)

func timestamp() -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f.string(from: Date())
}

func logBanner(_ title: String, subtitle: String = "") {
    let sub = subtitle.isEmpty ? "" : "  \(ui.dim(subtitle))"
    print("\n\(ui.cyan("╭─")) \(ui.bold(ui.cyan(title)))\(sub)")
}

func logFooter(ok: Int, err: Int, dryRun: Bool) {
    let mode = dryRun ? ui.yellow(" [dry-run]") : ""
    let okPart = ui.green("✓ \(ok) ok")
    let errPart = err > 0 ? ui.red("✖ \(err) err") : ui.dim("0 err")
    print("\(ui.cyan("╰─")) \(okPart)  \(ui.dim("·"))  \(errPart)\(mode)")
}

func logActionOk(badge: String, target: String, detail: String = "") {
    let color = ["NEW", "UPDATE", "OK", "GIT", "MOVE"].contains(badge) ? ui.green : (badge == "DELETE" ? ui.yellow : ui.blue)
    let pill = color("[\(badge.padding(toLength: 6, withPad: " ", startingAt: 0))]")
    let det = detail.isEmpty ? "" : "  \(ui.dim(detail))"
    print("\(ui.cyan("│"))  \(pill) \(ui.bold(target))\(det)")
}

func logActionErr(index: Int, digest: String, msg: String) {
    let tag = ui.dim("#\(index)·\(digest)")
    FileHandle.standardError.write(Data("\(ui.cyan("│"))  \(ui.red("[ERROR ]")) \(tag) \(ui.red(msg))\n".utf8))
}

func logIgnored(preview: String, source: String = "", reason: String = "no `@@<action>` frames found") {
    let srcPart = source.isEmpty ? "" : "  \(ui.magenta("src=\(source)"))"
    FileHandle.standardError.write(Data("\(ui.yellow("∅ ignored")) \(ui.dim(reason))\(srcPart)  \(ui.dim("head=\(preview)"))\n".utf8))
}

// MARK: - 3. Core Utilities & Icon Rendering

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

func makeLuminousTrayIcon(color: NSColor, canvasEdge: CGFloat = 18) -> NSImage {
    let canvasSize = NSSize(width: canvasEdge, height: canvasEdge)
    let img = NSImage(size: canvasSize, flipped: false) { rect in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let s = rect.width / 18.0

        // Filled clipboard board
        let boardRect = CGRect(x: 3.5 * s, y: 1.8 * s, width: 11.0 * s, height: 12.6 * s)
        let board = CGPath(roundedRect: boardRect, cornerWidth: 2.0 * s, cornerHeight: 2.0 * s, transform: nil)

        // Cutout gap separating the top clip from the board
        let cutoutRect = CGRect(x: 5.3 * s, y: 12.6 * s, width: 7.4 * s, height: 3.2 * s)
        let cutout = CGPath(roundedRect: cutoutRect, cornerWidth: 1.4 * s, cornerHeight: 1.4 * s, transform: nil)

        // Top clipboard clip tab
        let clipRect = CGRect(x: 6.2 * s, y: 13.5 * s, width: 5.6 * s, height: 2.5 * s)
        let clipPath = CGPath(roundedRect: clipRect, cornerWidth: 1.1 * s, cornerHeight: 1.1 * s, transform: nil)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let topColor = color.blended(withFraction: 0.30, of: .white)?.cgColor ?? color.cgColor
        let bottomColor = color.blended(withFraction: 0.12, of: .black)?.cgColor ?? color.cgColor
        let grad = CGGradient(colorsSpace: colorSpace, colors: [topColor, bottomColor] as CFArray, locations: [0.0, 1.0])

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 2.4 * s, color: color.withAlphaComponent(0.55).cgColor)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)

        ctx.saveGState()
        ctx.addPath(board)
        ctx.clip()
        if let grad = grad {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 9 * s, y: 16.0 * s), end: CGPoint(x: 9 * s, y: 1.8 * s), options: [])
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setBlendMode(.destinationOut)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.addPath(cutout)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()
        if let grad = grad {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 9 * s, y: 16.0 * s), end: CGPoint(x: 9 * s, y: 1.8 * s), options: [])
        }
        ctx.restoreGState()

        ctx.endTransparencyLayer()
        ctx.restoreGState()
        return true
    }
    img.isTemplate = false
    return img
}

final class RouterSoundPlayer {
    static let shared = RouterSoundPlayer()

    private var sounds: [RouterState: NSSound] = [:]
    private var lastState: RouterState?
    private var lastPlayedAt: TimeInterval = 0

    init() {
        let mapping: [(RouterState, String)] = [
            (.running, "Tink"),
            (.success, "Glass"),
            (.copied,  "Pop"),
            (.error,   "Basso")
        ]
        for (state, name) in mapping {
            if let s = NSSound(named: NSSound.Name(name)) {
                s.volume = state == .running ? 0.65 : 0.75
                sounds[state] = s
            }
        }
    }

    func play(for state: RouterState) {
        guard CommandSettingsStore.shared.settings.soundEnabled else { return }
        guard state == .running || state == .success || state == .copied || state == .error else { return }

        let now = CACurrentMediaTime()
        if lastState == state && (now - lastPlayedAt) < 0.6 {
            return
        }
        lastState = state
        lastPlayedAt = now

        guard let sound = sounds[state] else { return }
        let playBlock = {
            sound.stop()
            sound.currentTime = 0
            sound.play()
        }
        if Thread.isMainThread {
            playBlock()
        } else {
            DispatchQueue.main.async { playBlock() }
        }
    }
}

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

final class ActionButton: NSButton {
    var onAction: (() -> Void)?
    override var title: String {
        didSet {
            if image != nil && !title.isEmpty && imagePosition == .imageOnly {
                imagePosition = .imageLeading
            }
        }
    }
    @objc func triggerAction() { onAction?() }
}

func makeActionButton(
    _ title: String,
    symbol: String? = nil,
    style: NSButton.BezelStyle = .rounded,
    controlSize: NSControl.ControlSize = .regular,
    accent: Bool = false,
    onAction: @escaping () -> Void
) -> ActionButton {
    let btn = ActionButton(title: title, target: nil, action: nil)
    btn.bezelStyle = style
    btn.controlSize = controlSize
    btn.onAction = onAction
    btn.target = btn
    btn.action = #selector(ActionButton.triggerAction)
    if accent {
        btn.keyEquivalent = "\r"
    }
    if let sym = symbol, let img = makeSymbol(sym, pointSize: controlSize == .small ? 11 : 13, weight: .medium) {
        btn.image = img
        btn.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
    }
    return btn
}

final class ActionSwitch: NSSwitch {
    var onToggle: ((Bool) -> Void)?
    @objc func triggerToggle() { onToggle?(state == .on) }
}

func makeActionSwitch(isOn: Bool, onToggle: @escaping (Bool) -> Void) -> ActionSwitch {
    let sw = ActionSwitch()
    sw.state = isOn ? .on : .off
    sw.onToggle = onToggle
    sw.target = sw
    sw.action = #selector(ActionSwitch.triggerToggle)
    return sw
}

final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

func makeScrollableStackPane() -> (scroll: NSScrollView, stack: NSStackView) {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder

    let doc = FlippedDocumentView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = doc

    let stack = NSStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 14
    stack.edgeInsets = NSEdgeInsets(top: 18, left: 28, bottom: 28, right: 28)
    doc.addSubview(stack)

    NSLayoutConstraint.activate([
        doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
        doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),

        stack.topAnchor.constraint(equalTo: doc.topAnchor),
        stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
        stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
        stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor)
    ])

    return (scroll, stack)
}

func makeGlassCardBox(highlighted: Bool = false, innerStack: NSStackView) -> NSBox {
    let light = isLightThemeActive()
    let box = NSBox()
    box.boxType = .custom
    box.cornerRadius = 13
    box.contentViewMargins = .zero
    if light {
        box.fillColor = highlighted
            ? NSColor(srgbRed: 0.94, green: 0.99, blue: 0.96, alpha: 0.96)
            : NSColor.white.withAlphaComponent(0.88)
        box.borderColor = highlighted
            ? NSColor.systemGreen.withAlphaComponent(0.38)
            : NSColor.black.withAlphaComponent(0.08)
    } else {
        box.fillColor = highlighted
            ? NSColor.systemGreen.withAlphaComponent(0.045)
            : NSColor.controlBackgroundColor.withAlphaComponent(0.52)
        box.borderColor = highlighted
            ? NSColor.systemGreen.withAlphaComponent(0.32)
            : NSColor.labelColor.withAlphaComponent(0.09)
    }
    box.borderWidth = highlighted ? 1.0 : 0.75
    box.translatesAutoresizingMaskIntoConstraints = false

    innerStack.translatesAutoresizingMaskIntoConstraints = false
    if let content = box.contentView {
        content.addSubview(innerStack)
        NSLayoutConstraint.activate([
            innerStack.topAnchor.constraint(equalTo: content.topAnchor),
            innerStack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            innerStack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            innerStack.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
    }
    return box
}

// MARK: - 4. Workspace & Event History Stores

func sanitizeDocsFolder(_ raw: String) -> String {
    var clean = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ \t\n\"'"))
    if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
    let parts = clean.components(separatedBy: "/").filter { !$0.isEmpty }
    guard !parts.isEmpty,
          !parts.contains(".."),
          !parts.contains("."),
          !parts.contains(where: { excludedParts.contains($0) }) else {
        return "docs"
    }
    return parts.joined(separator: "/")
}

func sanitizePlansFolderSetting(_ raw: String) -> String {
    var clean = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
    if clean.isEmpty { return "" }
    if clean == "~" || clean == "/" { return "" }

    if clean.hasPrefix("~/") || clean.hasPrefix("/") {
        let expanded = (clean as NSString).expandingTildeInPath
        let std = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL.path
        if std == "/" || std.components(separatedBy: "/").contains("..") {
            return ""
        }
        return abbreviateHomePath(std)
    }

    if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
    clean = clean.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
    let parts = clean.components(separatedBy: "/").filter { !$0.isEmpty }
    guard !parts.isEmpty,
          !parts.contains(".."),
          !parts.contains("."),
          !parts.contains(where: { excludedParts.contains($0) }) else {
        return ""
    }
    return parts.joined(separator: "/")
}

enum GitCheckpointMode: String, Codable, CaseIterable {
    case turn = "turn"
    case manual = "manual"
    case off = "off"

    var displayTitle: String {
        switch self {
        case .turn:   return L10n.t("Automatic per AI Turn", "Automatique par réponse IA")
        case .manual: return L10n.t("Manual / On Command", "Manuel / Sur commande")
        case .off:    return L10n.t("Disabled", "Désactivé")
        }
    }
}

struct ProjectSettings: Codable, Equatable {
    var docsFolderName: String
    var plansFolderPath: String
    var commandSecurityMode: CommandSecurityMode
    var allowedCommandPrefixes: [String]
    var commandCopyMode: CommandCopyMode
    var terminalApp: TerminalAppChoice
    var commandTimeoutSeconds: Double
    var gitCheckpointMode: GitCheckpointMode

    static func fromGlobalDefaults(_ g: AppSettings) -> ProjectSettings {
        return ProjectSettings(
            docsFolderName: "docs",
            plansFolderPath: "",
            commandSecurityMode: g.commandSecurityMode,
            allowedCommandPrefixes: g.allowedCommandPrefixes,
            commandCopyMode: g.commandCopyMode,
            terminalApp: g.terminalApp,
            commandTimeoutSeconds: g.commandTimeoutSeconds,
            gitCheckpointMode: g.gitCheckpointMode
        )
    }

    init(
        docsFolderName: String,
        plansFolderPath: String = "",
        commandSecurityMode: CommandSecurityMode,
        allowedCommandPrefixes: [String],
        commandCopyMode: CommandCopyMode,
        terminalApp: TerminalAppChoice,
        commandTimeoutSeconds: Double,
        gitCheckpointMode: GitCheckpointMode = .turn
    ) {
        self.docsFolderName = sanitizeDocsFolder(docsFolderName)
        self.plansFolderPath = sanitizePlansFolderSetting(plansFolderPath)
        self.commandSecurityMode = commandSecurityMode
        self.allowedCommandPrefixes = allowedCommandPrefixes
        self.commandCopyMode = commandCopyMode
        self.terminalApp = terminalApp
        self.commandTimeoutSeconds = commandTimeoutSeconds
        self.gitCheckpointMode = gitCheckpointMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let g = AppSettings.defaultSettings
        self.docsFolderName = sanitizeDocsFolder(try c.decodeIfPresent(String.self, forKey: .docsFolderName) ?? "docs")
        self.plansFolderPath = sanitizePlansFolderSetting(try c.decodeIfPresent(String.self, forKey: .plansFolderPath) ?? "")
        self.commandSecurityMode = try c.decodeIfPresent(CommandSecurityMode.self, forKey: .commandSecurityMode) ?? g.commandSecurityMode
        self.allowedCommandPrefixes = try c.decodeIfPresent([String].self, forKey: .allowedCommandPrefixes) ?? g.allowedCommandPrefixes
        self.commandCopyMode = try c.decodeIfPresent(CommandCopyMode.self, forKey: .commandCopyMode) ?? g.commandCopyMode
        self.terminalApp = try c.decodeIfPresent(TerminalAppChoice.self, forKey: .terminalApp) ?? g.terminalApp
        self.commandTimeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .commandTimeoutSeconds) ?? g.commandTimeoutSeconds
        self.gitCheckpointMode = try c.decodeIfPresent(GitCheckpointMode.self, forKey: .gitCheckpointMode) ?? g.gitCheckpointMode
    }
}

struct ProjectWorkspace: Codable, Equatable {
    let id: String
    var name: String
    var path: String
    var dryRun: Bool
    var lastActiveAt: Date
    var settings: ProjectSettings

    var url: URL { URL(fileURLWithPath: path).standardizedFileURL }

    init(id: String, name: String, path: String, dryRun: Bool, lastActiveAt: Date, settings: ProjectSettings) {
        self.id = id
        self.name = name
        self.path = path
        self.dryRun = dryRun
        self.lastActiveAt = lastActiveAt
        self.settings = settings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.path = try c.decode(String.self, forKey: .path)
        self.dryRun = try c.decodeIfPresent(Bool.self, forKey: .dryRun) ?? false
        self.lastActiveAt = try c.decodeIfPresent(Date.self, forKey: .lastActiveAt) ?? Date()
        let fallback = ProjectSettings.fromGlobalDefaults(CommandSettingsStore.shared.settings)
        self.settings = try c.decodeIfPresent(ProjectSettings.self, forKey: .settings) ?? fallback
    }
}

final class WorkspaceStore {
    static let shared = WorkspaceStore()

    private let fileURL: URL
    private(set) var workspaces: [ProjectWorkspace] = []
    private(set) var activeWorkspaceId: String?

    private struct DiskPayload: Codable {
        var activeWorkspaceId: String?
        var workspaces: [ProjectWorkspace]
    }

    init() {
        self.fileURL = appSupportDirectory().appendingPathComponent("workspaces.json")
        load()
    }

    var activeWorkspace: ProjectWorkspace? {
        if let id = activeWorkspaceId, let found = workspaces.first(where: { $0.id == id }) {
            return found
        }
        return workspaces.first
    }

    func effectiveSettings(for root: URL) -> ProjectSettings {
        let stdPath = root.standardizedFileURL.path
        if let ws = workspaces.first(where: { $0.path == stdPath }) {
            return ws.settings
        }
        return ProjectSettings.fromGlobalDefaults(CommandSettingsStore.shared.settings)
    }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            workspaces = []
            activeWorkspaceId = nil
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let payload = try? decoder.decode(DiskPayload.self, from: data) {
            workspaces = payload.workspaces.filter { FileManager.default.fileExists(atPath: $0.path) }
            activeWorkspaceId = payload.activeWorkspaceId
            if activeWorkspaceId == nil || !workspaces.contains(where: { $0.id == activeWorkspaceId }) {
                activeWorkspaceId = workspaces.first?.id
            }
        }
    }

    func save() {
        let payload = DiskPayload(activeWorkspaceId: activeWorkspaceId, workspaces: workspaces)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(payload) {
            try? data.write(to: fileURL)
        }
    }

    @discardableResult
    func registerOrSelect(url: URL, dryRun: Bool? = nil) -> ProjectWorkspace {
        let stdPath = url.standardizedFileURL.path
        if let idx = workspaces.firstIndex(where: { $0.path == stdPath }) {
            workspaces[idx].lastActiveAt = Date()
            if let dry = dryRun { workspaces[idx].dryRun = dry }
            activeWorkspaceId = workspaces[idx].id
            save()
            return workspaces[idx]
        }

        let name = url.lastPathComponent.isEmpty ? stdPath : url.lastPathComponent
        let ws = ProjectWorkspace(
            id: UUID().uuidString,
            name: name,
            path: stdPath,
            dryRun: dryRun ?? false,
            lastActiveAt: Date(),
            settings: ProjectSettings.fromGlobalDefaults(CommandSettingsStore.shared.settings)
        )
        workspaces.insert(ws, at: 0)
        activeWorkspaceId = ws.id
        save()
        return ws
    }

    func select(id: String) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[idx].lastActiveAt = Date()
        activeWorkspaceId = id
        save()
    }

    func setDryRun(for id: String, _ dryRun: Bool) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[idx].dryRun = dryRun
        save()
    }

    func workspace(for projectPath: String) -> ProjectWorkspace? {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        return workspaces.first(where: { $0.path == stdPath })
    }

    func updateSettings(for id: String, notify: Bool = true, _ mutate: (inout ProjectSettings) -> Void) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        mutate(&workspaces[idx].settings)
        workspaces[idx].settings.docsFolderName = sanitizeDocsFolder(workspaces[idx].settings.docsFolderName)
        workspaces[idx].settings.plansFolderPath = sanitizePlansFolderSetting(workspaces[idx].settings.plansFolderPath)
        save()
        if notify {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .routerSettingsDidChange, object: nil)
            }
        }
    }

    func addAllowedPrefix(_ prefix: String, for root: URL) {
        let clean = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let stdPath = root.standardizedFileURL.path
        if let ws = workspaces.first(where: { $0.path == stdPath }) {
            updateSettings(for: ws.id) { ps in
                if !ps.allowedCommandPrefixes.contains(clean) {
                    ps.allowedCommandPrefixes.append(clean)
                    ps.allowedCommandPrefixes.sort { $0.lowercased() < $1.lowercased() }
                }
            }
        } else {
            CommandSettingsStore.shared.addAllowedPrefix(clean)
        }
    }

    func removeAllowedPrefix(at index: Int, for id: String) {
        updateSettings(for: id) { ps in
            guard index >= 0 && index < ps.allowedCommandPrefixes.count else { return }
            ps.allowedCommandPrefixes.remove(at: index)
        }
    }

    func remove(id: String) {
        workspaces.removeAll { $0.id == id }
        if activeWorkspaceId == id {
            activeWorkspaceId = workspaces.first?.id
        }
        save()
    }
}

struct ActionChangeItem: Codable {
    let label: String
    let before: String
    let after: String
}

struct RouterEventAction: Codable {
    let badge: String
    let kind: String
    let target: String
    let detail: String
    let ok: Bool
    let changes: [ActionChangeItem]
    let backupId: String
    let wasNewFile: Bool

    init(
        badge: String,
        kind: String,
        target: String,
        detail: String,
        ok: Bool,
        changes: [ActionChangeItem] = [],
        backupId: String = "",
        wasNewFile: Bool = false
    ) {
        self.badge = badge
        self.kind = kind
        self.target = target
        self.detail = detail
        self.ok = ok
        self.changes = changes
        self.backupId = backupId
        self.wasNewFile = wasNewFile
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.badge = try c.decode(String.self, forKey: .badge)
        self.kind = try c.decode(String.self, forKey: .kind)
        self.target = try c.decode(String.self, forKey: .target)
        self.detail = try c.decode(String.self, forKey: .detail)
        self.ok = try c.decode(Bool.self, forKey: .ok)
        self.changes = try c.decodeIfPresent([ActionChangeItem].self, forKey: .changes) ?? []
        self.backupId = try c.decodeIfPresent(String.self, forKey: .backupId) ?? ""
        self.wasNewFile = try c.decodeIfPresent(Bool.self, forKey: .wasNewFile) ?? false
    }
}

struct RouterEvent: Codable {
    let id: String
    let timestamp: Date
    let projectName: String
    let projectPath: String
    let sourceApp: String
    let status: String // "written", "copied", "error", "ignored", "dry-run"
    let summary: String
    let actions: [RouterEventAction]
    let rawPreview: String
}

final class EventHistoryStore {
    static let shared = EventHistoryStore()

    private let fileURL: URL
    private let maxInMemory = 500
    private let queue = DispatchQueue(label: "clipboard-router.events")
    private var _events: [RouterEvent] = []

    var events: [RouterEvent] {
        return queue.sync { _events }
    }

    init() {
        self.fileURL = appSupportDirectory().appendingPathComponent("events.jsonl")
        load()
    }

    func load() {
        queue.sync {
            guard FileManager.default.fileExists(atPath: fileURL.path),
                  let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
                _events = []
                return
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var loaded: [RouterEvent] = []
            for line in content.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                if let data = line.data(using: .utf8), let ev = try? decoder.decode(RouterEvent.self, from: data) {
                    loaded.append(ev)
                }
            }
            _events = Array(loaded.reversed().prefix(maxInMemory))
        }
    }

    func append(_ event: RouterEvent) {
        queue.sync {
            _events.insert(event, at: 0)
            if _events.count > maxInMemory {
                _events = Array(_events.prefix(maxInMemory))
            }

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(event), var line = String(data: data, encoding: .utf8) {
                line.append("\n")
                if let handle = try? FileHandle(forWritingTo: fileURL) {
                    handle.seekToEndOfFile()
                    handle.write(Data(line.utf8))
                    handle.closeFile()
                } else {
                    try? line.write(to: fileURL, atomically: true, encoding: .utf8)
                }
            }
        }

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerEventsDidChange, object: nil)
        }
    }

    func clear() {
        queue.sync {
            _events.removeAll()
            try? "".write(to: fileURL, atomically: true, encoding: .utf8)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerEventsDidChange, object: nil)
        }
    }
}

// MARK: - 4B. Project-Scoped File-Backed Plans Store

struct PlanTask: Codable, Equatable {
    let id: String
    var title: String
    var done: Bool
    var note: String
    var assignedAI: String
    var updatedAt: Date
}

struct ProjectPlan: Codable, Equatable {
    let id: String
    var projectPath: String
    var relPath: String
    var title: String
    var goal: String
    var content: String
    var authorAI: String
    var createdAt: Date
    var updatedAt: Date
    var tasks: [PlanTask]
    var isArchived: Bool

    var doneCount: Int { tasks.filter { $0.done }.count }

    init(
        id: String,
        projectPath: String,
        relPath: String = "",
        title: String,
        goal: String,
        content: String,
        authorAI: String,
        createdAt: Date,
        updatedAt: Date,
        tasks: [PlanTask],
        isArchived: Bool
    ) {
        self.id = id
        self.projectPath = projectPath
        self.relPath = relPath
        self.title = title
        self.goal = goal
        self.content = content
        self.authorAI = authorAI
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.tasks = tasks
        self.isArchived = isArchived
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.projectPath = try c.decode(String.self, forKey: .projectPath)
        self.relPath = try c.decodeIfPresent(String.self, forKey: .relPath) ?? ""
        self.title = try c.decode(String.self, forKey: .title)
        self.goal = try c.decodeIfPresent(String.self, forKey: .goal) ?? ""
        self.authorAI = try c.decodeIfPresent(String.self, forKey: .authorAI) ?? ""
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.tasks = try c.decodeIfPresent([PlanTask].self, forKey: .tasks) ?? []
        self.isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        if let rawContent = try c.decodeIfPresent(String.self, forKey: .content) {
            self.content = rawContent
        } else {
            var lines: [String] = []
            if !self.goal.isEmpty {
                lines.append(self.goal)
                lines.append("")
            }
            for t in self.tasks {
                let box = t.done ? "[x]" : "[ ]"
                let notePart = t.note.isEmpty ? "" : " - *\(t.note)*"
                lines.append("- \(box) \(t.title)\(notePart)")
            }
            self.content = lines.joined(separator: "\n")
        }
    }
}

final class PlanStore {
    static let shared = PlanStore()

    private struct LegacyDiskPayload: Codable {
        var selectedByProject: [String: String]
        var plans: [ProjectPlan]
    }

    private struct StatePayload: Codable {
        var selectedByProject: [String: String]
    }

    private let legacyFileURL: URL
    private let stateFileURL: URL
    private let defaultPlansRoot: URL
    private let queue = DispatchQueue(label: "clipboard-router.plans")
    private var _plans: [ProjectPlan] = []
    private var _selectedByProject: [String: String] = [:]
    private var _cachedDirByProject: [String: String] = [:]
    private var _cachedDirMtimeByProject: [String: Date] = [:]

    var allPlans: [ProjectPlan] {
        return queue.sync { _plans }
    }

    init() {
        let appDir = appSupportDirectory()
        self.legacyFileURL = appDir.appendingPathComponent("plans.json")
        self.stateFileURL = appDir.appendingPathComponent("plans-state.json")
        self.defaultPlansRoot = appDir.appendingPathComponent("plans", isDirectory: true)
        try? FileManager.default.createDirectory(at: defaultPlansRoot, withIntermediateDirectories: true)
        loadStateLocked()
        migrateLegacyJSONIfNeededLocked()
    }

    private func loadStateLocked() {
        guard FileManager.default.fileExists(atPath: stateFileURL.path),
              let data = try? Data(contentsOf: stateFileURL),
              let decoded = try? JSONDecoder().decode(StatePayload.self, from: data) else {
            _selectedByProject = [:]
            return
        }
        _selectedByProject = decoded.selectedByProject
    }

    private func saveStateLocked() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(StatePayload(selectedByProject: _selectedByProject)) {
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }

    private func notifyChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerPlansDidChange, object: nil)
        }
    }

    private func defaultDirectoryLocked(projectPath: String, workspaceId: String? = nil) -> URL {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let key: String
        if let wid = workspaceId, !wid.isEmpty {
            key = wid
        } else if let ws = WorkspaceStore.shared.workspace(for: stdPath) {
            key = ws.id
        } else {
            key = String(sha256Hex(stdPath).prefix(12))
        }
        return defaultPlansRoot.appendingPathComponent(key, isDirectory: true).standardizedFileURL
    }

    private func resolvePlansDirectoryLocked(projectPath: String, workspaceId: String? = nil, settingOverride: String? = nil) -> URL {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let rawSetting = settingOverride ?? WorkspaceStore.shared.effectiveSettings(for: URL(fileURLWithPath: stdPath)).plansFolderPath
        let clean = sanitizePlansFolderSetting(rawSetting)
        if clean.isEmpty {
            return defaultDirectoryLocked(projectPath: stdPath, workspaceId: workspaceId)
        }
        if clean.hasPrefix("~") || clean.hasPrefix("/") {
            let expanded = (clean as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        }
        return URL(fileURLWithPath: stdPath, isDirectory: true).appendingPathComponent(clean, isDirectory: true).standardizedFileURL
    }

    func plansDirectory(for projectPath: String) -> URL {
        return queue.sync {
            resolvePlansDirectoryLocked(projectPath: projectPath)
        }
    }

    func displayLocation(for projectPath: String) -> String {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let raw = sanitizePlansFolderSetting(WorkspaceStore.shared.effectiveSettings(for: URL(fileURLWithPath: stdPath)).plansFolderPath)
        if raw.isEmpty {
            return L10n.t("App Files (Default)", "Fichiers de l'app (Par défaut)")
        }
        if raw.hasPrefix("~") || raw.hasPrefix("/") {
            return abbreviateHomePath(raw)
        }
        return "./\(raw)"
    }

    private func slugifyPlanFilename(_ title: String) -> String {
        let slug = title.lowercased()
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "plan" : String(slug.prefix(64))
    }

    private func makeUniqueRelPath(in dir: URL, preferredSlug: String) -> String {
        let base = preferredSlug.isEmpty ? "plan" : preferredSlug
        var candidate = "\(base).md"
        var suffix = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
            candidate = "\(base)-\(suffix).md"
            suffix += 1
        }
        return candidate
    }

    private func planId(projectPath: String, relPath: String) -> String {
        return "\(projectPath)::\(relPath)"
    }

    private func parsePlanMarkdown(_ raw: String, fileURL: URL, relPath: String) -> (title: String, authorAI: String, createdAt: Date, updatedAt: Date, isArchived: Bool, content: String) {
        let normalized = normalizeText(raw)
        let lines = normalized.components(separatedBy: "\n")
        let vals = try? fileURL.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        let fileCreated = vals?.creationDate ?? Date()
        let fileUpdated = vals?.contentModificationDate ?? fileCreated
        let stem = fileURL.deletingPathExtension().lastPathComponent

        var title = ""
        var authorAI = ""
        var createdAt = fileCreated
        var updatedAt = fileUpdated
        var isArchived = false
        var content = normalized

        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var endIdx = -1
            for i in 1..<lines.count where lines[i].trimmingCharacters(in: .whitespaces) == "---" {
                endIdx = i
                break
            }
            if endIdx > 0 {
                let iso = ISO8601DateFormatter()
                for i in 1..<endIdx {
                    let line = lines[i].trimmingCharacters(in: .whitespaces)
                    guard let colonIdx = line.firstIndex(of: ":") else { continue }
                    let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces).lowercased()
                    let val = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    switch key {
                    case "title", "name":
                        if !val.isEmpty { title = val }
                    case "author", "authorai", "ai":
                        authorAI = val
                    case "created", "createdat":
                        if let d = iso.date(from: val) { createdAt = d }
                    case "updated", "updatedat":
                        if let d = iso.date(from: val) { updatedAt = d }
                    case "archived", "isarchived":
                        isArchived = ["true", "yes", "1"].contains(val.lowercased())
                    default:
                        break
                    }
                }
                content = lines[(endIdx + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
            }
        }

        if title.isEmpty {
            for l in content.components(separatedBy: "\n") {
                let s = l.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("# ") {
                    title = String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    break
                }
                if !s.isEmpty { break }
            }
        }
        if title.isEmpty {
            title = stem
        }

        return (title, authorAI, createdAt, updatedAt, isArchived, content)
    }

    private func serializePlanMarkdown(_ plan: ProjectPlan) -> String {
        let iso = ISO8601DateFormatter()
        let safeTitle = plan.title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let safeAuthor = plan.authorAI.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = plan.content.trimmingCharacters(in: .newlines)
        return """
        ---
        title: \(safeTitle.isEmpty ? "Untitled Plan" : safeTitle)
        author: \(safeAuthor)
        created: \(iso.string(from: plan.createdAt))
        updated: \(iso.string(from: plan.updatedAt))
        archived: \(plan.isArchived ? "true" : "false")
        ---

        \(cleanBody)
        """ + "\n"
    }

    private func writePlanFileLocked(_ plan: ProjectPlan) {
        let dir = resolvePlansDirectoryLocked(projectPath: plan.projectPath)
        let targetURL = dir.appendingPathComponent(plan.relPath).standardizedFileURL
        try? FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let serialized = serializePlanMarkdown(plan)
        try? serialized.write(to: targetURL, atomically: true, encoding: .utf8)
    }

    private func invalidateProjectCacheLocked(projectPath: String) {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        _cachedDirByProject.removeValue(forKey: stdPath)
        _cachedDirMtimeByProject.removeValue(forKey: stdPath)
    }

    @discardableResult
    private func reloadProjectLocked(projectPath: String, force: Bool = false) -> [ProjectPlan] {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let dir = resolvePlansDirectoryLocked(projectPath: stdPath)
        let dirPath = dir.standardizedFileURL.path
        let dirMtime = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast

        if !force,
           _cachedDirByProject[stdPath] == dirPath,
           let cachedMtime = _cachedDirMtimeByProject[stdPath],
           cachedMtime == dirMtime {
            return _plans.filter { $0.projectPath == stdPath }
        }

        var loaded: [ProjectPlan] = []
        if FileManager.default.fileExists(atPath: dir.path),
           let enumerator = FileManager.default.enumerator(
               at: dir,
               includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey],
               options: [.skipsHiddenFiles]
           ) {
            while let url = enumerator.nextObject() as? URL {
                let std = url.standardizedFileURL
                guard std.path.hasPrefix(dirPath + "/") else { continue }
                let isDir = (try? std.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir { continue }
                guard std.pathExtension.lowercased() == "md",
                      let raw = try? String(contentsOf: std, encoding: .utf8) else { continue }

                let rel = String(std.path.dropFirst(dirPath.count + 1))
                let parsed = parsePlanMarkdown(raw, fileURL: std, relPath: rel)
                let tasks = syncTasksFromContent(parsed.content, existing: [], now: parsed.updatedAt, defaultAI: parsed.authorAI)
                let p = ProjectPlan(
                    id: planId(projectPath: stdPath, relPath: rel),
                    projectPath: stdPath,
                    relPath: rel,
                    title: parsed.title,
                    goal: "",
                    content: parsed.content,
                    authorAI: parsed.authorAI,
                    createdAt: parsed.createdAt,
                    updatedAt: parsed.updatedAt,
                    tasks: tasks,
                    isArchived: parsed.isArchived
                )
                loaded.append(p)
            }
        }

        loaded.sort { $0.updatedAt > $1.updatedAt }
        _plans.removeAll { $0.projectPath == stdPath }
        _plans.append(contentsOf: loaded)
        _cachedDirByProject[stdPath] = dirPath
        _cachedDirMtimeByProject[stdPath] = dirMtime
        return loaded
    }

    private func migrateLegacyJSONIfNeededLocked() {
        guard FileManager.default.fileExists(atPath: legacyFileURL.path),
              let data = try? Data(contentsOf: legacyFileURL) else {
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var legacyPlans: [ProjectPlan] = []
        var legacySelected: [String: String] = [:]

        if let payload = try? dec.decode(LegacyDiskPayload.self, from: data) {
            legacyPlans = payload.plans
            legacySelected = payload.selectedByProject
        } else if let list = try? dec.decode([ProjectPlan].self, from: data) {
            legacyPlans = list
        }

        legacyPlans.removeAll {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            $0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            $0.tasks.isEmpty
        }

        for var p in legacyPlans {
            if !p.tasks.isEmpty && parsePlanItems(from: p.content).items.isEmpty {
                let taskLines = p.tasks.map { t in
                    let notePart = t.note.isEmpty ? "" : " - *\(t.note)*"
                    return "- [\(t.done ? "x" : " ")] \(t.title)\(notePart)"
                }.joined(separator: "\n")
                p.content = p.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? taskLines
                    : p.content.trimmingCharacters(in: .newlines) + "\n\n" + taskLines
            }

            let stdProject = URL(fileURLWithPath: p.projectPath).standardizedFileURL.path
            let dir = resolvePlansDirectoryLocked(projectPath: stdProject)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let rel = makeUniqueRelPath(in: dir, preferredSlug: slugifyPlanFilename(p.title))
            let migrated = ProjectPlan(
                id: planId(projectPath: stdProject, relPath: rel),
                projectPath: stdProject,
                relPath: rel,
                title: p.title,
                goal: p.goal,
                content: p.content,
                authorAI: p.authorAI,
                createdAt: p.createdAt,
                updatedAt: p.updatedAt,
                tasks: p.tasks,
                isArchived: p.isArchived
            )
            writePlanFileLocked(migrated)
            if legacySelected[p.projectPath] == p.id {
                _selectedByProject[stdProject] = rel
            }
        }

        saveStateLocked()
        let backupURL = legacyFileURL.appendingPathExtension("migrated")
        try? FileManager.default.removeItem(at: backupURL)
        try? FileManager.default.moveItem(at: legacyFileURL, to: backupURL)
    }

    @discardableResult
    func migratePlansDirectory(for workspaceId: String, to newSetting: String) -> (ok: Bool, movedCount: Int, destination: String, error: String?) {
        guard let ws = WorkspaceStore.shared.workspaces.first(where: { $0.id == workspaceId }) else {
            return (false, 0, "", "workspace not found")
        }

        let cleanNew = sanitizePlansFolderSetting(newSetting)
        let oldSetting = ws.settings.plansFolderPath
        var movedCount = 0
        var destPath = ""
        var errMsg: String?

        queue.sync {
            let oldDir = resolvePlansDirectoryLocked(projectPath: ws.path, workspaceId: ws.id, settingOverride: oldSetting)
            let newDir = resolvePlansDirectoryLocked(projectPath: ws.path, workspaceId: ws.id, settingOverride: cleanNew)
            destPath = newDir.path

            if oldDir.standardizedFileURL == newDir.standardizedFileURL {
                return
            }

            do {
                try FileManager.default.createDirectory(at: newDir, withIntermediateDirectories: true)
            } catch {
                errMsg = "failed to create destination folder: \(error.localizedDescription)"
                return
            }

            if FileManager.default.fileExists(atPath: oldDir.path),
               let enumerator = FileManager.default.enumerator(
                   at: oldDir,
                   includingPropertiesForKeys: [.isDirectoryKey],
                   options: [.skipsHiddenFiles]
               ) {
                let oldRootPath = oldDir.standardizedFileURL.path
                var filesToMove: [(src: URL, rel: String)] = []
                while let url = enumerator.nextObject() as? URL {
                    let std = url.standardizedFileURL
                    let isDir = (try? std.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if !isDir && std.pathExtension.lowercased() == "md" && std.path.hasPrefix(oldRootPath + "/") {
                        let rel = String(std.path.dropFirst(oldRootPath.count + 1))
                        filesToMove.append((std, rel))
                    }
                }

                for item in filesToMove {
                    let stem = (item.rel as NSString).deletingPathExtension
                    var targetRel = item.rel
                    var dstURL = newDir.appendingPathComponent(targetRel).standardizedFileURL
                    if FileManager.default.fileExists(atPath: dstURL.path) {
                        let folderPrefix = (stem as NSString).deletingLastPathComponent
                        let fileBase = (stem as NSString).lastPathComponent
                        let uniqueName = makeUniqueRelPath(
                            in: folderPrefix.isEmpty ? newDir : newDir.appendingPathComponent(folderPrefix),
                            preferredSlug: fileBase
                        )
                        targetRel = folderPrefix.isEmpty ? uniqueName : "\(folderPrefix)/\(uniqueName)"
                        dstURL = newDir.appendingPathComponent(targetRel).standardizedFileURL
                    }

                    do {
                        try FileManager.default.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try FileManager.default.moveItem(at: item.src, to: dstURL)
                        if _selectedByProject[ws.path] == item.rel || _selectedByProject[ws.path] == planId(projectPath: ws.path, relPath: item.rel) {
                            _selectedByProject[ws.path] = targetRel
                        }
                        movedCount += 1
                    } catch {
                        errMsg = "failed to move \(item.rel): \(error.localizedDescription)"
                        return
                    }
                }

                // Clean up empty app-default folder after moving plans out
                if oldSetting.isEmpty {
                    let remaining = (try? FileManager.default.contentsOfDirectory(atPath: oldDir.path)) ?? []
                    if remaining.isEmpty {
                        try? FileManager.default.removeItem(at: oldDir)
                    }
                }
            }

            saveStateLocked()
        }

        if let err = errMsg {
            return (false, movedCount, destPath, err)
        }

        WorkspaceStore.shared.updateSettings(for: ws.id, notify: false) { ps in
            ps.plansFolderPath = cleanNew
        }

        queue.sync {
            _ = reloadProjectLocked(projectPath: ws.path)
        }

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerPlansDidChange, object: nil)
            NotificationCenter.default.post(name: .routerSettingsDidChange, object: nil)
        }
        return (true, movedCount, destPath, nil)
    }

    func plans(for projectPath: String) -> [ProjectPlan] {
        return queue.sync {
            return reloadProjectLocked(projectPath: projectPath)
        }
    }

    func activePlan(for projectPath: String) -> ProjectPlan? {
        return queue.sync {
            let list = reloadProjectLocked(projectPath: projectPath)
            if let sel = _selectedByProject[projectPath],
               let found = list.first(where: { $0.relPath == sel || $0.id == sel }) {
                return found
            }
            return list.first(where: { !$0.isArchived }) ?? list.first
        }
    }

    func selectPlan(id: String, for projectPath: String) {
        queue.sync {
            if let found = _plans.first(where: { $0.id == id && $0.projectPath == projectPath }) {
                _selectedByProject[projectPath] = found.relPath
            } else {
                _selectedByProject[projectPath] = id
            }
            saveStateLocked()
        }
        notifyChange()
    }

    private func buildMarkdownFromTasks(_ items: [(title: String, done: Bool)], goal: String) -> String {
        var lines: [String] = []
        if !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append(goal.trimmingCharacters(in: .whitespacesAndNewlines))
            if !items.isEmpty { lines.append("") }
        }
        for item in items {
            lines.append("- [\(item.done ? "x" : " ")] \(item.title)")
        }
        return lines.joined(separator: "\n")
    }

    @discardableResult
    func upsertPlan(
        projectPath: String,
        title: String,
        goal: String,
        rawContent: String? = nil,
        items: [(title: String, done: Bool)],
        authorAI: String,
        append: Bool = false
    ) -> ProjectPlan {
        let now = Date()
        let stdProject = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = cleanTitle.isEmpty ? "Current Plan" : cleanTitle
        let providedBody = rawContent?.trimmingCharacters(in: .newlines) ?? ""

        let result: ProjectPlan = queue.sync {
            let projectPlans = reloadProjectLocked(projectPath: stdProject)
            let dir = resolvePlansDirectoryLocked(projectPath: stdProject)

            if append, var existing = projectPlans.first(where: {
                !$0.isArchived && (cleanTitle.isEmpty || $0.title.lowercased() == resolvedTitle.lowercased() || $0.relPath.lowercased() == resolvedTitle.lowercased())
            }) {
                let addedLines = items.compactMap { item -> String? in
                    let t = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? nil : "- [\(item.done ? "x" : " ")] \(t)"
                }
                let addition = providedBody.isEmpty ? addedLines.joined(separator: "\n") : providedBody
                if !addition.isEmpty {
                    existing.content = existing.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? addition
                        : existing.content.trimmingCharacters(in: .newlines) + "\n\n" + addition
                }
                existing.tasks = syncTasksFromContent(existing.content, existing: existing.tasks, now: now, defaultAI: authorAI)
                existing.updatedAt = now
                if !authorAI.isEmpty { existing.authorAI = authorAI }
                writePlanFileLocked(existing)
                _selectedByProject[stdProject] = existing.relPath
                saveStateLocked()
                _ = reloadProjectLocked(projectPath: stdProject)
                return existing
            }

            let proseOnly = providedBody.isEmpty
                ? buildMarkdownFromTasks(items, goal: goal)
                : providedBody

            if var existing = projectPlans.first(where: {
                $0.title.lowercased() == resolvedTitle.lowercased() ||
                $0.relPath.lowercased() == resolvedTitle.lowercased() ||
                ($0.relPath as NSString).deletingPathExtension.lowercased() == resolvedTitle.lowercased()
            }) {
                existing.isArchived = false
                existing.content = proseOnly
                existing.tasks = syncTasksFromContent(proseOnly, existing: existing.tasks, now: now, defaultAI: authorAI)
                existing.updatedAt = now
                if !authorAI.isEmpty { existing.authorAI = authorAI }
                writePlanFileLocked(existing)
                _selectedByProject[stdProject] = existing.relPath
                saveStateLocked()
                _ = reloadProjectLocked(projectPath: stdProject)
                return existing
            }

            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let rel = makeUniqueRelPath(in: dir, preferredSlug: slugifyPlanFilename(resolvedTitle))
            let tasks = syncTasksFromContent(proseOnly, existing: [], now: now, defaultAI: authorAI)
            let created = ProjectPlan(
                id: planId(projectPath: stdProject, relPath: rel),
                projectPath: stdProject,
                relPath: rel,
                title: resolvedTitle,
                goal: goal.trimmingCharacters(in: .whitespacesAndNewlines),
                content: proseOnly,
                authorAI: authorAI,
                createdAt: now,
                updatedAt: now,
                tasks: tasks,
                isArchived: false
            )
            writePlanFileLocked(created)
            _selectedByProject[stdProject] = rel
            saveStateLocked()
            _ = reloadProjectLocked(projectPath: stdProject)
            return created
        }
        notifyChange()
        return result
    }

    private func syncTasksFromContent(_ content: String, existing: [PlanTask], now: Date, defaultAI: String) -> [PlanTask] {
        let parsed = parsePlanItems(from: content)
        let oldByTitle = Dictionary(grouping: existing, by: { $0.title.lowercased() })
        var updatedTasks: [PlanTask] = []
        var usedIds = Set<String>()
        for (idx, item) in parsed.items.enumerated() {
            if let match = oldByTitle[item.title.lowercased()]?.first(where: { !usedIds.contains($0.id) }) {
                usedIds.insert(match.id)
                updatedTasks.append(PlanTask(
                    id: match.id,
                    title: item.title,
                    done: item.done,
                    note: match.note,
                    assignedAI: match.assignedAI,
                    updatedAt: match.done == item.done ? match.updatedAt : now
                ))
            } else {
                let tid = "T\(idx + 1)"
                usedIds.insert(tid)
                updatedTasks.append(PlanTask(
                    id: tid,
                    title: item.title,
                    done: item.done,
                    note: "",
                    assignedAI: defaultAI,
                    updatedAt: now
                ))
            }
        }
        return updatedTasks
    }

    func updateDocumentDirect(planId: String, title: String?, content: String) {
        let now = Date()
        queue.sync {
            guard let idx = _plans.firstIndex(where: { $0.id == planId }) else { return }
            if let t = title {
                let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { _plans[idx].title = clean }
            }
            _plans[idx].content = content
            _plans[idx].tasks = syncTasksFromContent(content, existing: _plans[idx].tasks, now: now, defaultAI: "You")
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: _plans[idx].projectPath)
        }
    }

    private func findPlanIndexLocked(projectPath: String, query: String) -> Int? {
        _ = reloadProjectLocked(projectPath: projectPath)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            if let exact = _plans.firstIndex(where: {
                $0.projectPath == projectPath &&
                ($0.title.lowercased() == q || $0.relPath.lowercased() == q || ($0.relPath as NSString).deletingPathExtension.lowercased() == q)
            }) {
                return exact
            }
            if let partial = _plans.firstIndex(where: {
                $0.projectPath == projectPath &&
                ($0.title.lowercased().contains(q) || $0.relPath.lowercased().contains(q))
            }) {
                return partial
            }
            return nil
        }
        if let sel = _selectedByProject[projectPath],
           let selIdx = _plans.firstIndex(where: { $0.projectPath == projectPath && ($0.relPath == sel || $0.id == sel) }) {
            return selIdx
        }
        return _plans.indices
            .filter { _plans[$0].projectPath == projectPath && !_plans[$0].isArchived }
            .sorted { _plans[$0].updatedAt > _plans[$1].updatedAt }
            .first
            ?? _plans.indices.filter { _plans[$0].projectPath == projectPath }.sorted { _plans[$0].updatedAt > _plans[$1].updatedAt }.first
    }

    func editPlan(
        projectPath: String,
        titleQuery: String,
        pairs: [(old: String, new: String)],
        byAI: String
    ) -> (ok: Bool, title: String, info: String, changes: [ActionChangeItem]) {
        let now = Date()
        var result: (Bool, String, String, [ActionChangeItem]) = (false, titleQuery, "plan not found", [])
        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: projectPath, query: titleQuery) else {
                let targetLabel = titleQuery.isEmpty ? "active plan" : titleQuery
                result = (false, targetLabel, "plan not found: '\(targetLabel)'", [])
                return
            }
            let plan = _plans[idx]
            let (updated, modeInfo, changes) = applyReplacePairs(existing: plan.content, pairs: pairs)
            guard let finalContent = updated else {
                result = (false, plan.title, modeInfo, changes)
                return
            }
            _plans[idx].content = finalContent
            _plans[idx].tasks = syncTasksFromContent(finalContent, existing: plan.tasks, now: now, defaultAI: byAI)
            if !byAI.isEmpty { _plans[idx].authorAI = byAI }
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: projectPath)
            _selectedByProject[projectPath] = plan.relPath
            saveStateLocked()
            result = (true, plan.title, modeInfo, changes)
        }
        if result.0 { notifyChange() }
        return result
    }

    func insertIntoPlan(
        projectPath: String,
        titleQuery: String,
        mode: String,
        anchor: String,
        body: String,
        byAI: String
    ) -> (ok: Bool, title: String, detail: String, changes: [ActionChangeItem]) {
        let now = Date()
        var result: (Bool, String, String, [ActionChangeItem]) = (false, titleQuery, "plan not found", [])
        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: projectPath, query: titleQuery) else {
                let targetLabel = titleQuery.isEmpty ? "active plan" : titleQuery
                result = (false, targetLabel, "plan not found: '\(targetLabel)'", [])
                return
            }
            let plan = _plans[idx]
            var finalContent = plan.content
            var detail = "appended"
            var change = ActionChangeItem(label: "Append", before: "", after: clipSnippet(body))

            if !anchor.isEmpty && (mode == "after" || mode == "before") {
                var lines = plan.content.components(separatedBy: "\n")
                let matches = lines.enumerated().filter { $0.element.contains(anchor) }.map { $0.offset }
                if matches.isEmpty {
                    result = (false, plan.title, "anchor not found: '\(anchor)'", [])
                    return
                }
                if matches.count > 1 {
                    result = (false, plan.title, "anchor ambiguous (\(matches.count) matches): '\(anchor)'", [])
                    return
                }
                let pos = matches[0]
                let anchorLine = lines[pos]
                let insertPos = (mode == "after") ? pos + 1 : pos
                lines.insert(contentsOf: body.components(separatedBy: "\n"), at: insertPos)
                finalContent = lines.joined(separator: "\n")
                detail = "\(mode) L\(pos + 1)"
                change = ActionChangeItem(label: detail, before: clipSnippet(anchorLine), after: clipSnippet(body))
            } else {
                finalContent = plan.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? body
                    : plan.content.trimmingCharacters(in: .newlines) + "\n\n" + body
            }

            _plans[idx].content = finalContent
            _plans[idx].tasks = syncTasksFromContent(finalContent, existing: plan.tasks, now: now, defaultAI: byAI)
            if !byAI.isEmpty { _plans[idx].authorAI = byAI }
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: projectPath)
            _selectedByProject[projectPath] = plan.relPath
            saveStateLocked()
            result = (true, plan.title, detail, [change])
        }
        if result.0 { notifyChange() }
        return result
    }

    func toggleCheckboxLine(planId: String, lineIndex: Int) {
        let now = Date()
        var didChange = false
        queue.sync {
            guard let pIdx = _plans.firstIndex(where: { $0.id == planId }) else { return }
            var lines = _plans[pIdx].content.components(separatedBy: "\n")
            guard lineIndex >= 0 && lineIndex < lines.count else { return }
            let regex = try! NSRegularExpression(pattern: #"^(\s*(?:[-*+]|\d+[.)])\s*)\[([ xX✓])\](\s*.*)$"#)
            let line = lines[lineIndex]
            let ns = line as NSString
            if let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let mark = ns.substring(with: m.range(at: 2))
                let nextDone = !(mark.lowercased() == "x" || mark == "✓")
                let prefix = ns.substring(with: m.range(at: 1))
                let suffix = ns.substring(with: m.range(at: 3))
                lines[lineIndex] = "\(prefix)[\(nextDone ? "x" : " ")]\(suffix)"
                let newContent = lines.joined(separator: "\n")
                _plans[pIdx].content = newContent
                _plans[pIdx].tasks = syncTasksFromContent(newContent, existing: _plans[pIdx].tasks, now: now, defaultAI: "You")
                _plans[pIdx].updatedAt = now
                writePlanFileLocked(_plans[pIdx])
                invalidateProjectCacheLocked(projectPath: _plans[pIdx].projectPath)
                didChange = true
            }
        }
        if didChange { notifyChange() }
    }

    func deletePlan(planId: String) {
        queue.sync {
            if let found = _plans.first(where: { $0.id == planId }) {
                let dir = resolvePlansDirectoryLocked(projectPath: found.projectPath)
                let fileURL = dir.appendingPathComponent(found.relPath).standardizedFileURL
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try? FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
                }
                if _selectedByProject[found.projectPath] == found.relPath {
                    _selectedByProject.removeValue(forKey: found.projectPath)
                    saveStateLocked()
                }
                invalidateProjectCacheLocked(projectPath: found.projectPath)
            }
            _plans.removeAll { $0.id == planId }
        }
        notifyChange()
    }

    func matchingPlans(projectPath: String, query: String) -> [ProjectPlan] {
        return queue.sync {
            let list = reloadProjectLocked(projectPath: projectPath)
            var q = query.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
            if q.hasPrefix("./") { q = String(q.dropFirst(2)) }
            if q.isEmpty {
                if let sel = _selectedByProject[projectPath],
                   let found = list.first(where: { $0.relPath == sel || $0.id == sel }) {
                    return [found]
                }
                if let active = list.first(where: { !$0.isArchived }) ?? list.first {
                    return [active]
                }
                return []
            }
            let low = q.lowercased()
            if ["all", "tous", "*"].contains(low) {
                return list
            }
            let exact = list.filter {
                $0.title.lowercased() == low ||
                $0.relPath.lowercased() == low ||
                ($0.relPath as NSString).deletingPathExtension.lowercased() == low
            }
            if !exact.isEmpty { return exact }

            return list.filter {
                $0.title.lowercased().contains(low) ||
                $0.relPath.lowercased().contains(low) ||
                fnmatch(low, $0.relPath.lowercased(), 0) == 0
            }
        }
    }

    func buildPlanTreeText(projectPath: String, filter: String = "") -> String {
        let list = filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? plans(for: projectPath)
            : matchingPlans(projectPath: projectPath, query: filter)
        let activeId = activePlan(for: projectPath)?.id
        let loc = displayLocation(for: projectPath)
        if list.isEmpty {
            return "\(loc)/\n  (no plans created yet)"
        }
        var lines: [String] = ["\(loc)/"]
        for p in list {
            let marker = (p.id == activeId) ? "* " : "  "
            let prog = p.tasks.isEmpty ? "" : " [\(p.doneCount)/\(p.tasks.count)]"
            let author = p.authorAI.isEmpty ? "" : " · by \(p.authorAI)"
            lines.append("\(marker)- \(p.relPath) - \"\(p.title)\"\(prog)\(author)")
        }
        return lines.joined(separator: "\n")
    }

    func searchPlans(projectPath: String, pattern: String) -> (ok: Bool, matchCount: Int, planCount: Int, payload: String, error: String) {
        let q = stripSurroundingQuotes(pattern.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else {
            return (false, 0, 0, "", "empty plan search query")
        }
        let regex = (try? NSRegularExpression(pattern: q, options: [.caseInsensitive]))
            ?? (try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: q), options: [.caseInsensitive]))
        guard let rx = regex else {
            return (false, 0, 0, "", "invalid search pattern: '\(q)'")
        }

        let list = plans(for: projectPath)
        var blocks: [String] = []
        var totalMatches = 0
        for p in list {
            let lines = p.content.components(separatedBy: "\n")
            var hitLines: [String] = []
            for (idx, line) in lines.enumerated() {
                let ns = line as NSString
                if rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                    hitLines.append("> L\(idx + 1): \(line)")
                    totalMatches += 1
                }
            }
            if !hitLines.isEmpty {
                blocks.append("## \(p.relPath) (\(p.title))\n```markdown\n\(hitLines.prefix(16).joined(separator: "\n"))\n```")
            }
        }
        guard !blocks.isEmpty else {
            return (false, 0, 0, "", "no plans matched '\(q)'")
        }
        let payload = """
        # PLAN SEARCH RESULTS: `\(q)` (\(totalMatches) matches across \(blocks.count) plan(s))
        Source: dump-src

        \(blocks.joined(separator: "\n\n"))
        """
        return (true, totalMatches, blocks.count, payload, "")
    }

    func movePlan(projectPath: String, oldQuery: String, newRaw: String) -> (ok: Bool, oldRel: String, newRel: String, error: String?) {
        let stdProject = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        var outcome: (Bool, String, String, String?) = (false, oldQuery, newRaw, "plan not found")

        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: stdProject, query: oldQuery) else {
                outcome = (false, oldQuery, newRaw, "plan not found: '\(oldQuery)'")
                return
            }
            var plan = _plans[idx]
            let dir = resolvePlansDirectoryLocked(projectPath: stdProject)

            var cleanNew = newRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
            if cleanNew.hasPrefix("./") { cleanNew = String(cleanNew.dropFirst(2)) }
            guard !cleanNew.isEmpty, !cleanNew.hasPrefix("/"), !cleanNew.components(separatedBy: "/").contains("..") else {
                outcome = (false, plan.relPath, newRaw, "invalid target plan path: '\(newRaw)'")
                return
            }
            let ext = (cleanNew as NSString).pathExtension.lowercased()
            if ext.isEmpty {
                cleanNew += ".md"
            } else if ext != "md" {
                cleanNew = (cleanNew as NSString).deletingPathExtension + ".md"
            }

            let oldURL = dir.appendingPathComponent(plan.relPath).standardizedFileURL
            let newURL = dir.appendingPathComponent(cleanNew).standardizedFileURL
            let dirStd = dir.standardizedFileURL
            guard newURL.path.hasPrefix(dirStd.path + "/") else {
                outcome = (false, plan.relPath, cleanNew, "target escapes plans folder")
                return
            }
            if FileManager.default.fileExists(atPath: newURL.path) && oldURL != newURL {
                outcome = (false, plan.relPath, cleanNew, "destination already exists: \(cleanNew)")
                return
            }

            do {
                try FileManager.default.createDirectory(at: newURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let gitRoot = findGitRoot(from: dir)
                var movedWithGit = false
                if FileManager.default.fileExists(atPath: gitRoot.appendingPathComponent(".git").path) &&
                    oldURL.path.hasPrefix(gitRoot.path + "/") && newURL.path.hasPrefix(gitRoot.path + "/") {
                    let relOldGit = String(oldURL.path.dropFirst(gitRoot.path.count + 1))
                    let relNewGit = String(newURL.path.dropFirst(gitRoot.path.count + 1))
                    let (gCode, _, _) = runGit(root: gitRoot, args: ["mv", relOldGit, relNewGit])
                    movedWithGit = (gCode == 0)
                }
                if !movedWithGit && oldURL != newURL {
                    try FileManager.default.moveItem(at: oldURL, to: newURL)
                }

                let oldTitleSlug = slugifyPlanFilename(plan.title)
                let oldStem = (plan.relPath as NSString).deletingPathExtension
                if plan.title == oldStem || slugifyPlanFilename(plan.title) == oldTitleSlug {
                    plan.title = (cleanNew as NSString).deletingPathExtension.components(separatedBy: "/").last ?? plan.title
                }
                let oldRel = plan.relPath
                plan.relPath = cleanNew
                plan.updatedAt = Date()
                writePlanFileLocked(ProjectPlan(
                    id: planId(projectPath: stdProject, relPath: cleanNew),
                    projectPath: stdProject,
                    relPath: cleanNew,
                    title: plan.title,
                    goal: plan.goal,
                    content: plan.content,
                    authorAI: plan.authorAI,
                    createdAt: plan.createdAt,
                    updatedAt: plan.updatedAt,
                    tasks: plan.tasks,
                    isArchived: plan.isArchived
                ))
                if _selectedByProject[stdProject] == oldRel || _selectedByProject[stdProject] == plan.id {
                    _selectedByProject[stdProject] = cleanNew
                    saveStateLocked()
                }
                _ = reloadProjectLocked(projectPath: stdProject)
                outcome = (true, oldRel, cleanNew, nil)
            } catch {
                outcome = (false, plan.relPath, cleanNew, "move failed: \(error.localizedDescription)")
            }
        }

        if outcome.0 { notifyChange() }
        return outcome
    }

    func deletePlanByQuery(projectPath: String, query: String) -> (ok: Bool, rel: String, title: String, error: String?) {
        let stdProject = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        var outcome: (Bool, String, String, String?) = (false, query, query, "plan not found")

        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: stdProject, query: query) else {
                let label = query.isEmpty ? "active plan" : query
                outcome = (false, label, label, "plan not found: '\(label)'")
                return
            }
            let found = _plans[idx]
            let dir = resolvePlansDirectoryLocked(projectPath: stdProject)
            let fileURL = dir.appendingPathComponent(found.relPath).standardizedFileURL
            if FileManager.default.fileExists(atPath: fileURL.path) {
                do {
                    try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
                } catch {
                    outcome = (false, found.relPath, found.title, "delete failed: \(error.localizedDescription)")
                    return
                }
            }
            if _selectedByProject[stdProject] == found.relPath || _selectedByProject[stdProject] == found.id {
                _selectedByProject.removeValue(forKey: stdProject)
                saveStateLocked()
            }
            _ = reloadProjectLocked(projectPath: stdProject)
            outcome = (true, found.relPath, found.title, nil)
        }

        if outcome.0 { notifyChange() }
        return outcome
    }

    func exportPlanForAI(_ plan: ProjectPlan) -> String {
        var lines: [String] = [
            "# PLAN: \(plan.title) (`\(plan.relPath)`)",
            "Source: dump-src"
        ]
        if !plan.authorAI.isEmpty {
            lines.append("Last updated by: \(plan.authorAI)")
        }
        lines.append("")
        if !plan.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append(plan.content.trimmingCharacters(in: .newlines))
        }
        lines.append("")
        lines.append("> Plan actions: `## @@plan: \(plan.title)` (create/update or `#append`), `## @@plan-replace: \(plan.title)` (`change this :` / `to this :`), `## @@plan-insert: \(plan.title) after <anchor>`, `## @@plan-move: \(plan.relPath) -> <new.md>`, `## @@plan-delete: \(plan.relPath)`, `## @@plan-tree`, `## @@plan-read`, `## @@plan-search: <query>`.")
        lines.append("> Visual blocks supported inside plans: ```` ```chart ```` JSON (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`), ```` ```mermaid ```` (`flowchart` with `subgraph`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`), `> [!NOTE]`/`[!TIP]`/`[!WARNING]`/`[!IDEA]` callouts, Markdown tables, and `- [ ]` checkboxes.")
        return lines.joined(separator: "\n")
    }

    func exportPlansBundleForAI(_ plans: [ProjectPlan]) -> String {
        if plans.count == 1, let first = plans.first {
            return exportPlanForAI(first)
        }
        var chunks: [String] = ["# PLANS DUMP (\(plans.count) plans)", "Source: dump-src", ""]
        for p in plans {
            chunks.append("======================================================================")
            chunks.append("PLAN: \(p.title) (\(p.relPath))")
            chunks.append("======================================================================")
            chunks.append(p.content.trimmingCharacters(in: .newlines))
            chunks.append("")
        }
        chunks.append("> Manage plans with `## @@plan-tree`, `## @@plan-read`, `## @@plan-search`, `## @@plan: <Title>`, `## @@plan-replace: <Title>`, `## @@plan-insert: <Title> after <anchor>`, `## @@plan-move: <old> -> <new>`, `## @@plan-delete: <Title>`.")
        chunks.append("> Plans natively render ```` ```chart ```` (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`) and ```` ```mermaid ```` (`flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`).")
        return chunks.joined(separator: "\n")
    }
}

enum AppTheme: String, Codable {
    case light = "light"
    case dark = "dark"
    case system = "system"

    var displayTitle: String {
        switch self {
        case .light:  return L10n.t("Light", "Clair")
        case .dark:   return L10n.t("Dark", "Sombre")
        case .system: return L10n.t("Automatic (macOS)", "Automatique (macOS)")
        }
    }
}

func isLightThemeActive() -> Bool {
    switch CommandSettingsStore.shared.settings.theme {
    case .light:  return true
    case .dark:   return false
    case .system:
        let match = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        return match != .darkAqua
    }
}

func applyAppTheme() {
    let theme = CommandSettingsStore.shared.settings.theme
    let applyBlock = {
        let appearance: NSAppearance? = {
            switch theme {
            case .light:  return NSAppearance(named: .aqua)
            case .dark:   return NSAppearance(named: .darkAqua)
            case .system: return nil
            }
        }()
        NSApp.appearance = appearance
        for win in NSApp.windows {
            win.appearance = appearance
        }
    }
    if Thread.isMainThread {
        applyBlock()
    } else {
        DispatchQueue.main.async { applyBlock() }
    }
}

enum AppLanguage: String, Codable {
    case auto = "auto"
    case english = "en"
    case french = "fr"

    var displayTitle: String {
        switch self {
        case .auto:    return L10n.t("Automatic (macOS)", "Automatique (macOS)")
        case .english: return "English"
        case .french:  return "Français"
        }
    }
}

enum L10n {
    static var current: AppLanguage {
        let choice = CommandSettingsStore.shared.settings.language
        if choice == .auto {
            let pref = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return pref.hasPrefix("fr") ? .french : .english
        }
        return choice
    }

    static var isFrench: Bool { current == .french }

    static func t(_ en: String, _ fr: String) -> String {
        return isFrench ? fr : en
    }
}

enum CommandSecurityMode: String, Codable {
    case prompt = "prompt"
    case allowlist = "allowlist"
    case auto = "auto"

    var displayTitle: String {
        switch self {
        case .prompt:    return L10n.t("Ask me every time (Safest)", "Toujours me demander (Recommandé)")
        case .allowlist: return L10n.t("Only allow my trusted list", "Uniquement ma liste autorisée")
        case .auto:      return L10n.t("Run automatically", "Exécuter automatiquement")
        }
    }
}

enum CommandCopyMode: String, Codable {
    case standalone = "standalone"
    case explicit = "explicit"
    case always = "always"

    var displayTitle: String {
        switch self {
        case .standalone: return L10n.t("Automatically when standalone", "Automatique si commande seule")
        case .explicit:   return L10n.t("Only when #copy is requested", "Seulement avec #copy / #copier")
        case .always:     return L10n.t("Always copy output", "Toujours copier le résultat")
        }
    }
}

enum TerminalAppChoice: String, Codable {
    case auto = "auto"
    case terminal = "Terminal"
    case ghostty = "Ghostty"
    case iterm = "iTerm"
    case warp = "Warp"

    var displayTitle: String {
        switch self {
        case .auto:     return L10n.t("Auto-Detect Running Terminal", "Détection automatique")
        case .terminal: return "Terminal.app"
        case .ghostty:  return "Ghostty"
        case .iterm:    return "iTerm2"
        case .warp:     return "Warp"
        }
    }
}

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
        switch kind {
        case "calendar-add", "calendar-edit", "calendar-move": return .calendarWrite
        case "calendar-delete": return .calendarDelete
        case "reminders-add", "reminders-edit", "reminders-move", "reminders-done", "reminders-undo": return .remindersWrite
        case "reminders-delete": return .remindersDelete
        case "mail-draft", "mail-reply", "mail-mark": return .mailDraft
        case "mail-send", "mail-move", "mail-delete": return .mailDestructive
        case "messages-draft": return .messagesDraft
        case "messages-send": return .messagesSend
        case "contacts-add", "contacts-edit", "contacts-delete": return .contacts
        case "open", "shortcut": return .linksAndShortcuts
        case "api", "ws": return .apiAndWs
        default: return nil
        }
    }
}

final class BatchPermissionContext {
    private let lock = NSLock()
    private var remainingByCategory: [AIPermissionCategory: Int] = [:]
    private var approvedCategories = Set<AIPermissionCategory>()
    private var remainingShellCount: Int = 0
    private var shellApprovedInBatch: Bool = false

    init(frames: [FrameContext]) {
        for f in frames {
            if let cat = AIPermissionCategory.category(forKind: f.kind) {
                remainingByCategory[cat, default: 0] += 1
            } else if f.kind == "command" || f.kind == "terminal" {
                remainingShellCount += 1
            }
        }
    }

    func isApprovedInBatch(_ category: AIPermissionCategory) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return approvedCategories.contains(category)
    }

    func approveBatch(for category: AIPermissionCategory) {
        lock.lock(); defer { lock.unlock() }
        approvedCategories.insert(category)
    }

    func peekRemaining(for category: AIPermissionCategory) -> Int {
        lock.lock(); defer { lock.unlock() }
        return max(1, remainingByCategory[category] ?? 1)
    }

    func markConsumed(for category: AIPermissionCategory) {
        lock.lock(); defer { lock.unlock() }
        let cur = remainingByCategory[category] ?? 0
        if cur > 0 { remainingByCategory[category] = cur - 1 }
    }

    func isShellApprovedInBatch() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return shellApprovedInBatch
    }

    func approveShellBatch() {
        lock.lock(); defer { lock.unlock() }
        shellApprovedInBatch = true
    }

    func peekShellRemaining() -> Int {
        lock.lock(); defer { lock.unlock() }
        return max(1, remainingShellCount)
    }

    func markShellConsumed() {
        lock.lock(); defer { lock.unlock() }
        if remainingShellCount > 0 { remainingShellCount -= 1 }
    }
}

struct AppSettings: Codable {
    var theme: AppTheme
    var language: AppLanguage
    var actionColor: ActionColorChoice
    var soundEnabled: Bool
    var projectsGalleryMode: Bool
    var activitySideBySide: Bool
    var commandSecurityMode: CommandSecurityMode
    var allowedCommandPrefixes: [String]
    var commandCopyMode: CommandCopyMode
    var terminalApp: TerminalAppChoice
    var commandTimeoutSeconds: Double
    var gitCheckpointMode: GitCheckpointMode
    var aiPermissions: [String: AIPermissionMode]
    var batchConfirmEnabled: Bool
    var notifyOnAutoActions: Bool

    static func defaultAIPermissionsMap() -> [String: AIPermissionMode] {
        var map: [String: AIPermissionMode] = [:]
        for cat in AIPermissionCategory.allCases {
            map[cat.rawValue] = cat.defaultMode
        }
        return map
    }

    static let defaultSettings = AppSettings(
        theme: .light,
        language: .auto,
        actionColor: .cyan,
        soundEnabled: true,
        projectsGalleryMode: true,
        activitySideBySide: false,
        commandSecurityMode: .prompt,
        allowedCommandPrefixes: [],
        commandCopyMode: .standalone,
        terminalApp: .auto,
        commandTimeoutSeconds: 30.0,
        gitCheckpointMode: .turn,
        aiPermissions: defaultAIPermissionsMap(),
        batchConfirmEnabled: true,
        notifyOnAutoActions: true
    )

    init(
        theme: AppTheme = .light,
        language: AppLanguage,
        actionColor: ActionColorChoice = .cyan,
        soundEnabled: Bool,
        projectsGalleryMode: Bool,
        activitySideBySide: Bool,
        commandSecurityMode: CommandSecurityMode,
        allowedCommandPrefixes: [String],
        commandCopyMode: CommandCopyMode,
        terminalApp: TerminalAppChoice,
        commandTimeoutSeconds: Double,
        gitCheckpointMode: GitCheckpointMode = .turn,
        aiPermissions: [String: AIPermissionMode] = AppSettings.defaultAIPermissionsMap(),
        batchConfirmEnabled: Bool = true,
        notifyOnAutoActions: Bool = true
    ) {
        self.theme = theme
        self.language = language
        self.actionColor = actionColor
        self.soundEnabled = soundEnabled
        self.projectsGalleryMode = projectsGalleryMode
        self.activitySideBySide = activitySideBySide
        self.commandSecurityMode = commandSecurityMode
        self.allowedCommandPrefixes = allowedCommandPrefixes
        self.commandCopyMode = commandCopyMode
        self.terminalApp = terminalApp
        self.commandTimeoutSeconds = commandTimeoutSeconds
        self.gitCheckpointMode = gitCheckpointMode
        self.aiPermissions = aiPermissions
        self.batchConfirmEnabled = batchConfirmEnabled
        self.notifyOnAutoActions = notifyOnAutoActions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = AppSettings.defaultSettings
        self.theme = try c.decodeIfPresent(AppTheme.self, forKey: .theme) ?? def.theme
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? def.language
        self.actionColor = try c.decodeIfPresent(ActionColorChoice.self, forKey: .actionColor) ?? def.actionColor
        self.soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? def.soundEnabled
        self.projectsGalleryMode = try c.decodeIfPresent(Bool.self, forKey: .projectsGalleryMode) ?? def.projectsGalleryMode
        self.activitySideBySide = try c.decodeIfPresent(Bool.self, forKey: .activitySideBySide) ?? def.activitySideBySide
        self.commandSecurityMode = try c.decodeIfPresent(CommandSecurityMode.self, forKey: .commandSecurityMode) ?? def.commandSecurityMode
        self.allowedCommandPrefixes = try c.decodeIfPresent([String].self, forKey: .allowedCommandPrefixes) ?? def.allowedCommandPrefixes
        self.commandCopyMode = try c.decodeIfPresent(CommandCopyMode.self, forKey: .commandCopyMode) ?? def.commandCopyMode
        self.terminalApp = try c.decodeIfPresent(TerminalAppChoice.self, forKey: .terminalApp) ?? def.terminalApp
        self.commandTimeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .commandTimeoutSeconds) ?? def.commandTimeoutSeconds
        self.gitCheckpointMode = try c.decodeIfPresent(GitCheckpointMode.self, forKey: .gitCheckpointMode) ?? def.gitCheckpointMode
        self.aiPermissions = try c.decodeIfPresent([String: AIPermissionMode].self, forKey: .aiPermissions) ?? def.aiPermissions
        self.batchConfirmEnabled = try c.decodeIfPresent(Bool.self, forKey: .batchConfirmEnabled) ?? def.batchConfirmEnabled
        self.notifyOnAutoActions = try c.decodeIfPresent(Bool.self, forKey: .notifyOnAutoActions) ?? def.notifyOnAutoActions
    }
}

final class CommandSettingsStore {
    static let shared = CommandSettingsStore()

    private let fileURL: URL
    private let queue = DispatchQueue(label: "clipboard-router.settings")
    private(set) var settings: AppSettings = .defaultSettings

    init() {
        self.fileURL = appSupportDirectory().appendingPathComponent("settings.json")
        load()
    }

    func load() {
        queue.sync {
            guard FileManager.default.fileExists(atPath: fileURL.path),
                  let data = try? Data(contentsOf: fileURL),
                  let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
                settings = .defaultSettings
                return
            }
            settings = decoded
        }
    }

    func update(notify: Bool = true, _ mutate: (inout AppSettings) -> Void) {
        queue.sync {
            mutate(&settings)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(settings) {
                try? data.write(to: fileURL)
            }
        }
        if notify {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .routerSettingsDidChange, object: nil)
            }
        }
    }

    func addAllowedPrefix(_ prefix: String) {
        let clean = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        update { s in
            if !s.allowedCommandPrefixes.contains(clean) {
                s.allowedCommandPrefixes.append(clean)
                s.allowedCommandPrefixes.sort { $0.lowercased() < $1.lowercased() }
            }
        }
    }

    func removeAllowedPrefix(at index: Int) {
        update { s in
            guard index >= 0 && index < s.allowedCommandPrefixes.count else { return }
            s.allowedCommandPrefixes.remove(at: index)
        }
    }

    func permissionMode(for category: AIPermissionCategory) -> AIPermissionMode {
        return queue.sync {
            settings.aiPermissions[category.rawValue] ?? category.defaultMode
        }
    }

    func setPermissionMode(_ mode: AIPermissionMode, for category: AIPermissionCategory) {
        update { s in
            s.aiPermissions[category.rawValue] = mode
        }
    }

    func applyPermissionPreset(_ preset: String) {
        update { s in
            var map: [String: AIPermissionMode] = [:]
            for cat in AIPermissionCategory.allCases {
                switch preset {
                case "fluid":
                    map[cat.rawValue] = .notify
                case "strict":
                    map[cat.rawValue] = .ask
                default:
                    map[cat.rawValue] = cat.defaultMode
                }
            }
            s.aiPermissions = map
            if preset == "fluid" {
                s.notifyOnAutoActions = true
                s.batchConfirmEnabled = true
            }
        }
    }
}

struct SkillItem: Equatable {
    let id: String
    let relPath: String
    let folder: String
    let fileName: String
    let name: String
    let description: String
    let language: String
    let tags: [String]
    let body: String
    let rawContent: String
    var isActive: Bool
    let fileURL: URL

    var estimatedTokens: Int {
        return max(1, rawContent.count / 4)
    }
}

final class SkillStore {
    static let shared = SkillStore()

    let skillsRoot: URL
    private let stateFileURL: URL
    private let queue = DispatchQueue(label: "clipboard-router.skills")
    private(set) var skills: [SkillItem] = []
    private(set) var folders: [String] = []
    private var activeMap: [String: Bool] = [:]

    init() {
        self.skillsRoot = appSupportDirectory().appendingPathComponent("skills", isDirectory: true)
        self.stateFileURL = appSupportDirectory().appendingPathComponent("skills-state.json")
        try? FileManager.default.createDirectory(at: skillsRoot, withIntermediateDirectories: true)
        loadState()
        reload(notify: false)
    }

    private func loadState() {
        guard FileManager.default.fileExists(atPath: stateFileURL.path),
              let data = try? Data(contentsOf: stateFileURL),
              let decoded = try? JSONDecoder().decode([String: Bool].self, from: data) else {
            activeMap = [:]
            return
        }
        activeMap = decoded
    }

    private func saveState() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(activeMap) {
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }

    func resolveSkillPath(_ rawPath: String) -> (resolved: URL, rel: String)? {
        var clean = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
        if clean.hasPrefix("skills/") { clean = String(clean.dropFirst(7)) }
        guard !clean.isEmpty, !clean.hasPrefix("/"), !clean.contains("\t"), !clean.contains("\n") else { return nil }
        let parts = clean.components(separatedBy: "/").filter { !$0.isEmpty }
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(where: { $0.hasPrefix(".") }) else { return nil }

        var rel = parts.joined(separator: "/")
        let ext = (rel as NSString).pathExtension.lowercased()
        if ext.isEmpty {
            rel += ".md"
        } else if !["md", "txt"].contains(ext) {
            rel = (rel as NSString).deletingPathExtension + ".md"
        }

        let target = skillsRoot.appendingPathComponent(rel).standardizedFileURL
        let rootStd = skillsRoot.standardizedFileURL
        guard target.path.hasPrefix(rootStd.path + "/") else { return nil }
        return (target, rel)
    }

    func parseFrontmatter(_ raw: String) -> (name: String?, description: String?, language: String?, tags: [String], activeDefault: Bool?, body: String) {
        let normalized = normalizeText(raw)
        let lines = normalized.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (nil, nil, nil, [], nil, normalized)
        }

        var endIdx = -1
        for i in 1..<lines.count {
            if lines[i].trimmingCharacters(in: .whitespaces) == "---" {
                endIdx = i
                break
            }
        }
        guard endIdx > 0 else {
            return (nil, nil, nil, [], nil, normalized)
        }

        var name: String?
        var desc: String?
        var lang: String?
        var tags: [String] = []
        var activeDefault: Bool?

        for i in 1..<endIdx {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colonIdx)...])
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            switch key {
            case "name", "title":
                if !val.isEmpty { name = val }
            case "description", "desc":
                if !val.isEmpty { desc = val }
            case "language", "lang":
                if !val.isEmpty { lang = val.lowercased() }
            case "active", "enabled":
                activeDefault = ["true", "yes", "1", "oui"].contains(val.lowercased())
            case "tags":
                let stripped = val.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                tags = stripped.components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' #")) }
                    .filter { !$0.isEmpty }
            default:
                break
            }
        }

        let body = lines[(endIdx + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
        return (name, desc, lang, tags, activeDefault, body)
    }

    func serializeSkill(name: String, description: String, language: String, tags: [String], body: String) -> String {
        let tagList = tags.isEmpty ? "[]" : "[\(tags.joined(separator: ", "))]"
        let cleanBody = body.trimmingCharacters(in: .newlines)
        return """
        ---
        name: \(name)
        description: \(description)
        language: \(language)
        tags: \(tagList)
        ---

        \(cleanBody)
        """ + "\n"
    }

    func reload(notify: Bool = true) {
        queue.sync {
            try? FileManager.default.createDirectory(at: skillsRoot, withIntermediateDirectories: true)
            let rootPath = skillsRoot.standardizedFileURL.path
            var discoveredSkills: [SkillItem] = []
            var discoveredFolders = Set<String>()

            if let enumerator = FileManager.default.enumerator(
                at: skillsRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                while let url = enumerator.nextObject() as? URL {
                    let std = url.standardizedFileURL
                    guard std.path.hasPrefix(rootPath + "/") else { continue }
                    let rel = String(std.path.dropFirst(rootPath.count + 1))
                    let isDir = (try? std.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false

                    if isDir {
                        discoveredFolders.insert(rel)
                        continue
                    }

                    let ext = std.pathExtension.lowercased()
                    guard ["md", "txt"].contains(ext),
                          let raw = try? String(contentsOf: std, encoding: .utf8) else { continue }

                    let parsed = parseFrontmatter(raw)
                    let parts = rel.components(separatedBy: "/")
                    let folder = parts.count > 1 ? parts.dropLast().joined(separator: "/") : "general"
                    if parts.count > 1 {
                        discoveredFolders.insert(folder)
                    }
                    let fileName = std.lastPathComponent
                    let stem = std.deletingPathExtension().lastPathComponent
                    let displayName = parsed.name ?? stem
                    let fallbackDesc = parsed.body
                        .components(separatedBy: "\n")
                        .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#*-> ")) }
                        .first { !$0.isEmpty } ?? ""
                    let displayDesc = parsed.description ?? String(fallbackDesc.prefix(120))
                    let isActive = activeMap[rel] ?? (parsed.activeDefault ?? true)

                    discoveredSkills.append(SkillItem(
                        id: rel,
                        relPath: rel,
                        folder: folder,
                        fileName: fileName,
                        name: displayName,
                        description: displayDesc,
                        language: parsed.language ?? "all",
                        tags: parsed.tags,
                        body: parsed.body,
                        rawContent: raw,
                        isActive: isActive,
                        fileURL: std
                    ))
                }
            }

            self.folders = discoveredFolders.sorted { $0.lowercased() < $1.lowercased() }
            self.skills = discoveredSkills.sorted {
                if $0.folder != $1.folder {
                    return $0.folder.lowercased() < $1.folder.lowercased()
                }
                return $0.name.lowercased() < $1.name.lowercased()
            }
        }

        if notify {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .routerSkillsDidChange, object: nil)
            }
        }
    }

    var activeSkills: [SkillItem] {
        return skills.filter { $0.isActive }
    }

    func setActive(_ relPath: String, _ active: Bool) {
        queue.sync {
            activeMap[relPath] = active
            saveState()
            if let idx = skills.firstIndex(where: { $0.relPath == relPath }) {
                skills[idx].isActive = active
            }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerSkillsDidChange, object: nil)
        }
    }

    func setFolderActive(_ folder: String, _ active: Bool) {
        queue.sync {
            for idx in skills.indices where skills[idx].folder == folder {
                let rel = skills[idx].relPath
                activeMap[rel] = active
                skills[idx].isActive = active
            }
            saveState()
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerSkillsDidChange, object: nil)
        }
    }

    func renameStateKey(from oldRel: String, to newRel: String) {
        queue.sync {
            if let val = activeMap.removeValue(forKey: oldRel) {
                activeMap[newRel] = val
                saveState()
            }
        }
    }

    @discardableResult
    func createFolder(_ folderName: String) -> Bool {
        let clean = folderName.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ \t\n"))
        guard !clean.isEmpty, !clean.contains(".."), !clean.hasPrefix(".") else { return false }
        let dirURL = skillsRoot.appendingPathComponent(clean, isDirectory: true).standardizedFileURL
        guard dirURL.path.hasPrefix(skillsRoot.standardizedFileURL.path + "/") else { return false }
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            reload()
            return true
        } catch {
            return false
        }
    }

    func matchingSkills(for query: String) -> [SkillItem] {
        var q = query.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        if q.hasPrefix("./") { q = String(q.dropFirst(2)) }
        if q.hasPrefix("skills/") { q = String(q.dropFirst(7)) }
        guard !q.isEmpty else { return skills }

        if q.lowercased() == "active" || q.lowercased() == "actifs" {
            return activeSkills
        }

        if q.hasPrefix("#") || q.hasPrefix("@") {
            let tagQ = q.replacingOccurrences(of: "^[#@]+", with: "", options: .regularExpression).lowercased()
            return skills.filter { s in
                s.tags.contains { $0.lowercased() == tagQ } || s.folder.lowercased() == tagQ
            }
        }

        let dirPrefix = q.hasSuffix("/") ? q : q + "/"
        let folderHits = skills.filter { $0.folder.lowercased() == q.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() || $0.relPath.lowercased().hasPrefix(dirPrefix.lowercased()) }
        if !folderHits.isEmpty { return folderHits }

        if let resolved = resolveSkillPath(q),
           let exact = skills.first(where: { $0.relPath.lowercased() == resolved.rel.lowercased() }) {
            return [exact]
        }

        let low = q.lowercased()
        return skills.filter {
            $0.relPath.lowercased().contains(low) ||
            $0.name.lowercased().contains(low) ||
            $0.description.lowercased().contains(low) ||
            fnmatch(low, $0.relPath.lowercased(), 0) == 0
        }
    }

    func buildSkillTreeText(filter: String = "") -> String {
        let list = filter.isEmpty ? skills : matchingSkills(for: filter)
        if list.isEmpty && folders.isEmpty {
            return "(no skills created yet)"
        }
        var lines: [String] = []
        let grouped = Dictionary(grouping: list, by: { $0.folder })
        let allFolderNames = Set(grouped.keys).union(filter.isEmpty ? Set(folders) : []).sorted()
        for folder in allFolderNames {
            lines.append("\(folder)/")
            let items = grouped[folder] ?? []
            if items.isEmpty {
                lines.append("  (empty)")
            } else {
                for s in items {
                    let state = s.isActive ? "ACTIVE" : "OFF"
                    let desc = s.description.isEmpty ? "" : " - \(s.description)"
                    lines.append("  - [\(state)] \(s.relPath) (\(s.name))\(desc)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    func buildManagerPrompt() -> String {
        let active = activeSkills
        let catalogLines: String = active.isEmpty
            ? L10n.t("  (No active skills yet - create one with `## @@skill-create: <folder>/<name>.md`)", "  (Aucune compétence active - créez-en une avec `## @@skill-create: <dossier>/<nom>.md`)")
            : active.map { s in
                let desc = s.description.isEmpty ? s.name : s.description
                return "- `\(s.relPath)` - **\(s.name)**: \(desc)"
            }.joined(separator: "\n")

        if L10n.isFrench {
            return """
            # GESTIONNAIRE CLIP DUMP & ROUTEUR D'ACTIONS (@@)

            Tu es connecté à **Clip Dump** (routeur macOS natif par Saif Wahabi). Émets tes actions au niveau racine avec `## @@<action>: <cible>` (séparées par une ligne vide ; jamais dans un bloc de code sauf si c'est du texte exemple).

            ## 1. Fichiers, Code & Documentation
            - `## @@filetree[: <dossier> depth=<N>]` · `## @@grep: <motif> [in <chemin>]`
            - `## @@read: <chemin>` (`::outline`, `::Symbole`, `:L1-L50`, `::ocr` image, pages PDF)
            - `## @@full: <chemin>` · `## @@replace: <chemin>` (`remplacer ceci :` / `par ceci :`) · `## @@insert: <chemin> après <repère>`
            - `## @@move: <ancien> -> <nouveau>` · `## @@delete: <chemin>` · `## @@restore[: latest|<fichier>]` · `## @@docs: <sous-chemin>`

            ## 2. Commandes, Terminal & Git
            - `## @@command: <cmd> [#copy]` · `## @@terminal: <cmd>` · `## @@git: <status|diff|log|branch|add|commit|checkpoint "msg">`

            ## 3. Plans & Blocs Visuels
            - `## @@ai: <Nom>` · `## @@plan-tree` · `## @@plan-read[: <Titre|all>]` · `## @@plan-search: <motif>`
            - `## @@plan: <Titre>` (`#append`) · `## @@plan-replace: <Titre>` · `## @@plan-insert: <Titre> après <repère>` · `## @@plan-move` · `## @@plan-delete`
            - Blocs supportés : `- [ ]`, ```` ```chart ````, ```` ```mermaid ````, scripts exécutables (`zsh`/`python`/`node`/`swift`), ```` ```actions ```` (`Label | cmd:...`), `<details><summary>...</summary>...</details>`, `> [!TIP]`.

            ## 4. Vie Quotidienne macOS (Calendrier, Rappels, Minuteurs, Mail, Messages, Plans)
            - **Calendrier :** `@@calendar-list`, `@@calendar-read[: today|tomorrow|7d|YYYY-MM-DD]`, `@@calendar-find: <texte>`, `@@calendar-free[: today|tomorrow|7d|YYYY-MM-DD | min_min | HH:mm-HH:mm]`, `@@calendar-add: <Titre> | <YYYY-MM-DD HH:mm> [| min] [| cal] [| lieu]`, `@@calendar-edit`, `@@calendar-move`, `@@calendar-delete`
            - **Rappels :** `@@reminders-lists`, `@@reminders-read[: all|today|tomorrow|overdue|completed|<liste>]`, `@@reminders-find: <texte>`, `@@reminders-add: <Titre> [| échéance] [| liste] [| low|med|high]`, `@@reminders-edit`, `@@reminders-move`, `@@reminders-done`, `@@reminders-undo`, `@@reminders-delete`
            - **Minuteurs :** `@@timer-start: <25m|1h30m|90s> [| label]`, `@@timer-list`, `@@timer-pause`, `@@timer-resume`, `@@timer-edit: <id> | <+5m|durée>`, `@@timer-stop`
            - **Mail & Messages :** `@@mail-read[: count|unread|flagged]`, `@@mail-find`, `@@mail-open`, `@@mail-draft: <à> | <sujet>`, `@@mail-reply`, `@@mail-send`, `@@mail-mark`, `@@mail-move`, `@@mail-delete`, `@@contacts-find: <nom|all>`, `@@contacts-add: <Nom> [| tél] [| email] [| société]`, `@@contacts-edit: <nom>` (corps `clé: valeur`), `@@contacts-delete: <nom>`, `@@messages-draft: <nom|tél>`, `@@messages-send: <nom|tél>`, `@@messages-read`, `@@messages-find`
            - **Navigation & Raccourcis :** `@@open: <url> [| App]`, `@@reveal: <chemin>`, `@@app-open: <App>`, `@@maps: <lieu>`, `@@maps-route: <de> -> <à> [| transit|walk|drive]`, `@@web-search: <requête> [#google|#youtube|#maps|#github]`, `@@shortcut: <Nom>`
            - **API & WebSocket :** `@@api-secrets` (noms Keychain uniquement), `@@api: <METHOD> <url> [#confirm]` (lignes `header`/`query`/`timeout:`/`body:`, `POST`/`PUT`/`PATCH`/`DELETE` confirmés, secrets `{{secret:NAME}}` masqués en `[REDACTED:NAME]`), `@@ws: <ws://|wss://url>` (`header`/`timeout:`/`expect:`/`send:`)

            ## 5. Compétences (Skills)
            - `@@skill-tree`, `@@skill-read: <dossier/fichier.md>`, `@@skill-search`, `@@skill-create`, `@@skill-edit`, `@@skill-insert`, `@@skill-move`, `@@skill-delete`, `@@skill-enable`, `@@skill-disable`

            ## Compétences actives disponibles
            \(catalogLines)
            """
        } else {
            return """
            # CLIP DUMP MASTER PROMPT & ACTION ROUTER (@@)

            You are connected to **Clip Dump** (native macOS router by Saif Wahabi). Emit root-level frames starting with `## @@<action>: <target>` separated by blank lines. Load active skills or read files first whenever context is missing.

            ## 1. Files, Code & Docs
            - `## @@filetree[: <dir> depth=<N>]` · `## @@grep: <pattern> [in <dir_or_glob>]`
            - `## @@read: <path>` (supports `::outline`, `::Symbol`, `:L1-L50`, `::ocr` image, PDF page ranges)
            - `## @@full: <path>` · `## @@replace: <path>` (`change this :` / `to this :` blocks) · `## @@insert: <path> after <anchor>`
            - `## @@move: <old> -> <new>` · `## @@delete: <path>` · `## @@restore[: latest|<file>]` · `## @@docs: <subpath>`

            ## 2. Shell, Terminal & Git
            - `## @@command: <cmd> [#copy]` · `## @@terminal: <cmd>` · `## @@git: <status|diff|log|branch|add|commit|checkpoint "msg">`

            ## 3. Project Plans & Rich UI
            - `## @@ai: <ModelName>` · `## @@plan-tree[: <q>]` · `## @@plan-read[: <title|all>]` · `## @@plan-search: <q>`
            - `## @@plan: <Title>` (`#append`) · `## @@plan-replace: <Title>` · `## @@plan-insert: <Title> after <anchor>` · `## @@plan-move` · `## @@plan-delete`
            - Rich UI rendered natively: `- [ ]` checkboxes, ```` ```chart ```` JSON (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`), ```` ```mermaid ```` (`flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`), runnable scripts (`zsh`/`python`/`node`/`swift`), ```` ```actions ```` (`Label | cmd:...` / `term:...` / `url:...` / `copy:...`), `<details><summary>...</summary>...</details>`, `> [!TIP]` callouts, tables.

            ## 4. Native macOS Life Suite (Zero-Idle)
            - **Calendar:** `@@calendar-list`, `@@calendar-read[: today|tomorrow|7d|YYYY-MM-DD|A..B]`, `@@calendar-find: <q> [| range]`, `@@calendar-free[: today|tomorrow|7d|YYYY-MM-DD | min_min | HH:mm-HH:mm]`, `@@calendar-add: <Title> | <YYYY-MM-DD HH:mm> [| min] [| cal] [| loc]`, `@@calendar-edit` (`key: value` body), `@@calendar-move: <q> | <new_start>`, `@@calendar-delete`
            - **Reminders:** `@@reminders-lists`, `@@reminders-read[: all|today|tomorrow|overdue|completed|<list>]`, `@@reminders-find: <q> [#all]`, `@@reminders-add: <Title> [| due] [| list] [| low|med|high]`, `@@reminders-edit`, `@@reminders-move: <q> -> <list>`, `@@reminders-done`, `@@reminders-undo`, `@@reminders-delete`
            - **Timers:** `@@timer-start: <25m|1h30m|90s> [| label]`, `@@timer-list`, `@@timer-pause`, `@@timer-resume`, `@@timer-edit: <id> | <+5m|dur>`, `@@timer-stop`
            - **Mail & Messages:** `@@mail-read[: count|unread|flagged]`, `@@mail-find`, `@@mail-open`, `@@mail-draft: <to_or_name> | <subject>`, `@@mail-reply`, `@@mail-send`, `@@mail-mark`, `@@mail-move`, `@@mail-delete`, `@@contacts-find: <name|all>`, `@@contacts-add: <Full Name> [| phone] [| email] [| company]`, `@@contacts-edit: <name>` (`key: value` body), `@@contacts-delete: <name>`, `@@messages-draft: <name_or_phone>`, `@@messages-send`, `@@messages-read`, `@@messages-find`
            - **Navigation & Shortcuts:** `@@open: <url> [| App]`, `@@reveal: <path>`, `@@app-open: <App>`, `@@maps: <place> [#apple]`, `@@maps-route: <from> -> <to> [| transit|walk|drive] [#apple]`, `@@web-search: <q> [#google|#youtube|#maps|#github|#perplexity]`, `@@shortcut: <Name>`
            - **API & WebSocket:** `@@api-secrets` (Keychain key names only), `@@api: <METHOD> <url> [#confirm]` (`header`/`query`/`timeout:`/`body:` lines; `POST`/`PUT`/`PATCH`/`DELETE` confirm first; `{{secret:NAME}}` substituted in memory and scrubbed as `[REDACTED:NAME]`), `@@ws: <ws://|wss://url>` (`header`/`timeout:`/`expect:`/`send:`)

            ## 5. Skills Catalog
            - Manage skills via `@@skill-tree`, `@@skill-read: <folder/file.md>`, `@@skill-search`, `@@skill-create`, `@@skill-edit`, `@@skill-insert`, `@@skill-move`, `@@skill-delete`, `@@skill-enable`, `@@skill-disable`.

            ## Active Skills
            \(catalogLines)
            """
        }
    }

    func buildSkillImprovementPrompt(for skill: SkillItem) -> String {
        if L10n.isFrench {
            return """
            Voici une compétence existante à améliorer (`\(skill.relPath)`).
            Propose une version plus claire, plus précise et directement utilisable en répondant avec `## @@skill-edit: \(skill.relPath)` (blocs `remplacer ceci :` / `par ceci :`) ou `## @@skill-create: \(skill.relPath)`.

            ```markdown
            \(skill.rawContent)
            ```
            """
        } else {
            return """
            Review and improve this skill (`\(skill.relPath)`).
            Return your improvements directly using `## @@skill-edit: \(skill.relPath)` (`change this :` / `to this :` blocks) or `## @@skill-create: \(skill.relPath)`.

            ```markdown
            \(skill.rawContent)
            ```
            """
        }
    }
}

// MARK: - 5. Frame Model & Source Detection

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

// MARK: - 6. Frame & Tag Extraction

func parseTag(_ text: String) -> (String, String) {
    let regex = try! NSRegularExpression(pattern: #"(?:^|\s+)(?:#([A-Za-z0-9_.-]+)|\[([^\]]+)\])\s*$"#)
    let nsText = text as NSString
    guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) else {
        return (text.trimmingCharacters(in: CharacterSet.whitespaces), "")
    }
    let tag = m.range(at: 1).location != NSNotFound ? nsText.substring(with: m.range(at: 1)) : nsText.substring(with: m.range(at: 2))
    let cleaned = nsText.substring(to: m.range.location).trimmingCharacters(in: CharacterSet.whitespaces)
    return (cleaned, tag)
}

func canonicalActionKind(_ rawKind: String) -> String {
    let k = rawKind.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        .trimmingCharacters(in: CharacterSet.whitespaces)
    switch k {
    case "filetree", "tree", "arborescence", "arbre", "dossiers":
        return "filetree"
    case "grep", "search", "find", "chercher", "rechercher", "trouver":
        return "grep"
    case "read", "fetch", "view", "lire", "voir", "ouvrir":
        return "read"
    case "delete", "rm", "remove", "supprimer", "effacer":
        return "delete"
    case "move", "mv", "rename", "deplacer", "renommer":
        return "move"
    case "docs", "doc", "notes", "rediger":
        return "docs"
    case "full", "write", "create", "fichier", "creer", "ecrire":
        return "full"
    case "replace", "edit", "change", "remplacer", "modifier", "changer", "editer":
        return "replace"
    case "insert", "add", "inserer", "ajouter":
        return "insert"
    case "command", "cmd", "run", "sh", "commande", "executer", "lancer":
        return "command"
    case "terminal", "term":
        return "terminal"
    case "audit", "verifier", "controle":
        return "audit"
    case "resume", "bilan", "synthese":
        return "resume"
    case "git":
        return "git"
    case "skill-tree", "skill-list", "skill-liste", "skills-tree", "skills-list", "competence-arbre", "competence-liste":
        return "skill-tree"
    case "skill-read", "skill-fetch", "skill-view", "skill-lire", "skill-voir", "competence-lire", "read-skill":
        return "skill-read"
    case "skill-search", "skill-grep", "skill-find", "skill-chercher", "skill-rechercher", "competence-chercher":
        return "skill-search"
    case "skill-create", "skill-full", "skill-write", "skill-new", "skill-creer", "skill-ecrire", "competence-creer":
        return "skill-create"
    case "skill-edit", "skill-replace", "skill-change", "skill-editer", "skill-modifier", "skill-remplacer", "competence-editer", "competence-modifier":
        return "skill-edit"
    case "skill-insert", "skill-add", "skill-inserer", "skill-ajouter", "competence-inserer":
        return "skill-insert"
    case "skill-move", "skill-mv", "skill-rename", "skill-deplacer", "skill-renommer", "competence-deplacer":
        return "skill-move"
    case "skill-delete", "skill-rm", "skill-remove", "skill-supprimer", "skill-effacer", "competence-supprimer":
        return "skill-delete"
    case "skill-enable", "skill-activate", "skill-activer", "competence-activer":
        return "skill-enable"
    case "skill-disable", "skill-deactivate", "skill-desactiver", "competence-desactiver":
        return "skill-disable"
    case "ai", "agent", "model", "ia":
        return "ai"
    case "plan-tree", "plan-list", "plan-liste", "plans-tree", "plans-list", "plan-arbre":
        return "plan-tree"
    case "plan-read", "plan-fetch", "plan-view", "plan-status", "plan-lire", "plan-voir":
        return "plan-read"
    case "plan-search", "plan-grep", "plan-find", "plan-chercher", "plan-rechercher":
        return "plan-search"
    case "plan", "plan-create", "plan-new", "plan-write", "plan-full", "plan-creer", "plan-ecrire", "roadmap", "checklist", "feuille-de-route":
        return "plan"
    case "plan-replace", "plan-edit", "plan-change", "plan-update", "plan-remplacer", "plan-modifier", "plan-editer":
        return "plan-replace"
    case "plan-insert", "plan-add", "plan-inserer", "plan-ajouter":
        return "plan-insert"
    case "plan-move", "plan-mv", "plan-rename", "plan-deplacer", "plan-renommer":
        return "plan-move"
    case "plan-delete", "plan-rm", "plan-remove", "plan-supprimer", "plan-effacer":
        return "plan-delete"
    case "calendar-list", "cal-list", "calendars", "calendrier-liste":
        return "calendar-list"
    case "calendar-read", "cal-read", "calendar", "cal", "calendrier-lire", "calendrier":
        return "calendar-read"
    case "calendar-find", "cal-find", "cal-search", "calendar-search", "calendrier-chercher":
        return "calendar-find"
    case "calendar-free", "cal-free", "calendar-slots", "cal-slots", "calendrier-libre":
        return "calendar-free"
    case "calendar-add", "cal-add", "calendar-create", "cal-create", "calendrier-ajouter":
        return "calendar-add"
    case "calendar-edit", "cal-edit", "calendar-update", "cal-update", "calendrier-modifier":
        return "calendar-edit"
    case "calendar-move", "cal-move", "cal-reschedule", "calendar-reschedule", "calendrier-deplacer":
        return "calendar-move"
    case "calendar-delete", "cal-delete", "cal-rm", "calendrier-supprimer":
        return "calendar-delete"
    case "reminders-lists", "reminder-lists", "rem-lists", "rappels-listes":
        return "reminders-lists"
    case "reminders-read", "reminder-read", "rem-read", "reminders", "rappels-lire", "rappels":
        return "reminders-read"
    case "reminders-find", "reminder-find", "rem-find", "rem-search", "rappels-chercher":
        return "reminders-find"
    case "reminders-add", "reminder-add", "rem-add", "reminders-create", "rappels-ajouter":
        return "reminders-add"
    case "reminders-edit", "reminder-edit", "rem-edit", "rem-update", "rappels-modifier":
        return "reminders-edit"
    case "reminders-move", "reminder-move", "rem-move", "rappels-deplacer":
        return "reminders-move"
    case "reminders-done", "reminder-done", "rem-done", "rem-complete", "rappels-terminer":
        return "reminders-done"
    case "reminders-undo", "reminder-undo", "rem-undo", "rem-reopen", "rappels-rouvrir":
        return "reminders-undo"
    case "reminders-delete", "reminder-delete", "rem-delete", "rem-rm", "rappels-supprimer":
        return "reminders-delete"
    case "timer-start", "timer", "timer-add", "focus", "pomodoro", "minuteur":
        return "timer-start"
    case "timer-list", "timers", "timer-read", "timer-status", "minuteur-liste":
        return "timer-list"
    case "timer-pause", "minuteur-pause":
        return "timer-pause"
    case "timer-resume", "minuteur-reprendre":
        return "timer-resume"
    case "timer-edit", "timer-add-time", "minuteur-modifier":
        return "timer-edit"
    case "timer-stop", "timer-cancel", "timer-delete", "timer-rm", "minuteur-stop":
        return "timer-stop"
    case "mail-read", "mail-list", "email-read", "emails", "mail-lire":
        return "mail-read"
    case "mail-find", "mail-search", "email-find", "email-search", "mail-chercher":
        return "mail-find"
    case "mail-open", "mail-view", "email-open", "mail-lire-corps":
        return "mail-open"
    case "mail-draft", "email-draft", "mail-brouillon":
        return "mail-draft"
    case "mail-reply", "email-reply", "mail-repondre":
        return "mail-reply"
    case "mail-send", "email-send", "mail-envoyer":
        return "mail-send"
    case "mail-mark", "mail-flag", "email-mark", "mail-marquer":
        return "mail-mark"
    case "mail-move", "mail-archive", "email-move", "mail-deplacer":
        return "mail-move"
    case "mail-delete", "mail-rm", "mail-trash", "email-delete", "mail-supprimer":
        return "mail-delete"
    case "contacts-find", "contact-find", "contact", "contacts", "contact-chercher":
        return "contacts-find"
    case "contacts-add", "contact-add", "contact-create", "contacts-create", "contact-ajouter":
        return "contacts-add"
    case "contacts-edit", "contact-edit", "contacts-update", "contact-update", "contact-modifier":
        return "contacts-edit"
    case "contacts-delete", "contact-delete", "contacts-rm", "contact-rm", "contact-supprimer":
        return "contacts-delete"
    case "messages-draft", "message-draft", "msg-draft", "sms-draft", "imessage-draft", "message-brouillon":
        return "messages-draft"
    case "messages-send", "message-send", "msg-send", "sms-send", "imessage-send", "message-envoyer":
        return "messages-send"
    case "messages-read", "message-read", "msg-read", "messages", "sms-read", "messages-lire":
        return "messages-read"
    case "messages-find", "message-find", "msg-find", "msg-search", "messages-chercher":
        return "messages-find"
    case "open", "open-url", "link", "url", "ouvrir-lien", "lien":
        return "open"
    case "reveal", "finder", "show-in-finder", "montrer":
        return "reveal"
    case "app-open", "launch", "open-app", "ouvrir-app":
        return "app-open"
    case "maps", "map", "place", "carte", "lieu":
        return "maps"
    case "maps-route", "directions", "route", "itineraire", "trajet":
        return "maps-route"
    case "web-search", "google", "search-web", "youtube", "chercher-web":
        return "web-search"
    case "shortcut", "shortcuts", "raccourci":
        return "shortcut"
    case "api", "http", "rest", "fetch-api":
        return "api"
    case "api-secrets", "secrets", "secret-list":
        return "api-secrets"
    case "ws", "websocket":
        return "ws"
    default:
        return k
    }
}

func parseRest(kind: String, rawRest: String) -> (target: String, anchorMode: String, anchor: String, tag: String, cleanRest: String) {
    let (cleanedNoTag, tag) = parseTag(rawRest)
    var cleaned = cleanedNoTag.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
    if cleaned.hasPrefix("./") { cleaned = String(cleaned.dropFirst(2)) }

    if kind == "plan-insert" {
        for (sep, mode) in [
            ("::after:", "after"), ("::apres:", "after"), ("::après:", "after"),
            ("::before:", "before"), ("::avant:", "before")
        ] {
            if let range = cleaned.range(of: sep, options: .caseInsensitive) {
                let left = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let right = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                return (left, mode, right, tag, cleanedNoTag)
            }
        }
        let afterRegex = try! NSRegularExpression(pattern: #"^(?:(.+?)\s+)?(?:after|apres|après)\s+(.+)$"#, options: .caseInsensitive)
        let nsCleaned = cleaned as NSString
        if let m = afterRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: nsCleaned.length)) {
            let left = m.range(at: 1).location != NSNotFound ? nsCleaned.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces) : ""
            let right = nsCleaned.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            return (left, "after", right, tag, cleanedNoTag)
        }
        let beforeRegex = try! NSRegularExpression(pattern: #"^(?:(.+?)\s+)?(?:before|avant)\s+(.+)$"#, options: .caseInsensitive)
        if let m = beforeRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: nsCleaned.length)) {
            let left = m.range(at: 1).location != NSNotFound ? nsCleaned.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces) : ""
            let right = nsCleaned.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            return (left, "before", right, tag, cleanedNoTag)
        }
    }

    if kind == "insert" || kind == "skill-insert" {
        for (sep, mode) in [
            ("::after:", "after"), ("::apres:", "after"), ("::après:", "after"),
            ("::before:", "before"), ("::avant:", "before")
        ] {
            if let range = cleaned.range(of: sep, options: .caseInsensitive) {
                let left = String(cleaned[..<range.lowerBound]).replacingOccurrences(of: "./", with: "")
                let right = String(cleaned[range.upperBound...])
                return (left, mode, right, tag, cleanedNoTag)
            }
        }
        let afterRegex = try! NSRegularExpression(pattern: #"^(\S+)\s+(?:after|apres|après)\s+(.+)$"#, options: .caseInsensitive)
        let nsCleaned = cleaned as NSString
        if let m = afterRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: nsCleaned.length)) {
            let left = nsCleaned.substring(with: m.range(at: 1)).replacingOccurrences(of: "./", with: "")
            let right = nsCleaned.substring(with: m.range(at: 2))
            return (left, "after", right, tag, cleanedNoTag)
        }
        let beforeRegex = try! NSRegularExpression(pattern: #"^(\S+)\s+(?:before|avant)\s+(.+)$"#, options: .caseInsensitive)
        if let m = beforeRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: nsCleaned.length)) {
            let left = nsCleaned.substring(with: m.range(at: 1)).replacingOccurrences(of: "./", with: "")
            let right = nsCleaned.substring(with: m.range(at: 2))
            return (left, "before", right, tag, cleanedNoTag)
        }
    }

    return (cleaned, "", "", tag, cleanedNoTag)
}

func extractFrames(root: URL, text: String, stamp: String, dryRun: Bool, source: String) -> [FrameContext] {
    let normalized = normalizeText(text)
    let lines = normalized.components(separatedBy: "\n")
    var headers: [(lineIndex: Int, kind: String, rest: String)] = []

    var inFenceChar = ""
    var inFenceLen = 0
    let fenceOpenRegex = try! NSRegularExpression(pattern: #"^[ \t]*(`{3,}|~{3,})"#)
    let headerRegex = try! NSRegularExpression(pattern: #"^[ \t]*(?:[#]{1,6}[ \t]*)?@@([\p{L}0-9_-]+)(?:[ \t]*(?::[ \t]*|[ \t]+)([^\n]+?))?[ \t]*$"#)
    let ruleRegex = try! NSRegularExpression(pattern: #"^[ \t]*-{2,}[ \t]*$"#)

    for (idx, line) in lines.enumerated() {
        let nsLine = line as NSString
        if !inFenceChar.isEmpty, let fc = inFenceChar.first {
            if isFenceClose(line, char: fc, minLen: inFenceLen) {
                inFenceChar = ""
                inFenceLen = 0
            }
            continue
        }

        if let m = fenceOpenRegex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) {
            let marker = nsLine.substring(with: m.range(at: 1))
            inFenceChar = String(marker.prefix(1))
            inFenceLen = marker.count
            continue
        }

        if let m = headerRegex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) {
            let rawKind = nsLine.substring(with: m.range(at: 1))
            let kind = canonicalActionKind(rawKind)
            let rest = m.range(at: 2).location != NSNotFound ? nsLine.substring(with: m.range(at: 2)).trimmingCharacters(in: CharacterSet.whitespaces) : ""
            headers.append((idx, kind, rest))
        }
    }

    var frames: [FrameContext] = []
    for (i, h) in headers.enumerated() {
        let parsed = parseRest(kind: h.kind, rawRest: h.rest)
        var startLine = h.lineIndex + 1
        if startLine < lines.count && ruleRegex.firstMatch(in: lines[startLine], range: NSRange(location: 0, length: (lines[startLine] as NSString).length)) != nil {
            startLine += 1
        }
        var endLine = (i + 1 < headers.count) ? headers[i + 1].lineIndex : lines.count
        if endLine > startLine && ruleRegex.firstMatch(in: lines[endLine - 1], range: NSRange(location: 0, length: (lines[endLine - 1] as NSString).length)) != nil {
            endLine -= 1
        }

        var chunk = Array(lines[startLine..<endLine])
        while !chunk.isEmpty && chunk[0].trimmingCharacters(in: CharacterSet.whitespaces).isEmpty { chunk.removeFirst() }
        while !chunk.isEmpty && ruleRegex.firstMatch(in: chunk.last!, range: NSRange(location: 0, length: (chunk.last! as NSString).length)) != nil { chunk.removeLast() }
        while !chunk.isEmpty && chunk.last!.trimmingCharacters(in: CharacterSet.whitespaces).isEmpty { chunk.removeLast() }

        frames.append(FrameContext(
            root: root,
            kind: h.kind,
            rawRest: parsed.cleanRest,
            target: parsed.target,
            anchorMode: parsed.anchorMode,
            anchor: parsed.anchor,
            tag: parsed.tag,
            body: chunk.joined(separator: "\n"),
            index: i + 1,
            stamp: stamp,
            dryRun: dryRun,
            source: source
        ))
    }
    return frames
}

// MARK: - 7. File I/O & Safety Guardrails

func resolveProjectFile(root: URL, rawPath: String) -> (resolved: URL, rel: String)? {
    if rawPath.isEmpty || rawPath.contains("\t") || rawPath.contains("\n") { return nil }
    var clean = rawPath.trimmingCharacters(in: CharacterSet.whitespaces)
    if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
    let parts = clean.components(separatedBy: "/")
    if clean.hasPrefix("/") || parts.contains("..") { return nil }
    if parts.contains(where: { excludedParts.contains($0) }) { return nil }
    if let name = parts.last, neverOverwrite.contains(name) { return nil }

    let target = root.appendingPathComponent(clean).standardizedFileURL
    let rootStandard = root.standardizedFileURL
    if !target.path.hasPrefix(rootStandard.path) { return nil }
    return (target, clean)
}

func saveUndoSnapshot(for fileURL: URL) -> String {
    guard FileManager.default.fileExists(atPath: fileURL.path),
          let data = try? Data(contentsOf: fileURL) else { return "" }
    let dir = appSupportDirectory().appendingPathComponent("undo", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let id = "\(UUID().uuidString)-\(String(sha256Hex(fileURL.path).prefix(8)))"
    let snapURL = dir.appendingPathComponent(id)
    try? data.write(to: snapURL, options: .atomic)
    return id
}

func revertActivityAction(event: RouterEvent, action: RouterEventAction) -> (ok: Bool, message: String) {
    let root = URL(fileURLWithPath: event.projectPath).standardizedFileURL
    switch action.badge {
    case "UPDATE", "DOCS", "PLAN":
        guard !action.backupId.isEmpty else {
            return (false, L10n.t("No snapshot saved for this edit", "Aucun instantané enregistré pour cette modification"))
        }
        let snapURL = appSupportDirectory().appendingPathComponent("undo", isDirectory: true).appendingPathComponent(action.backupId)
        guard let data = try? Data(contentsOf: snapURL),
              let (target, _) = resolveProjectFile(root: root, rawPath: action.target) else {
            return (false, L10n.t("Snapshot missing from disk", "Instantané introuvable sur le disque"))
        }
        do {
            try data.write(to: target, options: .atomic)
            return (true, L10n.t("Restored \(action.target)", "Restauré : \(action.target)"))
        } catch {
            return (false, error.localizedDescription)
        }

    case "NEW":
        guard let (target, _) = resolveProjectFile(root: root, rawPath: action.target),
              FileManager.default.fileExists(atPath: target.path) else {
            return (false, L10n.t("File already removed", "Le fichier n'existe plus"))
        }
        do {
            try FileManager.default.trashItem(at: target, resultingItemURL: nil)
            return (true, L10n.t("Moved new file \(action.target) to Trash", "Nouveau fichier \(action.target) mis à la corbeille"))
        } catch {
            return (false, error.localizedDescription)
        }

    case "DELETE":
        guard !action.backupId.isEmpty else {
            return (false, L10n.t("No snapshot saved for deleted file", "Aucun instantané pour le fichier supprimé"))
        }
        let snapURL = appSupportDirectory().appendingPathComponent("undo", isDirectory: true).appendingPathComponent(action.backupId)
        guard let data = try? Data(contentsOf: snapURL),
              let (target, _) = resolveProjectFile(root: root, rawPath: action.target) else {
            return (false, L10n.t("Snapshot missing from disk", "Instantané introuvable sur le disque"))
        }
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
            return (true, L10n.t("Restored deleted file \(action.target)", "Fichier supprimé restauré : \(action.target)"))
        } catch {
            return (false, error.localizedDescription)
        }

    case "MOVE":
        let parts = action.target.components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2,
              let (curURL, _) = resolveProjectFile(root: root, rawPath: parts[1]),
              let (origURL, _) = resolveProjectFile(root: root, rawPath: parts[0]) else {
            return (false, L10n.t("Cannot parse move target", "Impossible d'analyser le déplacement"))
        }
        do {
            try FileManager.default.moveItem(at: curURL, to: origURL)
            return (true, L10n.t("Moved back to \(parts[0])", "Déplacé vers \(parts[0])"))
        } catch {
            return (false, error.localizedDescription)
        }

    default:
        return (false, L10n.t("Action cannot be undone", "Cette action ne peut pas être annulée"))
    }
}

func revertEventBatch(event: RouterEvent) -> (ok: Bool, message: String) {
    var restoredCount = 0
    var errors: [String] = []
    let restorable = event.actions.filter { ["NEW", "UPDATE", "DELETE", "MOVE"].contains($0.badge) }
    guard !restorable.isEmpty else {
        return (false, L10n.t("No restorable file actions in this event", "Aucun fichier modifiable à restaurer dans cet événement"))
    }

    for action in restorable.reversed() {
        let res = revertActivityAction(event: event, action: action)
        if res.ok {
            restoredCount += 1
        } else {
            errors.append("\(action.target): \(res.message)")
        }
    }
    if errors.isEmpty {
        return (true, L10n.t("Restored all \(restoredCount) file(s)", "\(restoredCount) fichier(s) restauré(s)"))
    } else {
        return (false, L10n.t("Restored \(restoredCount), errors: \(errors.joined(separator: "; "))", "\(restoredCount) restauré(s), erreurs : \(errors.joined(separator: "; "))"))
    }
}

func writeFile(target: URL, rel: String, content: String, info: String, dryRun: Bool) -> (ok: Bool, badge: String, detail: String, backupId: String, wasNew: Bool) {
    let exists = FileManager.default.fileExists(atPath: target.path)
    let action = exists ? "UPDATE" : "NEW"
    let dryTag = dryRun ? " · dry-run" : ""
    let detail = "\(content.count) chars · \(info)\(dryTag)".trimmingCharacters(in: CharacterSet(charactersIn: " ·"))

    if dryRun {
        logActionOk(badge: action, target: rel, detail: detail)
        return (true, action, detail, "", !exists)
    }

    // Shadow snapshot: backup original file bytes before overwriting
    let backupId = exists ? saveUndoSnapshot(for: target) : ""

    do {
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: target, atomically: true, encoding: .utf8)
        logActionOk(badge: action, target: rel, detail: detail)
        return (true, action, detail, backupId, !exists)
    } catch {
        let msg = "write failed (\(rel)): \(error)"
        logActionErr(index: 0, digest: "io", msg: msg)
        return (false, "ERROR", msg, "", !exists)
    }
}

func appendAuditLog(root: URL, file: String, title: String, body: String, source: String, dryRun: Bool) {
    if dryRun { return }
    let logURL = root.appendingPathComponent(".clipboard-router").appendingPathComponent(file)
    try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let now = ISO8601DateFormatter().string(from: Date())
    let record = "\n---\ntimestamp: \(now)\nsource: \(source.isEmpty ? "unknown" : source)\n\(title)\n---\n\(body)\n"
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile()
        handle.write(Data(record.utf8))
        handle.closeFile()
    } else {
        try? record.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

// MARK: - 8. Code Engines (Tree, Scopes, Search, Diffs, Git)

func buildFileTree(dir: URL, root: URL, prefix: String = "", maxDepth: Int = 6, currentDepth: Int = 1) -> String {
    if currentDepth > maxDepth { return "" }
    guard let contents = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { return "" }

    let sorted = contents.filter { url in
        let name = url.lastPathComponent
        return !prunedDirectories.contains(name) && !binaryExts.contains("." + url.pathExtension.lowercased())
    }.sorted {
        let d1 = (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let d2 = (try? $1.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if d1 != d2 { return d1 }
        return $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased()
    }

    var lines: [String] = []
    for (idx, item) in sorted.enumerated() {
        let isLast = idx == sorted.count - 1
        let pointer = isLast ? "└── " : "├── "
        let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let displayName = isDir ? item.lastPathComponent + "/" : item.lastPathComponent

        lines.append(prefix + pointer + displayName)
        if isDir {
            let subPrefix = prefix + (isLast ? "    " : "│   ")
            let sub = buildFileTree(dir: item, root: root, prefix: subPrefix, maxDepth: maxDepth, currentDepth: currentDepth + 1)
            if !sub.isEmpty { lines.append(sub) }
        }
    }
    return lines.joined(separator: "\n")
}

final class UniversalCodeExtractor {
    enum LanguageFamily {
        case brace
        case indentation
        case keyword
    }

    private static let modifierPrefix = #"(?:(?:@[\w.]+(?:\([^)]*\))?|\#\[[^\]]*\]|export|default|public|private|internal|fileprivate|open|protected|static|final|async|await|mutating|nonmutating|override|required|convenience|class|abstract|virtual|extern|unsafe|inline|constexpr|declare|suspend|pub(?:\([^)]*\))?)\s+)*"#

    private static let outlineRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^\s*"# + modifierPrefix + #"(?:func\s+(?:\([^)]*\)\s*)?|function\*?\s+|fn\s+|def\s+|class\s+|struct\s+|interface\s+|enum\s+|typealias\s+|type\s+|protocol\s+|extension\s+|actor\s+|impl(?:<[^>]*>)?\s+|trait\s+|mod\s+|module\s+|record\s+|namespace\s+|macro\s+|fun\s+|const\s+[A-Za-z_][A-Za-z0-9_]*\s*(?::[^=]+)?=\s*(?:async\s+)?(?:\(|[A-Za-z_][A-Za-z0-9_]*\s*=>|function\b))[A-Za-z0-9_<>.:\[\]]*.*"#
    )

    private static let keywordOpenStmtRx: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^\s*(?:async\s+|local\s+)?(?:def|class|module|if|unless|while|until|for|case|begin|function)\b"#
    )
    private static let keywordDoRx: NSRegularExpression? = try? NSRegularExpression(pattern: #"\bdo\b"#)
    private static let keywordEndRx: NSRegularExpression? = try? NSRegularExpression(pattern: #"\bend\b"#)
    private static let controlKeywords: Set<String> = [
        "if", "else", "for", "while", "switch", "case", "catch", "guard", "repeat",
        "return", "throw", "try", "defer", "do", "match", "unless", "until", "when", "with"
    ]

    static func detectFamily(for ext: String) -> LanguageFamily {
        switch ext.lowercased() {
        case "py", "python", "pyi", "yaml", "yml", "nim", "gd": return .indentation
        case "rb", "ruby", "lua", "ex", "exs", "jl":          return .keyword
        default:                                              return .brace
        }
    }

    static func countLeadingSpaces(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 }
            else if ch == "\t" { count += 4 }
            else { break }
        }
        return count
    }

    private static func isCommentLine(_ trimmed: String, family: LanguageFamily) -> Bool {
        if trimmed.isEmpty { return false }
        switch family {
        case .indentation: return trimmed.hasPrefix("#")
        case .keyword:     return trimmed.hasPrefix("#") || trimmed.hasPrefix("--")
        case .brace:       return trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*")
        }
    }

    private static func countOccurrences(of sub: String, in str: String) -> Int {
        guard !sub.isEmpty else { return 0 }
        var count = 0
        var searchRange = str.startIndex..<str.endIndex
        while let found = str.range(of: sub, range: searchRange) {
            count += 1
            searchRange = found.upperBound..<str.endIndex
        }
        return count
    }

    private static func stripStringsAndComments(from line: String, family: LanguageFamily) -> String {
        let chars = Array(line)
        var out: [Character] = []
        out.reserveCapacity(chars.count)
        var inSingle = false
        var inDouble = false
        var j = 0
        while j < chars.count {
            let ch = chars[j]
            let next = j + 1 < chars.count ? chars[j + 1] : Character("\0")
            if !inSingle && !inDouble {
                if family == .keyword && (ch == "#" || (ch == "-" && next == "-")) { break }
                if family == .brace && ch == "/" && next == "/" { break }
                if family == .indentation && ch == "#" { break }
            }
            if (inSingle || inDouble) && ch == "\\" { j += 2; continue }
            if ch == "'" && !inDouble { inSingle.toggle(); j += 1; continue }
            if ch == "\"" && !inSingle { inDouble.toggle(); j += 1; continue }
            if !inSingle && !inDouble { out.append(ch) }
            j += 1
        }
        return String(out)
    }

    private static func declarationScore(line: String, symbol: String, escaped: String, family: LanguageFamily) -> Int {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || isCommentLine(trimmed, family: family) { return 0 }
        let ns = line as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        let primaryPattern = #"^\s*"# + modifierPrefix + #"(?:func\s+(?:\([^)]*\)\s*)?(?:[A-Za-z0-9_]+\.)?|function\*?\s+|fn\s+|def\s+(?:self\.)?|class\s+|struct\s+|interface\s+|enum\s+|typealias\s+|type\s+|trait\s+|impl(?:<[^>]*>)?\s+(?:[A-Za-z0-9_:<>]+\s+for\s+)?|protocol\s+|extension\s+|actor\s+|module\s+|mod\s+|record\s+|namespace\s+|macro\s+|fun\s+|local\s+function\s+)"# + escaped + #"(?![A-Za-z0-9_])"#
        if let rx = try? NSRegularExpression(pattern: primaryPattern),
           rx.firstMatch(in: line, range: fullRange) != nil { return 100 }
        if let rx = try? NSRegularExpression(pattern: primaryPattern, options: [.caseInsensitive]),
           rx.firstMatch(in: line, range: fullRange) != nil { return 92 }

        let arrowPattern = #"^\s*"# + modifierPrefix + #"(?:(?:const|let|var|val)\s+)?"# + escaped + #"\s*(?::[^=]+)?=\s*(?:async\s+)?(?:\(|[A-Za-z_][A-Za-z0-9_]*\s*=>|function\b)"#
        if let rx = try? NSRegularExpression(pattern: arrowPattern),
           rx.firstMatch(in: line, range: fullRange) != nil { return 85 }
        let objcPattern = #"^\s*[-+]\s*\([^)]+\)\s*"# + escaped + #"(?![A-Za-z0-9_])"#
        if let rx = try? NSRegularExpression(pattern: objcPattern),
           rx.firstMatch(in: line, range: fullRange) != nil { return 85 }

        let varPattern = #"^\s*"# + modifierPrefix + #"(?:var|let|const|val)\s+"# + escaped + #"(?![A-Za-z0-9_])"#
        if let rx = try? NSRegularExpression(pattern: varPattern),
           rx.firstMatch(in: line, range: fullRange) != nil { return 78 }

        if !controlKeywords.contains(symbol.lowercased()) && family == .brace {
            let methodPattern = #"^\s*"# + modifierPrefix + #"(?:[A-Za-z0-9_<>,\s\*&:\[\]\?]+\s+)?"# + escaped + #"\s*(?:<[^>]*>)?\s*\([^;]*$"#
            if (trimmed.contains("{") || trimmed.hasSuffix(")")),
               !trimmed.contains("="), !trimmed.hasPrefix("return "), !trimmed.hasPrefix("if "),
               let rx = try? NSRegularExpression(pattern: methodPattern),
               rx.firstMatch(in: line, range: fullRange) != nil { return 65 }
        }

        let stripped = stripStringsAndComments(from: line, family: family)
        let sNs = stripped as NSString
        if let rx = try? NSRegularExpression(pattern: #"\b"# + escaped + #"\b"#),
           rx.firstMatch(in: stripped, range: NSRange(location: 0, length: sNs.length)) != nil { return 20 }
        return 0
    }

    private static func findBestDeclarationLine(in lines: [String], symbol: String, family: LanguageFamily) -> Int? {
        let escaped = NSRegularExpression.escapedPattern(for: symbol)
        var bestLine = -1
        var bestScore = 0
        var inBlockComment = false
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if family == .brace {
                if !inBlockComment && trimmed.hasPrefix("/*") && !trimmed.contains("*/") { inBlockComment = true; continue }
                if inBlockComment { if trimmed.contains("*/") { inBlockComment = false }; continue }
            }
            let score = declarationScore(line: line, symbol: symbol, escaped: escaped, family: family)
            if score > bestScore {
                bestScore = score
                bestLine = idx
                if score == 100 { break }
            }
        }
        return bestLine >= 0 ? bestLine : nil
    }

    private static func expandAttributesAbove(lines: [String], declLine: Int, family: LanguageFamily) -> Int {
        var start = declLine
        while start > 0 {
            let prev = lines[start - 1].trimmingCharacters(in: .whitespaces)
            if prev.hasPrefix("@") || (family == .brace && prev.hasPrefix("#[")) { start -= 1 } else { break }
        }
        return start
    }

    static func extractSymbol(content: String, symbol: String, ext: String) -> (snippet: String, startLine: Int, endLine: Int)? {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let cleanSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSymbol.isEmpty else { return nil }

        let parts = cleanSymbol.replacingOccurrences(of: "::", with: ".").components(separatedBy: ".").filter { !$0.isEmpty }
        if parts.count >= 2,
           let outer = extractSymbol(content: normalized, symbol: parts[0], ext: ext),
           let inner = extractSymbol(content: outer.snippet, symbol: parts.dropFirst().joined(separator: "."), ext: ext) {
            return (inner.snippet, outer.startLine + inner.startLine - 1, outer.startLine + inner.endLine - 1)
        }

        let lines = normalized.components(separatedBy: "\n")
        let family = detectFamily(for: ext)
        guard let declLine = findBestDeclarationLine(in: lines, symbol: cleanSymbol, family: family) else { return nil }
        let startLine = expandAttributesAbove(lines: lines, declLine: declLine, family: family)

        switch family {
        case .brace:
            var balance = 0, hasStarted = false
            var inSingle = false, inDouble = false, inBacktick = false, inTripleDouble = false
            var rawHashCount = 0, blockCommentDepth = 0
            let isRust = ["rs", "rust"].contains(ext.lowercased())

            for i in declLine..<lines.count {
                let chars = Array(lines[i])
                var j = 0
                while j < chars.count {
                    let ch = chars[j]
                    let next = j + 1 < chars.count ? chars[j + 1] : Character("\0")
                    let next2 = j + 2 < chars.count ? chars[j + 2] : Character("\0")
                    let inAnyString = inSingle || inDouble || inBacktick || inTripleDouble || rawHashCount > 0

                    if !inAnyString {
                        if blockCommentDepth == 0 && ch == "/" && next == "/" { break }
                        if ch == "/" && next == "*" { blockCommentDepth += 1; j += 2; continue }
                        if blockCommentDepth > 0 && ch == "*" && next == "/" { blockCommentDepth -= 1; j += 2; continue }
                    }
                    if blockCommentDepth > 0 { j += 1; continue }

                    if !inAnyString && ch == "#" {
                        var h = 0
                        while j + h < chars.count && chars[j + h] == "#" { h += 1 }
                        if j + h < chars.count && chars[j + h] == "\"" {
                            rawHashCount = h; j += h + 1
                            if j + 1 < chars.count && chars[j] == "\"" && chars[j + 1] == "\"" { inTripleDouble = true; j += 2 }
                            continue
                        }
                    }
                    if rawHashCount > 0 {
                        if ch == "\"" {
                            var match = true
                            if inTripleDouble {
                                if !(next == "\"" && next2 == "\"") { match = false }
                                let closeStart = j + 3
                                if match && closeStart + rawHashCount <= chars.count {
                                    for h in 0..<rawHashCount where chars[closeStart + h] != "#" { match = false; break }
                                    if match { j = closeStart + rawHashCount; rawHashCount = 0; inTripleDouble = false; continue }
                                }
                            } else if j + 1 + rawHashCount <= chars.count {
                                for h in 0..<rawHashCount where chars[j + 1 + h] != "#" { match = false; break }
                                if match { j = j + 1 + rawHashCount; rawHashCount = 0; continue }
                            }
                        }
                        j += 1; continue
                    }

                    if !inSingle && !inBacktick && ch == "\"" && next == "\"" && next2 == "\"" {
                        inTripleDouble.toggle(); j += 3; continue
                    }
                    if (inSingle || inDouble || inBacktick) && ch == "\\" { j += 2; continue }

                    if !inTripleDouble {
                        if ch == "\"" && !inSingle && !inBacktick { inDouble.toggle() }
                        else if ch == "`" && !inSingle && !inDouble { inBacktick.toggle() }
                        else if ch == "'" && !inDouble && !inBacktick {
                            if isRust && !inSingle {
                                let isCharLit = (j + 2 < chars.count && chars[j + 2] == "'") || (j + 3 < chars.count && chars[j + 1] == "\\" && chars[j + 3] == "'")
                                if isCharLit { inSingle = true }
                            } else { inSingle.toggle() }
                        } else if !inSingle && !inDouble && !inBacktick {
                            if ch == "{" { balance += 1; hasStarted = true }
                            else if ch == "}" {
                                balance -= 1
                                if hasStarted && balance == 0 {
                                    return (lines[startLine...i].joined(separator: "\n"), startLine + 1, i + 1)
                                }
                            }
                        }
                    }
                    j += 1
                }

                if !hasStarted && i >= declLine {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    if lt.hasSuffix(";") { return (lines[startLine...i].joined(separator: "\n"), startLine + 1, i + 1) }
                    if i == declLine && !lt.contains("{") && !lt.hasSuffix("=") && !lt.hasSuffix("(") && !lt.hasSuffix(",") &&
                       (lt.hasPrefix("typealias ") || lt.hasPrefix("type ") || lt.hasPrefix("let ") || lt.hasPrefix("var ") || lt.hasPrefix("const ")) {
                        let nextNonEmpty = ((i + 1)..<min(lines.count, i + 3)).map { lines[$0].trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
                        if nextNonEmpty == nil || !(nextNonEmpty!.hasPrefix("{") || nextNonEmpty!.hasPrefix(".")) {
                            return (lines[startLine...i].joined(separator: "\n"), startLine + 1, i + 1)
                        }
                    }
                }
            }
            let fallbackEnd = min(lines.count - 1, declLine + 40)
            return (lines[startLine...fallbackEnd].joined(separator: "\n"), startLine + 1, fallbackEnd + 1)

        case .indentation:
            let baseIndent = countLeadingSpaces(lines[declLine])
            var endLine = declLine, inDoubleDoc = false, inSingleDoc = false
            for i in (declLine + 1)..<lines.count {
                let line = lines[i]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if countOccurrences(of: "\"\"\"", in: line) % 2 == 1 { inDoubleDoc.toggle() }
                if countOccurrences(of: "'''", in: line) % 2 == 1 { inSingleDoc.toggle() }
                if inDoubleDoc || inSingleDoc || trimmed.isEmpty || trimmed.hasPrefix("#") {
                    if !trimmed.isEmpty { endLine = i }
                    continue
                }
                if countLeadingSpaces(line) <= baseIndent { break }
                endLine = i
            }
            return (lines[startLine...endLine].joined(separator: "\n"), startLine + 1, endLine + 1)

        case .keyword:
            var depth = 0, hasStarted = false
            for i in declLine..<lines.count {
                let clean = stripStringsAndComments(from: lines[i], family: .keyword)
                let ns = clean as NSString
                let range = NSRange(location: 0, length: ns.length)
                let stmtOpens = keywordOpenStmtRx?.numberOfMatches(in: clean, range: range) ?? 0
                let doOpens = keywordDoRx?.numberOfMatches(in: clean, range: range) ?? 0
                let closes = keywordEndRx?.numberOfMatches(in: clean, range: range) ?? 0
                let opens = stmtOpens + (stmtOpens > 0 && clean.range(of: #"\b(?:while|until|for)\b.*?\bdo\b"#, options: .regularExpression) != nil ? max(0, doOpens - 1) : doOpens)
                depth += opens - closes
                if opens > 0 { hasStarted = true }
                if hasStarted && depth <= 0 {
                    return (lines[startLine...i].joined(separator: "\n"), startLine + 1, i + 1)
                }
            }
            let fallbackEnd = min(lines.count - 1, declLine + 40)
            return (lines[startLine...fallbackEnd].joined(separator: "\n"), startLine + 1, fallbackEnd + 1)
        }
    }

    static func extractOutline(content: String, ext: String) -> String {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let family = detectFamily(for: ext)
        guard let regex = outlineRegex else { return content }
        var outlineLines: [String] = []
        var inBlockComment = false, inPyDoc = false
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if family == .brace {
                if !inBlockComment && trimmed.hasPrefix("/*") && !trimmed.contains("*/") { inBlockComment = true; continue }
                if inBlockComment { if trimmed.contains("*/") { inBlockComment = false }; continue }
            } else if family == .indentation {
                if (countOccurrences(of: "\"\"\"", in: line) + countOccurrences(of: "'''", in: line)) % 2 == 1 { inPyDoc.toggle(); continue }
                if inPyDoc { continue }
            }
            if trimmed.isEmpty || isCommentLine(trimmed, family: family) { continue }
            let ns = line as NSString
            if regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                let clean = family == .brace
                    ? line.replacingOccurrences(of: #"\s*\{?\s*$"#, with: ";", options: .regularExpression)
                    : line.trimmingCharacters(in: .newlines)
                outlineLines.append("L\(idx + 1): \(clean)")
            }
        }
        return outlineLines.isEmpty ? content : outlineLines.joined(separator: "\n")
    }

    static func extractRange(content: String, start: Int, end: Int) -> (snippet: String, startLine: Int, endLine: Int) {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard !lines.isEmpty else { return ("", 1, 1) }
        let s = max(0, start - 1)
        let e = min(lines.count - 1, end - 1)
        guard s <= e else { return (content, 1, lines.count) }
        return (lines[s...e].joined(separator: "\n"), s + 1, e + 1)
    }
}

func parseGrepQuery(_ raw: String, root: URL) -> (pattern: String, scope: String?) {
    var trimmed = raw.trimmingCharacters(in: CharacterSet.whitespaces)
    for kw in [" in ", " dans "] {
        if let range = trimmed.range(of: kw, options: [.backwards, .caseInsensitive]) {
            let left = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: CharacterSet.whitespaces)
            var right = String(trimmed[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            if right.hasPrefix("./") { right = String(right.dropFirst(2)) }

            let looksLikeScope = right.contains("/") || right.contains("*") || right.contains("?") || right.contains(".") ||
                FileManager.default.fileExists(atPath: root.appendingPathComponent(right).path)

            if !left.isEmpty && !right.isEmpty && looksLikeScope {
                trimmed = left
                return (stripSurroundingQuotes(trimmed), right)
            }
        }
    }
    return (stripSurroundingQuotes(trimmed), nil)
}

func stripSurroundingQuotes(_ s: String) -> String {
    if (s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2) ||
       (s.hasPrefix("'") && s.hasSuffix("'") && s.count >= 2) {
        return String(s.dropFirst().dropLast())
    }
    return s
}

func runGrepSearch(root: URL, rawQuery: String) -> (ok: Bool, matchCount: Int, fileCount: Int, payload: String, error: String) {
    let (pattern, scope) = parseGrepQuery(rawQuery, root: root)
    guard !pattern.isEmpty else {
        return (false, 0, 0, "", "empty search pattern")
    }

    let regex: NSRegularExpression
    if let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
        regex = compiled
    } else if let literal = try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: pattern), options: [.caseInsensitive]) {
        regex = literal
    } else {
        return (false, 0, 0, "", "invalid search pattern: '\(pattern)'")
    }

    let indexer = ProjectIndexer(root: root)
    var candidatePaths = indexer.allFileSizes.keys.sorted()

    if let scope = scope, !scope.isEmpty {
        let scopeURL = root.appendingPathComponent(scope).standardizedFileURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: scopeURL.path, isDirectory: &isDir) {
            if isDir.boolValue {
                let relDir = scopeURL.path == root.standardizedFileURL.path ? "" : scopeURL.path.replacingOccurrences(of: root.standardizedFileURL.path + "/", with: "")
                let prefix = relDir.isEmpty || relDir.hasSuffix("/") ? relDir : relDir + "/"
                candidatePaths = candidatePaths.filter { prefix.isEmpty || $0.hasPrefix(prefix) }
            } else {
                let relFile = scopeURL.path.replacingOccurrences(of: root.standardizedFileURL.path + "/", with: "")
                candidatePaths = candidatePaths.filter { $0 == relFile }
            }
        } else {
            let lowScope = scope.lowercased()
            candidatePaths = candidatePaths.filter { rel in
                let base = (rel as NSString).lastPathComponent
                return fnmatch(scope, rel, 0) == 0 || fnmatch(scope, base, 0) == 0 || rel.lowercased().contains(lowScope)
            }
        }
    }

    let contextRadius = 2
    let maxTotalMatches = 60
    let maxChars = 24_000

    var sections: [String] = []
    var totalMatches = 0
    var matchedFiles = 0
    var totalChars = 0
    var truncated = false

    for rel in candidatePaths {
        let fileURL = root.appendingPathComponent(rel)
        if isImageFile(fileURL) { continue }
        let maxSize = isPDFFile(fileURL) ? 25_000_000 : 1_500_000
        if let size = indexer.allFileSizes[rel], size > maxSize { continue }

        let content: String
        if isPDFFile(fileURL) {
            let pdfRes = extractPDFText(from: fileURL)
            guard pdfRes.pageCount > 0 else { continue }
            content = pdfRes.text
        } else {
            guard let data = try? Data(contentsOf: fileURL), !isBinary(data: data),
                  let utf8 = String(data: data, encoding: .utf8) else { continue }
            content = utf8
        }

        let lines = content.components(separatedBy: "\n")
        var matchedLineIndices: [Int] = []

        for (idx, line) in lines.enumerated() {
            let ns = line as NSString
            if regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                matchedLineIndices.append(idx)
            }
        }

        guard !matchedLineIndices.isEmpty else { continue }
        matchedFiles += 1

        let matchedSet = Set(matchedLineIndices)
        var windows: [(Int, Int)] = []
        for idx in matchedLineIndices {
            let lo = max(0, idx - contextRadius)
            let hi = min(lines.count - 1, idx + contextRadius)
            if let last = windows.last, lo <= last.1 + 1 {
                windows[windows.count - 1].1 = max(last.1, hi)
            } else {
                windows.append((lo, hi))
            }
        }

        let ext = fileURL.pathExtension.lowercased()
        var fileBlock = "## \(rel)\n```\(ext)\n"
        for (wIdx, w) in windows.enumerated() {
            if wIdx > 0 { fileBlock += "  ...\n" }
            for lineIdx in w.0...w.1 {
                let marker = matchedSet.contains(lineIdx) ? ">" : " "
                fileBlock += "\(marker) L\(lineIdx + 1): \(lines[lineIdx])\n"
            }
        }
        fileBlock += "```\n"

        totalMatches += matchedLineIndices.count
        if totalChars + fileBlock.count > maxChars || totalMatches > maxTotalMatches {
            if sections.isEmpty {
                sections.append(String(fileBlock.prefix(maxChars)))
            }
            truncated = true
            break
        }
        sections.append(fileBlock)
        totalChars += fileBlock.count
    }

    guard totalMatches > 0 else {
        let scopeNote = scope.map { " in '\($0)'" } ?? ""
        return (false, 0, 0, "", "no matches for '\(pattern)'\(scopeNote)")
    }

    let scopeHeader = scope.map { " in `\($0)`" } ?? ""
    let truncNote = truncated ? "\n> [Truncated: matched additional results beyond display cap]\n" : ""
    let payload = """
    # SEARCH RESULTS: `\(pattern)`\(scopeHeader) (\(totalMatches) matches across \(matchedFiles) files)
    Source: dump-src
    \(truncNote)
    \(sections.joined(separator: "\n"))
    """
    return (true, totalMatches, matchedFiles, payload, "")
}

// Deterministic State-Machine Parser: Never breaks on backtick counts or nested blocks
private func detectFenceOpen(_ line: String) -> (char: Character, len: Int)? {
    var idx = line.startIndex
    while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
        idx = line.index(after: idx)
    }
    guard idx < line.endIndex else { return nil }
    let first = line[idx]
    guard first == "`" || first == "~" else { return nil }
    var count = 0
    while idx < line.endIndex && line[idx] == first {
        count += 1
        idx = line.index(after: idx)
    }
    guard count >= 3 else { return nil }
    return (first, count)
}

private func isFenceClose(_ line: String, char: Character, minLen: Int) -> Bool {
    var idx = line.startIndex
    while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
        idx = line.index(after: idx)
    }
    var count = 0
    while idx < line.endIndex && line[idx] == char {
        count += 1
        idx = line.index(after: idx)
    }
    guard count >= minLen else { return false }
    while idx < line.endIndex {
        if line[idx] != " " && line[idx] != "\t" { return false }
        idx = line.index(after: idx)
    }
    return true
}

private func cleanReplaceMarkerLine(_ line: String) -> String {
    var s = line.trimmingCharacters(in: .whitespaces)
    while s.hasPrefix(">") || s.hasPrefix("#") || s.hasPrefix("- ") || s.hasPrefix("* ") {
        if s.hasPrefix(">") || s.hasPrefix("#") { s.removeFirst() }
        else { s.removeFirst(2) }
        s = s.trimmingCharacters(in: .whitespaces)
    }
    return s.replacingOccurrences(of: "**", with: "")
        .replacingOccurrences(of: "__", with: "")
        .replacingOccurrences(of: "`", with: "")
        .trimmingCharacters(in: .whitespaces)
}

private func readNextFencedBlock(
    lines: [String],
    from start: Int,
    stopBefore: NSRegularExpression?
) -> (content: String, nextIndex: Int)? {
    var k = start
    while k < lines.count {
        let line = lines[k]
        if let open = detectFenceOpen(line) {
            var inner: [String] = []
            var closeIdx = -1
            var m = k + 1
            while m < lines.count {
                if isFenceClose(lines[m], char: open.char, minLen: open.len) {
                    closeIdx = m
                    break
                }
                inner.append(lines[m])
                m += 1
            }
            guard closeIdx != -1 else { return nil }
            return (inner.joined(separator: "\n"), closeIdx + 1)
        }
        if let rx = stopBefore {
            let cleaned = cleanReplaceMarkerLine(line)
            let ns = cleaned as NSString
            if rx.firstMatch(in: cleaned, range: NSRange(location: 0, length: ns.length)) != nil {
                return nil
            }
        }
        k += 1
    }
    return nil
}

func parseReplacePairs(body: String) -> [(old: String, new: String)] {
    let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
    let lines = normalized.components(separatedBy: "\n")
    var pairs: [(String, String)] = []

    let changeRegex = try! NSRegularExpression(
        pattern: #"^(?:change\s+this|remplace[rz]?\s+ceci|change[rz]?\s+ceci|modifie[rz]?\s+ceci|ancien)\s*:?$"#,
        options: .caseInsensitive
    )
    let toRegex = try! NSRegularExpression(
        pattern: #"^(?:to\s+this|par\s+ceci|en\s+ceci|vers\s+ceci|nouveau)\s*:?$"#,
        options: .caseInsensitive
    )

    var i = 0
    while i < lines.count {
        let cleaned = cleanReplaceMarkerLine(lines[i])
        let ns = cleaned as NSString
        if changeRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: ns.length)) != nil {
            guard let oldBlock = readNextFencedBlock(lines: lines, from: i + 1, stopBefore: toRegex) else {
                i += 1
                continue
            }

            var toIdx = -1
            var j = oldBlock.nextIndex
            while j < lines.count {
                let jClean = cleanReplaceMarkerLine(lines[j])
                let jNs = jClean as NSString
                if toRegex.firstMatch(in: jClean, range: NSRange(location: 0, length: jNs.length)) != nil {
                    toIdx = j
                    break
                }
                if changeRegex.firstMatch(in: jClean, range: NSRange(location: 0, length: jNs.length)) != nil {
                    break
                }
                j += 1
            }

            guard toIdx != -1,
                  let newBlock = readNextFencedBlock(lines: lines, from: toIdx + 1, stopBefore: changeRegex) else {
                i = max(i + 1, oldBlock.nextIndex)
                continue
            }

            pairs.append((oldBlock.content, newBlock.content))
            i = newBlock.nextIndex
            continue
        }
        i += 1
    }

    if !pairs.isEmpty { return pairs }

    // Fallback: SEARCH/REPLACE hunks
    let hunkPattern = #"(?ms)^<{5,9} SEARCH\s*\n(.*?)\n^={5,9}\s*\n(.*?)\n^>{5,9} REPLACE\s*$"#
    if let regex = try? NSRegularExpression(pattern: hunkPattern) {
        let ns = normalized as NSString
        let matches = regex.matches(in: normalized, range: NSRange(location: 0, length: ns.length))
        if !matches.isEmpty {
            return matches.map { (ns.substring(with: $0.range(at: 1)), ns.substring(with: $0.range(at: 2))) }
        }
    }
    return []
}

func normalizeTokensForMatch(_ s: String) -> String {
    var out = ""
    out.reserveCapacity(s.count)
    var inSpace = false
    for scalar in s.unicodeScalars {
        if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" || scalar == "\u{00A0}" {
            if !out.isEmpty { inSpace = true }
        } else if scalar == "\u{200B}" {
            continue
        } else {
            if inSpace {
                out.append(" ")
                inSpace = false
            }
            if scalar == "\u{2013}" || scalar == "\u{2014}" || scalar == "\u{2212}" {
                out.append("-")
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    return out
}

private func wrapInDynamicFence(_ snippet: String) -> String {
    var maxTicks = 0
    var currentTicks = 0
    for ch in snippet {
        if ch == "`" {
            currentTicks += 1
            if currentTicks > maxTicks { maxTicks = currentTicks }
        } else {
            currentTicks = 0
        }
    }
    let fence = String(repeating: "`", count: max(3, maxTicks + 1))
    return "\(fence)\n\(snippet)\n\(fence)"
}

private func leadingWhitespace(of line: String) -> String {
    var idx = line.startIndex
    while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
        idx = line.index(after: idx)
    }
    return String(line[..<idx])
}

private func reindentReplacementLines(
    oldRawLines: [String],
    newRawLines: [String],
    matchedFileLines: [String]
) -> [String] {
    guard let firstOldIdx = oldRawLines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
          firstOldIdx < matchedFileLines.count else {
        return newRawLines
    }
    let oldLead = leadingWhitespace(of: oldRawLines[firstOldIdx])
    let actualLead = leadingWhitespace(of: matchedFileLines[firstOldIdx])
    if oldLead == actualLead { return newRawLines }

    if actualLead.hasPrefix(oldLead) {
        let addPrefix = String(actualLead.dropFirst(oldLead.count))
        return newRawLines.map { line in
            line.trimmingCharacters(in: .whitespaces).isEmpty ? line : (addPrefix + line)
        }
    }
    if oldLead.hasPrefix(actualLead) {
        let removePrefix = String(oldLead.dropFirst(actualLead.count))
        let nonEmpty = newRawLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard nonEmpty.allSatisfy({ $0.hasPrefix(removePrefix) }) else {
            return newRawLines
        }
        return newRawLines.map { line in
            line.trimmingCharacters(in: .whitespaces).isEmpty ? line : String(line.dropFirst(removePrefix.count))
        }
    }
    return newRawLines
}

private func exactMatchLineNumbers(in text: String, needle: String, limit: Int = 8) -> [Int] {
    var results: [Int] = []
    var lineNum = 1
    var cursor = text.startIndex
    while results.count < limit, let r = text.range(of: needle, range: cursor..<text.endIndex) {
        for ch in text[cursor..<r.lowerBound] where ch == "\n" {
            lineNum += 1
        }
        results.append(lineNum)
        cursor = r.upperBound
    }
    return results
}

func applyReplacePairs(existing: String, pairs: [(old: String, new: String)]) -> (result: String?, info: String, changes: [ActionChangeItem]) {
    let usesCRLF = existing.contains("\r\n")
    var current = usesCRLF ? existing.replacingOccurrences(of: "\r\n", with: "\n") : existing
    var applied: [String] = []
    var changes: [ActionChangeItem] = []

    for (idx, pair) in pairs.enumerated() {
        let oldNorm = pair.old.replacingOccurrences(of: "\r\n", with: "\n")
        let newNorm = pair.new.replacingOccurrences(of: "\r\n", with: "\n")

        // Guard early: empty search block would otherwise match blank lines in Tier 2/3
        guard !oldNorm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (nil, "pair #\(idx + 1) has empty search block", changes)
        }

        // Tier 1: Exact Substring Match (two range scans, zero full-file array split)
        if let firstRange = current.range(of: oldNorm) {
            if current.range(of: oldNorm, range: firstRange.upperBound..<current.endIndex) != nil {
                let lineNums = exactMatchLineNumbers(in: current, needle: oldNorm, limit: 8)
                let locStr = lineNums.map { "L\($0)" }.joined(separator: ", ")
                return (nil, "pair #\(idx + 1) matched multiple times (\(locStr)) - include more surrounding context:\n\(wrapInDynamicFence(clipSnippet(oldNorm, maxLines: 10)))", changes)
            }
            current.replaceSubrange(firstRange, with: newNorm)
            applied.append("#\(idx + 1):exact")
            changes.append(ActionChangeItem(
                label: "#\(idx + 1)",
                before: clipSnippet(oldNorm),
                after: clipSnippet(newNorm)
            ))
            continue
        }

        let cLines = current.components(separatedBy: "\n")
        let rawOldLines = oldNorm.components(separatedBy: "\n")
        let rawNewLines = newNorm.components(separatedBy: "\n")
        let oTrimmed = rawOldLines.map { $0.trimmingCharacters(in: .whitespaces) }
        let n = oTrimmed.count

        // Tier 2: Precomputed Trimmed-Line Sliding Window Match (zero per-window allocations)
        let cTrimmed = cLines.map { $0.trimmingCharacters(in: .whitespaces) }
        var hits: [Int] = []
        if cTrimmed.count >= n {
            for i in 0...(cTrimmed.count - n) {
                var ok = true
                for j in 0..<n where cTrimmed[i + j] != oTrimmed[j] {
                    ok = false
                    break
                }
                if ok {
                    hits.append(i)
                    if hits.count > 8 { break }
                }
            }
        }

        if hits.count == 1 {
            let pos = hits[0]
            let adjustedNew = reindentReplacementLines(
                oldRawLines: rawOldLines,
                newRawLines: rawNewLines,
                matchedFileLines: Array(cLines[pos..<(pos + n)])
            )
            var updated = Array(cLines[..<pos])
            updated.append(contentsOf: adjustedNew)
            updated.append(contentsOf: cLines[(pos + n)...])
            current = updated.joined(separator: "\n")
            applied.append("#\(idx + 1):trimmed")
            changes.append(ActionChangeItem(
                label: "#\(idx + 1)",
                before: clipSnippet(oldNorm),
                after: clipSnippet(adjustedNew.joined(separator: "\n"))
            ))
            continue
        }

        if hits.count > 1 {
            let locStr = hits.map { "L\($0 + 1)" }.joined(separator: ", ")
            return (nil, "pair #\(idx + 1) matched \(hits.count) line windows (\(locStr), ambiguous)", changes)
        }

        // Tier 3: Precomputed Whitespace & Token-Collapsed Sequence Match
        let cNorm = cLines.map { normalizeTokensForMatch($0) }
        let oNorm = rawOldLines.map { normalizeTokensForMatch($0) }
        var tier3Hits: [Int] = []
        if cNorm.count >= n {
            for i in 0...(cNorm.count - n) {
                var ok = true
                for j in 0..<n where cNorm[i + j] != oNorm[j] {
                    ok = false
                    break
                }
                if ok {
                    tier3Hits.append(i)
                    if tier3Hits.count > 8 { break }
                }
            }
        }

        if tier3Hits.count == 1 {
            let pos = tier3Hits[0]
            let adjustedNew = reindentReplacementLines(
                oldRawLines: rawOldLines,
                newRawLines: rawNewLines,
                matchedFileLines: Array(cLines[pos..<(pos + n)])
            )
            var updated = Array(cLines[..<pos])
            updated.append(contentsOf: adjustedNew)
            updated.append(contentsOf: cLines[(pos + n)...])
            current = updated.joined(separator: "\n")
            applied.append("#\(idx + 1):fuzzy-tokens")
            changes.append(ActionChangeItem(
                label: "#\(idx + 1)",
                before: clipSnippet(oldNorm),
                after: clipSnippet(adjustedNew.joined(separator: "\n"))
            ))
            continue
        }

        if tier3Hits.count > 1 {
            let locStr = tier3Hits.map { "L\($0 + 1)" }.joined(separator: ", ")
            return (nil, "pair #\(idx + 1) matched \(tier3Hits.count) fuzzy blocks (\(locStr), ambiguous)", changes)
        }

        // Tier 4: Blank-line-tolerant normalized sequence match
        let cNonEmpty: [(origIdx: Int, norm: String)] = cNorm.enumerated().compactMap {
            $0.element.isEmpty ? nil : ($0.offset, $0.element)
        }
        let oNonEmpty: [String] = oNorm.filter { !$0.isEmpty }
        if !oNonEmpty.isEmpty && cNonEmpty.count >= oNonEmpty.count {
            let m = oNonEmpty.count
            var t4Hits: [(startOrig: Int, endOrig: Int)] = []
            for i in 0...(cNonEmpty.count - m) {
                var ok = true
                for j in 0..<m where cNonEmpty[i + j].norm != oNonEmpty[j] {
                    ok = false
                    break
                }
                if ok {
                    t4Hits.append((cNonEmpty[i].origIdx, cNonEmpty[i + m - 1].origIdx))
                    if t4Hits.count > 8 { break }
                }
            }
            if t4Hits.count == 1 {
                let span = t4Hits[0]
                let adjustedNew = reindentReplacementLines(
                    oldRawLines: rawOldLines,
                    newRawLines: rawNewLines,
                    matchedFileLines: Array(cLines[span.startOrig...span.endOrig])
                )
                var updated = Array(cLines[..<span.startOrig])
                updated.append(contentsOf: adjustedNew)
                if span.endOrig + 1 < cLines.count {
                    updated.append(contentsOf: cLines[(span.endOrig + 1)...])
                }
                current = updated.joined(separator: "\n")
                applied.append("#\(idx + 1):fuzzy-lines")
                changes.append(ActionChangeItem(
                    label: "#\(idx + 1)",
                    before: clipSnippet(oldNorm),
                    after: clipSnippet(adjustedNew.joined(separator: "\n"))
                ))
                continue
            }
            if t4Hits.count > 1 {
                let locStr = t4Hits.map { "L\($0.startOrig + 1)" }.joined(separator: ", ")
                return (nil, "pair #\(idx + 1) matched \(t4Hits.count) blocks ignoring blank lines (\(locStr), ambiguous)", changes)
            }
        }

        let diagnostic = "Target snippet not found in file:\n\(wrapInDynamicFence(clipSnippet(oldNorm, maxLines: 14)))"
        return (nil, "pair #\(idx + 1) \(diagnostic)", changes)
    }

    let finalOutput = usesCRLF ? current.replacingOccurrences(of: "\n", with: "\r\n") : current
    return (finalOutput, applied.joined(separator: ","), changes)
}

func runGit(root: URL, args: [String]) -> (code: Int32, out: String, err: String) {
    let p = Process()
    p.currentDirectoryURL = root
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = args
    let outPipe = Pipe()
    let errPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = errPipe

    do {
        try p.run()
        p.waitUntilExit()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let outStr = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) ?? ""
        let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) ?? ""
        return (p.terminationStatus, outStr, errStr)
    } catch {
        return (1, "", "\(error)")
    }
}

func listGitProjectFiles(root: URL) -> [String]? {
    guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) else {
        return nil
    }
    let p = Process()
    p.currentDirectoryURL = root
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = ["ls-files", "--cached", "--others", "--exclude-standard", "-z"]
    let outPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = Pipe()

    do {
        try p.run()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return data.split(separator: 0).compactMap { String(data: Data($0), encoding: .utf8) }
    } catch {
        return nil
    }
}

func stripOptionalCodeFence(_ raw: String) -> String {
    let lines = raw.components(separatedBy: "\n")
    guard lines.count >= 2 else { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
    let first = lines.first!.trimmingCharacters(in: .whitespaces)
    let last = lines.last!.trimmingCharacters(in: .whitespaces)
    if (first.hasPrefix("```") && last.hasPrefix("```")) || (first.hasPrefix("~~~") && last.hasPrefix("~~~")) {
        return lines.dropFirst().dropLast().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return raw.trimmingCharacters(in: .whitespacesAndNewlines)
}

func extractCommandText(ctx: FrameContext) -> String {
    let head = ctx.rawRest.trimmingCharacters(in: .whitespacesAndNewlines)
    let body = stripOptionalCodeFence(ctx.body)
    if !head.isEmpty && !body.isEmpty {
        return "\(head)\n\(body)"
    }
    return head.isEmpty ? body : head
}

func isDangerousCommand(_ command: String) -> Bool {
    let low = command.lowercased()
    let patterns = [
        #"\brm\s+-[a-z]*r[a-z]*f[a-z]*\s+(/|~|\$home)(\s|$)"#,
        #"\brm\s+-[a-z]*f[a-z]*r[a-z]*\s+(/|~|\$home)(\s|$)"#,
        #":\(\)\s*\{\s*:\s*\|\s*:\s*&\s*\}\s*;\s*:"#,
        #"\bmkfs(\.[a-z0-9]+)?\b"#,
        #"\bdd\s+if=/dev/"#,
        #"\bshutdown\b|\breboot\b|\bhalt\b"#
    ]
    for p in patterns {
        if low.range(of: p, options: .regularExpression) != nil {
            return true
        }
    }
    return false
}

func hasShellChaining(_ command: String) -> Bool {
    return command.contains("\n") ||
        command.contains("&&") ||
        command.contains("||") ||
        command.contains(";") ||
        command.contains("|") ||
        command.contains("$(") ||
        command.contains("`")
}

func matchesAllowedPrefixes(_ command: String, prefixes: [String]) -> Bool {
    let cleanPrefixes = prefixes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    guard !cleanPrefixes.isEmpty else { return false }

    if command.contains("$(") || command.contains("`") {
        return false
    }

    let splitter = try! NSRegularExpression(pattern: #"\s*(?:&&|\|\||;|\||\n)\s*"#)
    let ns = command as NSString
    let replaced = splitter.stringByReplacingMatches(in: command, range: NSRange(location: 0, length: ns.length), withTemplate: "\u{001F}")
    let segments = replaced.components(separatedBy: "\u{001F}")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }

    guard !segments.isEmpty else { return false }
    return segments.allSatisfy { seg in
        cleanPrefixes.contains { prefix in
            seg == prefix || seg.hasPrefix(prefix + " ") || seg.hasPrefix(prefix + "\t")
        }
    }
}

func basePrefixCandidate(for command: String) -> String {
    let tokens = parseShellArgs(command.trimmingCharacters(in: .whitespacesAndNewlines))
    guard let first = tokens.first, !first.isEmpty else { return "" }
    if tokens.count >= 2 && ["npm", "pnpm", "yarn", "cargo", "swift", "git", "python", "python3", "uv", "bun"].contains(first) {
        let sub = tokens[1]
        if !sub.hasPrefix("-") {
            return "\(first) \(sub)"
        }
    }
    return first
}

func authorizeCommand(
    command: String,
    root: URL,
    isTerminal: Bool,
    allowInteractivePrompt: Bool,
    batch: BatchPermissionContext? = nil
) -> (allowed: Bool, reason: String) {
    if isDangerousCommand(command) {
        return (false, "blocked catastrophic command pattern")
    }

    let settings = WorkspaceStore.shared.effectiveSettings(for: root)
    let globalSettings = CommandSettingsStore.shared.settings
    let allowlisted = matchesAllowedPrefixes(command, prefixes: settings.allowedCommandPrefixes)

    switch settings.commandSecurityMode {
    case .auto:
        if globalSettings.notifyOnAutoActions {
            let title = isTerminal ? L10n.t("Terminal Command", "Commande Terminal") : L10n.t("Shell Command", "Commande Shell")
            NativeLifeBridge.postLifeNotification(title: title, body: String(command.prefix(100)))
        }
        return (true, "auto")
    case .allowlist:
        if allowlisted { return (true, "allowlist") }
        return (false, "blocked by Settings (Allowlist Only)")
    case .prompt:
        if allowlisted { return (true, "allowlist") }
        if globalSettings.batchConfirmEnabled && (batch?.isShellApprovedInBatch() == true) {
            batch?.markShellConsumed()
            if globalSettings.notifyOnAutoActions {
                NativeLifeBridge.postLifeNotification(
                    title: L10n.t("Batch Command Allowed", "Commande autorisée (lot)"),
                    body: String(command.prefix(100))
                )
            }
            return (true, "batch-approved")
        }
        guard allowInteractivePrompt else {
            return (false, "requires interactive approval or Settings allowlist")
        }

        let projectName = root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent
        let canAlwaysAllow = !hasShellChaining(command)
        let candidate = canAlwaysAllow ? basePrefixCandidate(for: command) : ""
        let remaining = batch?.peekShellRemaining() ?? 1
        let offerBatch = globalSettings.batchConfirmEnabled && remaining > 1

        let promptBlock: () -> (Bool, String) = {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = isTerminal
                ? L10n.t("Open Command in Terminal?", "Ouvrir la commande dans le Terminal ?")
                : L10n.t("Run Shell Command?", "Exécuter une commande ?")
            let lineCount = max(1, command.components(separatedBy: "\n").count)
            let sizeHint = lineCount > 1
                ? " · \(lineCount) \(L10n.t("lines", "lignes"))"
                : ""
            let previewCmd = command.replacingOccurrences(of: "\n", with: " ; ").trimmingCharacters(in: .whitespaces)
            let shortCmd = previewCmd.count > 96 ? String(previewCmd.prefix(96)) + "…" : previewCmd
            let keyHint = offerBatch
                ? L10n.t("Return: Run · ⌘Return: Allow All · Esc: Cancel", "Entrée : Exécuter · ⌘Entrée : Tout · Échap : Annuler")
                : L10n.t("Return: Run · Esc: Cancel", "Entrée : Exécuter · Échap : Annuler")
            alert.informativeText = "\(shortCmd)\n(\(projectName)\(sizeHint))\n\(keyHint)"

            let boxW: CGFloat = 480
            let estimatedH = CGFloat(lineCount) * 16.5 + 24
            let boxH: CGFloat = min(260, max(72, estimatedH))

            let container = NSView(frame: NSRect(x: 0, y: 0, width: boxW, height: boxH))
            container.wantsLayer = true
            container.layer?.cornerRadius = 8
            container.layer?.borderWidth = 1
            container.layer?.borderColor = NSColor.separatorColor.cgColor
            container.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isLightThemeActive() ? 0.045 : 0.10).cgColor

            let cmdScroll = NSScrollView(frame: NSRect(x: 1, y: 1, width: boxW - 2, height: boxH - 2))
            cmdScroll.hasVerticalScroller = true
            cmdScroll.hasHorizontalScroller = true
            cmdScroll.autohidesScrollers = true
            cmdScroll.drawsBackground = false
            cmdScroll.borderType = .noBorder

            let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: boxW - 12, height: boxH - 12))
            tv.isEditable = false
            tv.isSelectable = true
            tv.drawsBackground = false
            tv.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            tv.textColor = .labelColor
            tv.textContainerInset = NSSize(width: 10, height: 8)
            tv.isVerticallyResizable = true
            tv.isHorizontallyResizable = true
            tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            tv.textContainer?.widthTracksTextView = false
            tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            tv.string = command
            cmdScroll.documentView = tv

            container.addSubview(cmdScroll)
            alert.accessoryView = container

            let runBtn = alert.addButton(withTitle: L10n.t("Run", "Exécuter"))
            runBtn.keyEquivalent = "\r"
            var nextTag = 1001
            var batchTag: Int? = nil
            var alwaysTag: Int? = nil
            if offerBatch {
                let bBtn = alert.addButton(withTitle: L10n.t("Allow All (\(remaining))", "Tout autoriser (\(remaining))"))
                bBtn.keyEquivalent = "\r"
                bBtn.keyEquivalentModifierMask = [.command]
                batchTag = nextTag
                nextTag += 1
            }
            if !candidate.isEmpty {
                let aBtn = alert.addButton(withTitle: L10n.t("Always Allow '\(candidate)'", "Toujours autoriser « \(candidate) »"))
                aBtn.keyEquivalent = "a"
                aBtn.keyEquivalentModifierMask = [.command]
                alwaysTag = nextTag
                nextTag += 1
            }
            let cancelBtn = alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))
            cancelBtn.keyEquivalent = "\u{1b}"

            alert.layout()
            alert.window.initialFirstResponder = runBtn
            NSApp.activate(ignoringOtherApps: true)
            alert.window.makeKeyAndOrderFront(nil)
            let response = alert.runModal()
            batch?.markShellConsumed()

            if response == .alertFirstButtonReturn {
                return (true, "approved")
            }
            if let bt = batchTag, response.rawValue == bt {
                batch?.approveShellBatch()
                return (true, "batch-approved")
            }
            if let at = alwaysTag, response.rawValue == at {
                WorkspaceStore.shared.addAllowedPrefix(candidate, for: root)
                return (true, "allowed+saved")
            }
            return (false, "cancelled by user")
        }

        if Thread.isMainThread {
            return promptBlock()
        } else {
            var res: (Bool, String) = (false, "cancelled")
            DispatchQueue.main.sync {
                res = promptBlock()
            }
            return res
        }
    }
}

func runHeadlessCommand(root: URL, command: String, timeout: TimeInterval) -> (exitCode: Int32, output: String, timedOut: Bool) {
    let p = Process()
    p.currentDirectoryURL = root
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-lc", command]

    let outPipe = Pipe()
    let errPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = errPipe

    let doneSem = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in
        doneSem.signal()
    }

    do {
        try p.run()
    } catch {
        return (1, "failed to launch /bin/zsh: \(error)", false)
    }

    let ioGroup = DispatchGroup()
    var outData = Data()
    var errData = Data()

    ioGroup.enter()
    DispatchQueue.global(qos: .utility).async {
        outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        ioGroup.leave()
    }

    ioGroup.enter()
    DispatchQueue.global(qos: .utility).async {
        errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        ioGroup.leave()
    }

    var timedOut = false
    if doneSem.wait(timeout: .now() + max(1.0, timeout)) == .timedOut {
        timedOut = true
        p.terminate()
        _ = doneSem.wait(timeout: .now() + 2.0)
    }

    ioGroup.wait()

    let outStr = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""
    let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""

    var combinedParts: [String] = []
    if !outStr.isEmpty { combinedParts.append(outStr) }
    if !errStr.isEmpty { combinedParts.append("[stderr]\n\(errStr)") }
    if timedOut { combinedParts.append("[terminated after \(Int(timeout))s timeout]") }

    let maxChars = 24_000
    var combined = combinedParts.joined(separator: "\n\n")
    if combined.count > maxChars {
        combined = String(combined.prefix(maxChars)) + "\n\n... [truncated]"
    }

    return (timedOut ? 124 : p.terminationStatus, combined, timedOut)
}

func escapeAppleScriptString(_ s: String) -> String {
    return s
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
}

func shellSingleQuote(_ s: String) -> String {
    return "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
}

func resolveTerminalApp(preference: TerminalAppChoice) -> String {
    if preference != .auto {
        return preference.rawValue
    }
    let runningApps = Set(NSWorkspace.shared.runningApplications.compactMap { $0.localizedName?.lowercased() })
    if runningApps.contains("ghostty") { return "Ghostty" }
    if runningApps.contains("iterm2") || runningApps.contains("iterm") { return "iTerm" }
    if runningApps.contains("warp") { return "Warp" }
    return "Terminal"
}

func launchCommandInTerminal(root: URL, command: String, preference: TerminalAppChoice) -> (ok: Bool, appName: String, error: String) {
    let appName = resolveTerminalApp(preference: preference)
    let fullShellCmd = "cd \(shellSingleQuote(root.path)) && \(command)"

    if appName == "Terminal" {
        let script = """
        tell application "Terminal"
            activate
            do script "\(escapeAppleScriptString(fullShellCmd))"
        end tell
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let errPipe = Pipe()
        p.standardError = errPipe
        do {
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus == 0 {
                return (true, "Terminal.app", "")
            }
            let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "osascript error"
            return (false, "Terminal.app", errStr.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (false, "Terminal.app", "\(error)")
        }
    }

    if appName == "iTerm" {
        let script = """
        tell application "iTerm"
            activate
            if (count of windows) = 0 then
                create window with default profile
            else
                tell current window to create tab with default profile
            end if
            tell current session of current window
                write text "\(escapeAppleScriptString(fullShellCmd))"
            end tell
        end tell
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let errPipe = Pipe()
        p.standardError = errPipe
        do {
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus == 0 {
                return (true, "iTerm2", "")
            }
        } catch {}
    }

    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("clipboard-router-\(UUID().uuidString.prefix(8)).command")
    let scriptBody = "#!/bin/zsh\nset -e\ncd \(shellSingleQuote(root.path))\n\(command)\n"
    do {
        try scriptBody.write(to: tempURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempURL.path)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", appName, tempURL.path]
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus == 0 {
            return (true, appName, "")
        }
        return (false, appName, "failed to open \(appName)")
    } catch {
        return (false, appName, "\(error)")
    }
}

struct GitCommitNode {
    let hash: String
    let shortHash: String
    let parents: [String]
    let refs: [String]
    let author: String
    let relDate: String
    let subject: String
    let lane: Int
    let incomingTopLanes: [Int]
    let passingThroughLanes: [Int]
    let outgoingBottomLanes: [Int]
    let isHead: Bool
}

struct GitGraphSnapshot {
    let isGitRepo: Bool
    let currentBranch: String
    let dirtyCount: Int
    let commits: [GitCommitNode]
}

enum GitGraphService {
    static func loadSnapshot(root: URL, limit: Int = 90) -> GitGraphSnapshot {
        let gitDir = root.appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitDir.path) else {
            return GitGraphSnapshot(isGitRepo: false, currentBranch: "", dirtyCount: 0, commits: [])
        }

        let (_, branchOut, _) = runGit(root: root, args: ["branch", "--show-current"])
        let branch = branchOut.isEmpty ? "HEAD" : branchOut

        let (_, statusOut, _) = runGit(root: root, args: ["status", "--porcelain"])
        let dirtyLines = statusOut.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        let (code, logOut, _) = runGit(root: root, args: [
            "log", "--all", "--topo-order", "--date-order", "-n", "\(limit)",
            "--pretty=format:%H\u{001F}%P\u{001F}%D\u{001F}%an\u{001F}%ar\u{001F}%s"
        ])
        guard code == 0, !logOut.isEmpty else {
            return GitGraphSnapshot(isGitRepo: true, currentBranch: branch, dirtyCount: dirtyLines.count, commits: [])
        }

        struct RawCommit {
            let hash: String
            let parents: [String]
            let refs: [String]
            let author: String
            let relDate: String
            let subject: String
        }

        var rawCommits: [RawCommit] = []
        for line in logOut.components(separatedBy: "\n") where !line.isEmpty {
            let parts = line.components(separatedBy: "\u{001F}")
            guard parts.count >= 6 else { continue }
            let hash = parts[0]
            let parents = parts[1].split(separator: " ").map { String($0) }
            let refs = parts[2].components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            rawCommits.append(RawCommit(
                hash: hash,
                parents: parents,
                refs: refs,
                author: parts[3],
                relDate: parts[4],
                subject: parts[5]
            ))
        }

        var activeLanes: [String?] = []
        var nodes: [GitCommitNode] = []

        for c in rawCommits {
            let matchingIndices = activeLanes.enumerated().compactMap { $0.element == c.hash ? $0.offset : nil }
            let commitLane: Int
            if let first = matchingIndices.first {
                commitLane = first
                for idx in matchingIndices { activeLanes[idx] = nil }
            } else if let emptyIdx = activeLanes.firstIndex(where: { $0 == nil }) {
                commitLane = emptyIdx
            } else {
                commitLane = activeLanes.count
                activeLanes.append(nil)
            }

            let passingThrough = activeLanes.enumerated().compactMap { $0.element != nil ? $0.offset : nil }

            var outgoing: [Int] = []
            for (pIdx, parentHash) in c.parents.enumerated() {
                if let existingIdx = activeLanes.firstIndex(where: { $0 == parentHash }) {
                    outgoing.append(existingIdx)
                } else if pIdx == 0 && activeLanes[commitLane] == nil {
                    activeLanes[commitLane] = parentHash
                    outgoing.append(commitLane)
                } else if let emptyIdx = activeLanes.firstIndex(where: { $0 == nil }) {
                    activeLanes[emptyIdx] = parentHash
                    outgoing.append(emptyIdx)
                } else {
                    let newIdx = activeLanes.count
                    activeLanes.append(parentHash)
                    outgoing.append(newIdx)
                }
            }

            while activeLanes.last == Optional<String>.none && !activeLanes.isEmpty {
                activeLanes.removeLast()
            }

            let isHead = c.refs.contains { $0.contains("HEAD") }
            nodes.append(GitCommitNode(
                hash: c.hash,
                shortHash: String(c.hash.prefix(7)),
                parents: c.parents,
                refs: c.refs,
                author: c.author,
                relDate: c.relDate,
                subject: c.subject,
                lane: commitLane,
                incomingTopLanes: matchingIndices,
                passingThroughLanes: passingThrough,
                outgoingBottomLanes: outgoing,
                isHead: isHead
            ))
        }

        return GitGraphSnapshot(
            isGitRepo: true,
            currentBranch: branch,
            dirtyCount: dirtyLines.count,
            commits: nodes
        )
    }

    static func loadCommitDetails(root: URL, hash: String) -> String {
        let (code, out, err) = runGit(root: root, args: [
            "show", "--stat", "--patch", "--no-color", hash
        ])
        let text = code == 0 ? out : (err.isEmpty ? out : err)
        if text.count > 24_000 {
            return String(text.prefix(24_000)) + "\n\n... [truncated]"
        }
        return text
    }
}

// MARK: - 9. Project Indexer (Fast 0-Disk-Read Catalog Scan + .gitignore Awareness)

enum ItemKind: Int {
    case directory = 0 // Folders strictly on top
    case file = 1
    case tag = 2
}

struct IndexedItem {
    let kind: ItemKind
    let label: String
    let relPaths: [String]
    let ext: String
}

final class ProjectIndexer {
    var root: URL
    var docsFolderName: String
    var docsDir: URL { root.appendingPathComponent(docsFolderName) }
    var allFileSizes: [String: Int] = [:]
    var explicitTags: [String: Set<String>] = [:]
    var indexedItems: [IndexedItem] = []

    init(root: URL, docsFolderName: String? = nil) {
        self.root = root
        self.docsFolderName = sanitizeDocsFolder(docsFolderName ?? WorkspaceStore.shared.effectiveSettings(for: root).docsFolderName)
        reindex()
    }

    private let indexQueue = DispatchQueue(label: "clipboard-router.indexer", qos: .userInitiated)

    func updateRoot(_ newRoot: URL) {
        self.root = newRoot
        self.docsFolderName = WorkspaceStore.shared.effectiveSettings(for: newRoot).docsFolderName
        reindex()
    }

    func updateRootAsync(_ newRoot: URL, completion: (() -> Void)? = nil) {
        self.root = newRoot
        self.docsFolderName = WorkspaceStore.shared.effectiveSettings(for: newRoot).docsFolderName
        self.allFileSizes.removeAll()
        self.explicitTags.removeAll()
        self.indexedItems.removeAll()
        reindexAsync(completion: completion)
    }

    func reindexAsync(completion: (() -> Void)? = nil) {
        let targetRoot = self.root
        let targetDocs = self.docsFolderName
        indexQueue.async { [weak self] in
            let temp = ProjectIndexer(root: targetRoot, docsFolderName: targetDocs)
            DispatchQueue.main.async {
                guard let self = self, self.root == targetRoot else { return }
                self.allFileSizes = temp.allFileSizes
                self.explicitTags = temp.explicitTags
                self.indexedItems = temp.indexedItems
                completion?()
            }
        }
    }

    func reindex() {
        explicitTags.removeAll()
        allFileSizes.removeAll()
        indexedItems.removeAll()

        var dirMap: [String: Set<String>] = [:]
        var discoveredFiles: [(rel: String, url: URL)] = []

        if let gitFiles = listGitProjectFiles(root: root) {
            for rel in gitFiles where !rel.isEmpty {
                let parts = rel.components(separatedBy: "/")
                if parts.contains(where: { prunedDirectories.contains($0) }) { continue }
                let fileURL = root.appendingPathComponent(rel)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue {
                    discoveredFiles.append((rel, fileURL))
                }
            }
        } else {
            let rootPath = root.standardizedFileURL.path
            let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]
            )
            while let fileURL = enumerator?.nextObject() as? URL {
                let rel = fileURL.standardizedFileURL.path.replacingOccurrences(of: rootPath + "/", with: "")
                let parts = rel.components(separatedBy: "/")
                if parts.contains(where: { prunedDirectories.contains($0) }) {
                    enumerator?.skipDescendants()
                    continue
                }
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue {
                    discoveredFiles.append((rel, fileURL))
                }
            }
        }

        for (rel, fileURL) in discoveredFiles {
            let ext = fileURL.pathExtension.lowercased()
            guard !binaryExts.contains("." + ext) else { continue }
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 500
            allFileSizes[rel] = size

            indexedItems.append(IndexedItem(
                kind: .file,
                label: rel,
                relPaths: [rel],
                ext: ext
            ))

            let parts = rel.components(separatedBy: "/")
            if parts.count > 1 {
                for i in 1..<parts.count {
                    let dirLevel = parts[0..<i].joined(separator: "/") + "/"
                    dirMap[dirLevel, default: []].insert(rel)
                }
            }
        }

        let rootPath = root.standardizedFileURL.path
        if FileManager.default.fileExists(atPath: docsDir.path) {
            let docEnum = FileManager.default.enumerator(at: docsDir, includingPropertiesForKeys: nil)
            let bulletTagRegex = try! NSRegularExpression(pattern: #"^[-*]\s+`?([^`\s#]+)`?(.*)$"#)
            let tagTokenRegex = try! NSRegularExpression(pattern: #"#([A-Za-z0-9_-]+)"#)

            while let docURL = docEnum?.nextObject() as? URL {
                if docURL.pathExtension.lowercased() == "md",
                   let content = try? String(contentsOf: docURL, encoding: .utf8) {
                    let rel = docURL.path.replacingOccurrences(of: rootPath + "/", with: "")
                    let docTag = docURL.deletingPathExtension().lastPathComponent
                    explicitTags[docTag, default: []].insert(rel)

                    for line in content.components(separatedBy: "\n") {
                        let ns = line as NSString
                        if let mb = bulletTagRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                            let targetPath = ns.substring(with: mb.range(at: 1))
                            let rest = ns.substring(with: mb.range(at: 2))
                            let tm = tagTokenRegex.matches(in: rest, range: NSRange(location: 0, length: (rest as NSString).length))
                            for t in tm {
                                let tagKey = (rest as NSString).substring(with: t.range(at: 1)).lowercased()
                                explicitTags[tagKey, default: []].insert(targetPath)
                            }
                        }
                    }
                }
            }
        }

        for (dirPath, files) in dirMap.sorted(by: { $0.key < $1.key }) {
            indexedItems.append(IndexedItem(
                kind: .directory,
                label: dirPath,
                relPaths: Array(files).sorted(),
                ext: "folder"
            ))
        }

        for (tag, files) in explicitTags.sorted(by: { $0.key < $1.key }) {
            let validFiles = files.filter { allFileSizes[$0] != nil }
            guard !validFiles.isEmpty else { continue }
            indexedItems.append(IndexedItem(
                kind: .tag,
                label: "#\(tag)",
                relPaths: Array(validFiles).sorted(),
                ext: "tag"
            ))
        }
    }

    func filter(query: String) -> [IndexedItem] {
        let q = query.trimmingCharacters(in: CharacterSet.whitespaces).lowercased()
        if q.isEmpty {
            return indexedItems.sorted { $0.kind.rawValue < $1.kind.rawValue }
        }

        let tokens = q.components(separatedBy: CharacterSet.whitespaces).filter { !$0.isEmpty }

        let matched = indexedItems.filter { item in
            let label = item.label.lowercased()
            return tokens.allSatisfy { token in
                let clean = token.replacingOccurrences(of: "^[#@]+", with: "", options: NSString.CompareOptions.regularExpression)
                return label.contains(token) || label.contains(clean) || fnmatch(token, label, 0) == 0
            }
        }

        return matched.sorted {
            let l0 = $0.label.lowercased()
            let l1 = $1.label.lowercased()

            if l0 == q { return true }
            if l1 == q { return false }
            if $0.kind.rawValue != $1.kind.rawValue {
                return $0.kind.rawValue < $1.kind.rawValue
            }
            return l0 < l1
        }
    }
}

func buildSourceDumpText(paths: [String], root: URL) -> (text: String, tokens: Int, imageURLs: [URL]) {
    let sortedPaths = paths.sorted()
    var imageURLs: [URL] = []
    var nonImagePaths: [String] = []

    for rel in sortedPaths {
        let fileURL = root.appendingPathComponent(rel)
        if isImageFile(fileURL) {
            imageURLs.append(fileURL)
        } else {
            nonImagePaths.append(rel)
        }
    }

    if nonImagePaths.isEmpty && !imageURLs.isEmpty {
        return ("", 0, imageURLs)
    }

    var output: [String] = ["# SOURCE DUMP"]
    output.append("Source:    dump-src")
    output.append("Files:     \(sortedPaths.count)")
    if !imageURLs.isEmpty {
        output.append("Photos:    \(imageURLs.count) (attached to clipboard)")
    }
    output.append("")

    var totalChars = 0

    for rel in nonImagePaths {
        let fileURL = root.appendingPathComponent(rel)
        if isPDFFile(fileURL) {
            let pdfRes = extractPDFText(from: fileURL)
            let ocrNote = pdfRes.usedOCR ? " · OCR" : ""
            output.append("======================================================================")
            output.append("FILE: \(rel) (PDF · \(pdfRes.pageCount) pages\(ocrNote))")
            output.append("======================================================================\n")
            output.append(pdfRes.text + "\n")
            totalChars += pdfRes.text.count
            continue
        }

        output.append("======================================================================")
        output.append("FILE: \(rel)")
        output.append("======================================================================\n")

        guard let data = try? Data(contentsOf: fileURL) else {
            output.append("[READ ERROR]\n")
            continue
        }
        if isBinary(data: data) {
            output.append("[SKIPPED: binary]\n")
            continue
        }
        let content = String(data: data, encoding: .utf8) ?? ""
        output.append(content + "\n")
        totalChars += content.count
    }

    if !imageURLs.isEmpty {
        output.append("======================================================================")
        output.append("ATTACHED PHOTOS (\(imageURLs.count))")
        output.append("======================================================================")
        for imgURL in imageURLs {
            let relImg = imgURL.path.replacingOccurrences(of: root.standardizedFileURL.path + "/", with: "")
            let meta = imageMetadataAndPNGData(for: imgURL)
            let dimNote = meta.dimensions.isEmpty ? "" : " (\(meta.dimensions))"
            output.append("- \(relImg)\(dimNote)")
        }
        output.append("")
    }

    let totalTokens = totalChars > 0 ? max(1, totalChars / 4) : 0
    return (output.joined(separator: "\n"), totalTokens, imageURLs)
}

@discardableResult
func buildAndCopyPayload(paths: [String], root: URL) -> Int {
    let dump = buildSourceDumpText(paths: paths, root: root)
    let writePB = {
        writeDumpToPasteboard(
            text: dump.text.isEmpty ? nil : dump.text,
            imageURLs: dump.imageURLs
        )
    }
    if Thread.isMainThread { writePB() } else { DispatchQueue.main.sync { writePB() } }

    if dump.imageURLs.isEmpty {
        print("✅ Copied \(paths.count) file(s) to clipboard (~\(formatTokenCount(dump.tokens)) tokens).")
    } else if dump.text.isEmpty {
        print("✅ Copied \(dump.imageURLs.count) photo(s) to clipboard.")
    } else {
        print("✅ Copied \(paths.count) item(s) (\(dump.imageURLs.count) photo(s), ~\(formatTokenCount(dump.tokens)) tokens) to clipboard.")
    }
    return dump.tokens
}

// MARK: - 10. Action Router Dispatcher

func parsePlanProseAndTasks(from body: String) -> (prose: String, goal: String, items: [(title: String, done: Bool)]) {
    let lines = body.components(separatedBy: "\n")
    var proseLines: [String] = []
    var goalLines: [String] = []
    var items: [(String, Bool)] = []
    let checkRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s*\[([ xX✓])\]\s*(.+)$"#)
    let idPrefixRegex = try! NSRegularExpression(pattern: #"^`?(?:T\d+|#\d+)`?[\s:.-]+"#, options: .caseInsensitive)

    var inCodeFence = false
    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") {
            inCodeFence.toggle()
            proseLines.append(line)
            continue
        }
        if !inCodeFence {
            let ns = line as NSString
            if let m = checkRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let mark = ns.substring(with: m.range(at: 1))
                let done = (mark.lowercased() == "x" || mark == "✓")
                var title = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                title = idPrefixRegex.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: (title as NSString).length), withTemplate: "")
                if !title.isEmpty {
                    items.append((title, done))
                    continue
                }
            }
            if items.isEmpty && !trimmed.isEmpty && !trimmed.hasPrefix("#") {
                goalLines.append(trimmed)
            }
        }
        proseLines.append(line)
    }

    var cleanedProse: [String] = []
    for line in proseLines {
        let isBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
        if isBlank && (cleanedProse.isEmpty || cleanedProse.last?.trimmingCharacters(in: .whitespaces).isEmpty == true) {
            continue
        }
        cleanedProse.append(line)
    }
    while cleanedProse.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
        cleanedProse.removeLast()
    }

    return (cleanedProse.joined(separator: "\n"), goalLines.joined(separator: " "), items)
}

func parsePlanItems(from body: String) -> (goal: String, items: [(title: String, done: Bool)]) {
    let lines = body.components(separatedBy: "\n")
    var goalLines: [String] = []
    var items: [(String, Bool)] = []
    let checkRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s*\[([ xX✓])\]\s*(.+)$"#)
    let bulletRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s+(.+)$"#)
    let idPrefixRegex = try! NSRegularExpression(pattern: #"^`?(?:T\d+|#\d+)`?[\s:.-]+"#, options: .caseInsensitive)

    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { continue }
        let ns = line as NSString
        if let m = checkRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            let mark = ns.substring(with: m.range(at: 1))
            let done = (mark.lowercased() == "x" || mark == "✓")
            var title = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            title = idPrefixRegex.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: (title as NSString).length), withTemplate: "")
            if !title.isEmpty { items.append((title, done)) }
        } else if let m = bulletRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            var title = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            title = idPrefixRegex.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: (title as NSString).length), withTemplate: "")
            if !title.isEmpty { items.append((title, false)) }
        } else if items.isEmpty && !trimmed.hasPrefix("#") {
            goalLines.append(trimmed)
        }
    }
    return (goalLines.joined(separator: " "), items)
}

func handleFrame(
    _ ctx: FrameContext,
    isStandalone: Bool = false,
    allowInteractivePrompt: Bool = true,
    aiActor: String = "",
    onState: ((RouterState) -> Void)? = nil,
    batch: BatchPermissionContext? = nil
) -> FrameOutcome {
    switch ctx.kind {
    case "filetree", "tree":
        var targetDir = ctx.root
        var depth = 6

        let tokens = ctx.target.components(separatedBy: CharacterSet.whitespaces).filter { !$0.isEmpty }
        for t in tokens {
            if t.lowercased().hasPrefix("depth=") {
                let dStr = t.replacingOccurrences(of: "depth=", with: "", options: NSString.CompareOptions.caseInsensitive)
                if let d = Int(dStr) { depth = d }
            } else if t.lowercased().hasPrefix("profondeur=") {
                let dStr = t.replacingOccurrences(of: "profondeur=", with: "", options: NSString.CompareOptions.caseInsensitive)
                if let d = Int(dStr) { depth = d }
            } else {
                let resolved = ctx.root.appendingPathComponent(t.replacingOccurrences(of: "./", with: "")).standardizedFileURL
                if FileManager.default.fileExists(atPath: resolved.path) {
                    targetDir = resolved
                }
            }
        }

        let treeOutput = buildFileTree(dir: targetDir, root: ctx.root, maxDepth: depth)
        let relTitle = targetDir.path == ctx.root.path ? "." : targetDir.path.replacingOccurrences(of: ctx.root.path + "/", with: "")

        let payload = """
        # PROJECT FILE TREE: \(relTitle) (depth: \(depth))
        Source: dump-src

        ```
        \(relTitle)/
        \(treeOutput)
        ```
        """

        logActionOk(badge: "TREE", target: relTitle, detail: "queued for clipboard")
        return FrameOutcome(
            ok: true,
            badge: "TREE",
            target: relTitle,
            detail: "depth=\(depth) copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Tree", before: "", after: clipSnippet(treeOutput))]
        )

    case "grep", "search", "find":
        let rawQuery = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = runGrepSearch(root: ctx.root, rawQuery: rawQuery)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: rawQuery, detail: res.error)
        }

        let detail = "\(res.matchCount) matches across \(res.fileCount) files · copied"
        logActionOk(badge: "GREP", target: rawQuery, detail: detail)
        return FrameOutcome(
            ok: true,
            badge: "GREP",
            target: rawQuery,
            detail: detail,
            clipboardOutput: res.payload,
            changes: [ActionChangeItem(label: "Search", before: rawQuery, after: clipSnippet(res.payload))]
        )

    case "read", "fetch", "view":
        var rawTarget = ctx.target.trimmingCharacters(in: CharacterSet.whitespaces)
        var specifier = ""

        if rawTarget.contains("::") {
            let parts = rawTarget.components(separatedBy: "::")
            rawTarget = parts[0].trimmingCharacters(in: CharacterSet.whitespaces)
            specifier = parts[1].trimmingCharacters(in: CharacterSet.whitespaces)
        } else if let rangeMatch = rawTarget.range(of: #":L?\d+-L?\d+$"#, options: NSString.CompareOptions.regularExpression) {
            specifier = String(rawTarget[rangeMatch]).trimmingCharacters(in: CharacterSet(charactersIn: ":L"))
            rawTarget = String(rawTarget[..<rangeMatch.lowerBound])
        }

        if rawTarget.hasPrefix("#") || rawTarget.hasPrefix("@") {
            let cleanTag = rawTarget.replacingOccurrences(of: "^[#@]+", with: "", options: NSString.CompareOptions.regularExpression)
            let items = ProjectIndexer(root: ctx.root).filter(query: "#" + cleanTag)
            let paths = Array(Set(items.flatMap { $0.relPaths })).sorted()
            guard !paths.isEmpty else {
                let msg = "no files found for tag '\(rawTarget)'"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: rawTarget, detail: msg)
            }
            let dump = buildSourceDumpText(paths: paths, root: ctx.root)
            let targetLabel = "\(rawTarget) (\(paths.count) files)"
            logActionOk(badge: "READ", target: targetLabel, detail: "~\(formatTokenCount(dump.tokens)) tokens")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: targetLabel,
                detail: "copied to clipboard",
                clipboardOutput: dump.text,
                clipboardImageURLs: dump.imageURLs,
                changes: [ActionChangeItem(label: "Files", before: "", after: paths.joined(separator: "\n"))]
            )
        }

        let dirCandidate = ctx.root.appendingPathComponent(rawTarget.replacingOccurrences(of: "./", with: "")).standardizedFileURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dirCandidate.path, isDirectory: &isDir), isDir.boolValue {
            let indexer = ProjectIndexer(root: ctx.root)
            let relDir = dirCandidate.path == ctx.root.path ? "" : dirCandidate.path.replacingOccurrences(of: ctx.root.path + "/", with: "")
            let dirPrefix = relDir.isEmpty || relDir.hasSuffix("/") ? relDir : relDir + "/"
            let paths = indexer.allFileSizes.keys.filter { dirPrefix.isEmpty || $0.hasPrefix(dirPrefix) }.sorted()
            guard !paths.isEmpty else {
                let msg = "directory is empty or ignored: \(relDir)"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: rawTarget, detail: msg)
            }
            let dump = buildSourceDumpText(paths: paths, root: ctx.root)
            let targetLabel = "\(relDir.isEmpty ? "." : relDir) (\(paths.count) files)"
            logActionOk(badge: "READ", target: targetLabel, detail: "~\(formatTokenCount(dump.tokens)) tokens")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: targetLabel,
                detail: "copied to clipboard",
                clipboardOutput: dump.text,
                clipboardImageURLs: dump.imageURLs,
                changes: [ActionChangeItem(label: "Directory", before: "", after: paths.joined(separator: "\n"))]
            )
        }

        if let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: rawTarget),
           FileManager.default.fileExists(atPath: target.path),
           isImageFile(target) {
            let lowSpec = specifier.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            if lowSpec == "ocr" {
                let ocrText = extractImageOCRText(from: target)
                let response = """
                # READ CONTEXT: \(rel) (OCR text)
                Source: dump-src

                ```
                \(ocrText.isEmpty ? "(no text detected)" : ocrText)
                ```
                """
                logActionOk(badge: "READ", target: "\(rel) [OCR]", detail: "copied to clipboard")
                return FrameOutcome(
                    ok: true,
                    badge: "READ",
                    target: "\(rel) [OCR]",
                    detail: "copied to clipboard",
                    clipboardOutput: response,
                    changes: [ActionChangeItem(label: "OCR", before: "", after: clipSnippet(ocrText))]
                )
            }
            let meta = imageMetadataAndPNGData(for: target)
            let dimNote = meta.dimensions.isEmpty ? "photo" : meta.dimensions
            logActionOk(badge: "READ", target: rel, detail: "photo copied to clipboard (\(dimNote))")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: rel,
                detail: "photo copied to clipboard (\(dimNote))",
                clipboardImageURLs: [target],
                changes: [ActionChangeItem(label: "Photo", before: "", after: "\(rel) (\(dimNote))")]
            )
        }

        if let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: rawTarget),
           FileManager.default.fileExists(atPath: target.path),
           isPDFFile(target) {
            var pageRange: ClosedRange<Int>? = nil
            if specifier.contains("-"), let dashIdx = specifier.firstIndex(of: "-") {
                let sStr = String(specifier[..<dashIdx]).replacingOccurrences(of: "L", with: "").replacingOccurrences(of: "p", with: "")
                let eStr = String(specifier[specifier.index(after: dashIdx)...]).replacingOccurrences(of: "L", with: "").replacingOccurrences(of: "p", with: "")
                if let start = Int(sStr), let end = Int(eStr), start <= end {
                    pageRange = start...end
                }
            } else if let single = Int(specifier.replacingOccurrences(of: "L", with: "").replacingOccurrences(of: "p", with: "")) {
                pageRange = single...single
            }
            let pdfRes = extractPDFText(from: target, pageRange: pageRange)
            let rangeLabel = pageRange.map { "pages \($0.lowerBound)-\($0.upperBound) of \(pdfRes.pageCount)" } ?? "\(pdfRes.pageCount) pages"
            let ocrTag = pdfRes.usedOCR ? " · OCR" : ""
            let metaInfo = "PDF · \(rangeLabel)\(ocrTag)"
            let response = """
            # READ CONTEXT: \(rel) (\(metaInfo))
            Source: dump-src

            ```
            \(pdfRes.text)
            ```
            """
            logActionOk(badge: "READ", target: "\(rel) [\(metaInfo)]", detail: "queued for clipboard")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: "\(rel) [\(metaInfo)]",
                detail: "copied to clipboard",
                clipboardOutput: response,
                changes: [ActionChangeItem(label: metaInfo, before: "", after: clipSnippet(pdfRes.text))]
            )
        }

        if let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: rawTarget),
           FileManager.default.fileExists(atPath: target.path),
           let content = try? String(contentsOf: target, encoding: .utf8) {

            let ext = target.pathExtension.lowercased()
            var extractedSnippet = content
            var metaInfo = "full file"

            let lowSpec = specifier.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            if ["outline", "plan", "apercu", "sommaire"].contains(lowSpec) {
                extractedSnippet = UniversalCodeExtractor.extractOutline(content: content, ext: ext)
                metaInfo = "outline signatures"
            } else if specifier.contains("-"), let dashIdx = specifier.firstIndex(of: "-") {
                let sStr = String(specifier[..<dashIdx]).replacingOccurrences(of: "L", with: "")
                let eStr = String(specifier[specifier.index(after: dashIdx)...]).replacingOccurrences(of: "L", with: "")
                if let start = Int(sStr), let end = Int(eStr) {
                    let rangeRes = UniversalCodeExtractor.extractRange(content: content, start: start, end: end)
                    extractedSnippet = rangeRes.snippet
                    metaInfo = "lines \(rangeRes.startLine)-\(rangeRes.endLine)"
                }
            } else if !specifier.isEmpty {
                if let symRes = UniversalCodeExtractor.extractSymbol(content: content, symbol: specifier, ext: ext) {
                    extractedSnippet = symRes.snippet
                    metaInfo = "symbol `\(specifier)` (lines \(symRes.startLine)-\(symRes.endLine))"
                } else {
                    let msg = "symbol '\(specifier)' not found in \(rel)"
                    logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                    return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
                }
            }

            let response = """
            # READ CONTEXT: \(rel) (\(metaInfo))
            Source: dump-src

            ```\(ext)
            \(extractedSnippet)
            ```
            """
            let targetLabel = "\(rel) [\(metaInfo)]"
            logActionOk(badge: "READ", target: targetLabel, detail: "queued for clipboard")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: targetLabel,
                detail: "copied to clipboard",
                clipboardOutput: response,
                changes: [ActionChangeItem(label: metaInfo, before: "", after: clipSnippet(extractedSnippet))]
            )
        }

        let indexer = ProjectIndexer(root: ctx.root)
        let items = indexer.filter(query: rawTarget)
        let paths = Array(Set(items.flatMap { $0.relPaths })).sorted()
        if !paths.isEmpty {
            let dump = buildSourceDumpText(paths: paths, root: ctx.root)
            let targetLabel = "\(rawTarget) (\(paths.count) matched files)"
            logActionOk(badge: "READ", target: targetLabel, detail: "~\(formatTokenCount(dump.tokens)) tokens")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: targetLabel,
                detail: "copied to clipboard",
                clipboardOutput: dump.text,
                clipboardImageURLs: dump.imageURLs,
                changes: [ActionChangeItem(label: "Matched", before: "", after: paths.joined(separator: "\n"))]
            )
        }

        let msg = "could not resolve read target: '\(rawTarget)'"
        logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
        return FrameOutcome(ok: false, badge: "ERROR", target: rawTarget, detail: msg)

    case "restore", "undo", "annuler", "restaurer":
        let query = ctx.target.trimmingCharacters(in: .whitespacesAndNewlines)
        let events = EventHistoryStore.shared.events.filter { $0.projectPath == ctx.root.path }
        if query.isEmpty || ["latest", "all", "derniere", "dernier"].contains(query.lowercased()) {
            guard let lastEv = events.first(where: { $0.actions.contains { ["NEW", "UPDATE", "DELETE", "MOVE"].contains($0.badge) } }) else {
                let msg = "no restorable events in workspace history"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: "restore", detail: msg)
            }
            let res = revertEventBatch(event: lastEv)
            if res.ok {
                logActionOk(badge: "RESTORE", target: "batch [\(lastEv.projectName)]", detail: res.message)
                return FrameOutcome(ok: true, badge: "RESTORE", target: "batch", detail: res.message)
            } else {
                logActionErr(index: ctx.index, digest: ctx.digest, msg: res.message)
                return FrameOutcome(ok: false, badge: "ERROR", target: "batch", detail: res.message)
            }
        } else {
            guard let (matchEv, matchAct) = events.lazy.compactMap({ ev -> (RouterEvent, RouterEventAction)? in
                guard let act = ev.actions.first(where: { $0.target.lowercased().contains(query.lowercased()) && ["NEW", "UPDATE", "DELETE", "MOVE"].contains($0.badge) }) else { return nil }
                return (ev, act)
            }).first else {
                let msg = "no restorable edit found for '\(query)'"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: msg)
            }
            let res = revertActivityAction(event: matchEv, action: matchAct)
            if res.ok {
                logActionOk(badge: "RESTORE", target: matchAct.target, detail: res.message)
                return FrameOutcome(ok: true, badge: "RESTORE", target: matchAct.target, detail: res.message)
            } else {
                logActionErr(index: ctx.index, digest: ctx.digest, msg: res.message)
                return FrameOutcome(ok: false, badge: "ERROR", target: matchAct.target, detail: res.message)
            }
        }

    case "delete", "rm", "remove":
        guard let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: ctx.target) else {
            let msg = "invalid or protected target path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            let msg = "target does not exist for delete: \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "DELETE", target: rel, detail: "dry-run (macOS Trash)")
            return FrameOutcome(ok: true, badge: "DELETE", target: rel, detail: "dry-run (macOS Trash)")
        }
        let backupId = saveUndoSnapshot(for: target)
        do {
            try FileManager.default.trashItem(at: target, resultingItemURL: nil)
            logActionOk(badge: "DELETE", target: rel, detail: "moved to macOS Trash")
            return FrameOutcome(
                ok: true,
                badge: "DELETE",
                target: rel,
                detail: "moved to macOS Trash",
                changes: [ActionChangeItem(label: "Trash", before: rel, after: "")],
                backupId: backupId,
                wasNewFile: false
            )
        } catch {
            let msg = "delete failed (\(rel)): \(error)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }

    case "move", "mv", "rename":
        var rawOld = ""
        var rawNew = ""

        if ctx.target.contains("->") {
            let parts = ctx.target.components(separatedBy: "->")
            rawOld = parts[0].trimmingCharacters(in: CharacterSet.whitespaces)
            rawNew = parts[1].trimmingCharacters(in: CharacterSet.whitespaces)
        } else if ctx.target.contains(" to ") {
            let parts = ctx.target.components(separatedBy: " to ")
            rawOld = parts[0].trimmingCharacters(in: CharacterSet.whitespaces)
            rawNew = parts[1].trimmingCharacters(in: CharacterSet.whitespaces)
        } else if ctx.target.contains(" vers ") {
            let parts = ctx.target.components(separatedBy: " vers ")
            rawOld = parts[0].trimmingCharacters(in: CharacterSet.whitespaces)
            rawNew = parts[1].trimmingCharacters(in: CharacterSet.whitespaces)
        } else {
            let msg = "move requires '<old_path> -> <new_path>'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }

        guard let (oldTarget, oldRel) = resolveProjectFile(root: ctx.root, rawPath: rawOld),
              let (newTarget, newRel) = resolveProjectFile(root: ctx.root, rawPath: rawNew) else {
            let msg = "invalid paths for move: '\(rawOld)' -> '\(rawNew)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "\(rawOld) -> \(rawNew)", detail: msg)
        }
        guard FileManager.default.fileExists(atPath: oldTarget.path) else {
            let msg = "source file does not exist: \(oldRel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: oldRel, detail: msg)
        }

        if ctx.dryRun {
            logActionOk(badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "dry-run")
            return FrameOutcome(ok: true, badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "dry-run")
        }

        try? FileManager.default.createDirectory(at: newTarget.deletingLastPathComponent(), withIntermediateDirectories: true)

        let moveChanges = [ActionChangeItem(label: "Move", before: oldRel, after: newRel)]
        let (gitCode, _, _) = runGit(root: ctx.root, args: ["mv", oldRel, newRel])
        if gitCode == 0 {
            logActionOk(badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "git mv (history preserved)")
            return FrameOutcome(ok: true, badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "git mv", changes: moveChanges)
        }

        do {
            try FileManager.default.moveItem(at: oldTarget, to: newTarget)
            logActionOk(badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "moved")
            return FrameOutcome(ok: true, badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "moved", changes: moveChanges)
        } catch {
            let msg = "move failed (\(oldRel) -> \(newRel)): \(error)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "\(oldRel) -> \(newRel)", detail: msg)
        }

    case "docs", "doc":
        if ctx.body.isEmpty {
            let msg = "empty docs body"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        let docsFolder = sanitizeDocsFolder(WorkspaceStore.shared.effectiveSettings(for: ctx.root).docsFolderName)
        var rel = ""
        if !ctx.target.isEmpty {
            var sub = ctx.target
            if sub.hasPrefix("\(docsFolder)/") { sub = String(sub.dropFirst(docsFolder.count + 1)) }
            let ext = (sub as NSString).pathExtension
            if !ext.isEmpty && !allowedDocExts.contains(".\(ext.lowercased())") {
                rel = "\(docsFolder)/\((sub as NSString).deletingPathExtension).md"
            } else if !ext.isEmpty {
                rel = "\(docsFolder)/\(sub)"
            } else {
                rel = "\(docsFolder)/\(sub).md"
            }
        } else {
            var heading = ""
            for line in ctx.body.components(separatedBy: "\n") {
                let s = line.trimmingCharacters(in: CharacterSet.whitespaces)
                if s.hasPrefix("# ") {
                    heading = String(s.dropFirst(2)).trimmingCharacters(in: CharacterSet(charactersIn: "\\/:*?\"<>| "))
                    break
                }
                if !s.isEmpty { break }
            }
            rel = heading.isEmpty ? "\(docsFolder)/inbox/\(ctx.stamp).md" : "\(docsFolder)/\(heading).md"
        }

        let target = ctx.root.appendingPathComponent(rel).standardizedFileURL
        guard target.path.hasPrefix(ctx.root.appendingPathComponent(docsFolder).standardizedFileURL.path + "/") else {
            let msg = "doc escapes \(docsFolder)/: \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        let tagInfo = ctx.tag.isEmpty ? "" : "#\(ctx.tag)"
        let prevDoc = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        let res = writeFile(target: target, rel: rel, content: ctx.body + "\n", info: tagInfo, dryRun: ctx.dryRun)
        if res.ok && !ctx.dryRun {
            appendAuditLog(root: ctx.root, file: "docs-audit.log", title: "## @@docs: \(rel) \(tagInfo)", body: ctx.body, source: ctx.source, dryRun: false)
        }
        let docChange = ActionChangeItem(label: res.badge, before: clipSnippet(prevDoc), after: clipSnippet(ctx.body))
        return FrameOutcome(ok: res.ok, badge: res.badge, target: rel, detail: res.detail, changes: [docChange], backupId: res.backupId, wasNewFile: res.wasNew)

    case "full", "write", "create":
        guard let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: ctx.target) else {
            let msg = "invalid or protected target path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        let prevFull = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        let info = ["full", ctx.tag.isEmpty ? "" : "#\(ctx.tag)"].filter { !$0.isEmpty }.joined(separator: " ")
        let content = ctx.body.hasSuffix("\n") || ctx.body.isEmpty ? ctx.body : ctx.body + "\n"
        let res = writeFile(target: target, rel: rel, content: content, info: info, dryRun: ctx.dryRun)
        let fullChange = ActionChangeItem(label: res.badge, before: clipSnippet(prevFull), after: clipSnippet(content))
        return FrameOutcome(ok: res.ok, badge: res.badge, target: rel, detail: res.detail, changes: [fullChange], backupId: res.backupId, wasNewFile: res.wasNew)

    case "replace", "edit", "change":
        guard let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: ctx.target) else {
            let msg = "invalid or protected target path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path),
              let existing = try? String(contentsOf: target, encoding: .utf8) else {
            let msg = "target does not exist for replace: \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        let pairs = parseReplacePairs(body: ctx.body)
        if pairs.isEmpty {
            let msg = "no `change this : ```...``` to this : ```...``` ` block for \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        let (updated, modeInfo, replaceChanges) = applyReplacePairs(existing: existing, pairs: pairs)
        guard let finalContent = updated else {
            let msg = "\(rel): \(modeInfo)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg, changes: replaceChanges)
        }
        let info = ["replace(\(modeInfo))", ctx.tag.isEmpty ? "" : "#\(ctx.tag)"].filter { !$0.isEmpty }.joined(separator: " ")
        let res = writeFile(target: target, rel: rel, content: finalContent, info: info, dryRun: ctx.dryRun)
        return FrameOutcome(ok: res.ok, badge: res.badge, target: rel, detail: res.detail, changes: replaceChanges, backupId: res.backupId, wasNewFile: res.wasNew)

    case "insert", "add":
        guard let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: ctx.target) else {
            let msg = "invalid or protected target path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path),
              let existing = try? String(contentsOf: target, encoding: .utf8) else {
            let msg = "target does not exist for insert: \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        if !["after", "before"].contains(ctx.anchorMode) || ctx.anchor.isEmpty {
            let msg = "insert requires `<path> after <anchor>` or `<path> before <anchor>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        var lines = existing.components(separatedBy: "\n")
        let matches = lines.enumerated().filter { $0.element.contains(ctx.anchor) }.map { $0.offset }
        if matches.isEmpty {
            let msg = "anchor not found in \(rel): '\(ctx.anchor)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        if matches.count > 1 {
            let msg = "anchor ambiguous (\(matches.count) matches) in \(rel): '\(ctx.anchor)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        let pos = matches[0]
        let anchorLine = lines[pos]
        let insertPos = ctx.anchorMode == "after" ? pos + 1 : pos
        let toInsert = ctx.body.components(separatedBy: "\n")
        lines.insert(contentsOf: toInsert, at: insertPos)
        let info = ["insert:\(ctx.anchorMode)", ctx.tag.isEmpty ? "" : "#\(ctx.tag)"].filter { !$0.isEmpty }.joined(separator: " ")
        let res = writeFile(target: target, rel: rel, content: lines.joined(separator: "\n"), info: info, dryRun: ctx.dryRun)
        let insChange = ActionChangeItem(label: "\(ctx.anchorMode) L\(pos + 1)", before: clipSnippet(anchorLine), after: clipSnippet(ctx.body))
        return FrameOutcome(ok: res.ok, badge: res.badge, target: rel, detail: res.detail, changes: [insChange], backupId: res.backupId, wasNewFile: res.wasNew)

    case "ai":
        let aiLabel = ctx.target.isEmpty ? (aiActor.isEmpty ? ctx.source : aiActor) : ctx.target
        logActionOk(badge: "AI", target: aiLabel, detail: ctx.body.isEmpty ? "attributed" : "\(ctx.body.count) chars")
        return FrameOutcome(
            ok: true,
            badge: "AI",
            target: aiLabel,
            detail: ctx.body.isEmpty ? "attributed" : "\(ctx.body.count) chars",
            changes: ctx.body.isEmpty ? [] : [ActionChangeItem(label: aiLabel, before: "", after: clipSnippet(ctx.body))]
        )

    case "plan":
        let parsed = parsePlanItems(from: ctx.body)
        let title = ctx.target.isEmpty ? "Current Plan" : ctx.target
        let appendMode = ["append", "add", "ajouter"].contains(ctx.tag.lowercased())
        let actor = aiActor.isEmpty ? ctx.source : aiActor
        if !ctx.dryRun {
            _ = PlanStore.shared.upsertPlan(
                projectPath: ctx.root.path,
                title: title,
                goal: parsed.goal,
                rawContent: ctx.body,
                items: parsed.items,
                authorAI: actor,
                append: appendMode
            )
        }
        let detail = parsed.items.isEmpty
            ? "\(ctx.body.count) chars\(ctx.dryRun ? " · dry-run" : "")"
            : "\(parsed.items.count) task(s)\(ctx.dryRun ? " · dry-run" : "")"
        logActionOk(badge: "PLAN", target: title, detail: detail)
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: title,
            detail: detail,
            changes: [ActionChangeItem(label: title, before: "", after: clipSnippet(ctx.body))]
        )

    case "plan-tree":
        let treeText = PlanStore.shared.buildPlanTreeText(projectPath: ctx.root.path, filter: ctx.target)
        let label = ctx.target.isEmpty ? "all plans" : ctx.target
        let payload = """
        # PLANS TREE: \(label)
        Source: dump-src

        ```
        \(treeText)
        ```
        """
        logActionOk(badge: "PLAN", target: label, detail: "tree copied to clipboard")
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: label,
            detail: "copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Plans Tree", before: "", after: clipSnippet(treeText))]
        )

    case "plan-read":
        let query = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let matches = PlanStore.shared.matchingPlans(projectPath: ctx.root.path, query: query)
        guard !matches.isEmpty else {
            let msg = query.isEmpty ? "no plans in workspace" : "no plan matched '\(query)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: query.isEmpty ? "plan-read" : query, detail: msg)
        }
        let payload = PlanStore.shared.exportPlansBundleForAI(matches)
        let targetLabel = matches.count == 1 ? matches[0].title : "\(matches.count) plans"
        logActionOk(badge: "PLAN", target: targetLabel, detail: "copied")
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: targetLabel,
            detail: "copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Plan", before: "", after: clipSnippet(payload))]
        )

    case "plan-search":
        let query = (ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest).trimmingCharacters(in: .whitespaces)
        let res = PlanStore.shared.searchPlans(projectPath: ctx.root.path, pattern: query)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: res.error)
        }
        let detail = "\(res.matchCount) match(es) across \(res.planCount) plan(s)"
        logActionOk(badge: "PLAN", target: query, detail: detail)
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: query,
            detail: detail,
            clipboardOutput: res.payload,
            changes: [ActionChangeItem(label: "Search", before: query, after: clipSnippet(res.payload))]
        )

    case "plan-replace", "plan-edit":
        let pairs = parseReplacePairs(body: ctx.body)
        guard !pairs.isEmpty else {
            let msg = "no `change this : ```...``` to this : ```...``` ` block for @@\(ctx.kind)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        let actor = aiActor.isEmpty ? ctx.source : aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
            return FrameOutcome(ok: true, badge: "PLAN", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
        }
        let res = PlanStore.shared.editPlan(projectPath: ctx.root.path, titleQuery: ctx.target, pairs: pairs, byAI: actor)
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.info)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.info, changes: res.changes)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: "replaced (\(res.info))")
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: "replaced (\(res.info))", changes: res.changes)

    case "plan-insert":
        let actor = aiActor.isEmpty ? ctx.source : aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
            return FrameOutcome(ok: true, badge: "PLAN", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
        }
        let res = PlanStore.shared.insertIntoPlan(
            projectPath: ctx.root.path,
            titleQuery: ctx.target,
            mode: ctx.anchorMode,
            anchor: ctx.anchor,
            body: ctx.body,
            byAI: actor
        )
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.detail)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.detail, changes: res.changes)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: "inserted (\(res.detail))")
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: "inserted (\(res.detail))", changes: res.changes)

    case "plan-move":
        var rawOld = ""
        var rawNew = ""
        if ctx.target.contains("->") {
            let parts = ctx.target.components(separatedBy: "->")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else if ctx.target.contains(" to ") {
            let parts = ctx.target.components(separatedBy: " to ")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else if ctx.target.contains(" vers ") {
            let parts = ctx.target.components(separatedBy: " vers ")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else {
            let msg = "plan-move requires '<old> -> <new>'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "MOVE", target: "\(rawOld) -> \(rawNew)", detail: "dry-run")
            return FrameOutcome(ok: true, badge: "MOVE", target: "\(rawOld) -> \(rawNew)", detail: "dry-run")
        }
        let res = PlanStore.shared.movePlan(projectPath: ctx.root.path, oldQuery: rawOld, newRaw: rawNew)
        if !res.ok {
            let msg = res.error ?? "plan move failed"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "\(rawOld) -> \(rawNew)", detail: msg)
        }
        logActionOk(badge: "MOVE", target: "\(res.oldRel) -> \(res.newRel)", detail: "plan moved")
        return FrameOutcome(
            ok: true,
            badge: "MOVE",
            target: "\(res.oldRel) -> \(res.newRel)",
            detail: "plan moved",
            changes: [ActionChangeItem(label: "Move Plan", before: res.oldRel, after: res.newRel)]
        )

    case "plan-delete":
        if ctx.dryRun {
            logActionOk(badge: "DELETE", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run (macOS Trash)")
            return FrameOutcome(ok: true, badge: "DELETE", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
        }
        let res = PlanStore.shared.deletePlanByQuery(projectPath: ctx.root.path, query: ctx.target)
        if !res.ok {
            let msg = res.error ?? "plan delete failed"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        logActionOk(badge: "DELETE", target: res.rel, detail: "moved to macOS Trash")
        return FrameOutcome(
            ok: true,
            badge: "DELETE",
            target: res.rel,
            detail: "moved to macOS Trash",
            changes: [ActionChangeItem(label: "Trash Plan", before: "\(res.title) (\(res.rel))", after: "")]
        )

    case "audit":
        let title = ctx.rawRest.isEmpty ? "@@audit" : "@@audit: \(ctx.rawRest)"
        logActionOk(badge: "AUDIT", target: title, detail: "\(ctx.body.count) chars")
        for line in ctx.body.components(separatedBy: "\n") {
            print("\(ui.cyan("│"))    \(ui.magenta("▸")) \(line)")
        }
        appendAuditLog(root: ctx.root, file: "audits.log", title: "## \(title)", body: ctx.body, source: ctx.source, dryRun: ctx.dryRun)
        return FrameOutcome(ok: true, badge: "AUDIT", target: title, detail: "\(ctx.body.count) chars")

    case "resume":
        let title = ctx.rawRest.isEmpty ? "@@resume" : "@@resume: \(ctx.rawRest)"
        logActionOk(badge: "RESUME", target: title, detail: "\(ctx.body.count) chars")
        for line in ctx.body.components(separatedBy: "\n") {
            print("\(ui.cyan("│"))    \(ui.yellow("◆")) \(line)")
        }
        appendAuditLog(root: ctx.root, file: "resume.log", title: "## \(title)", body: ctx.body, source: ctx.source, dryRun: ctx.dryRun)
        return FrameOutcome(ok: true, badge: "RESUME", target: title, detail: "\(ctx.body.count) chars")

    case "git":
        guard FileManager.default.fileExists(atPath: ctx.root.appendingPathComponent(".git").path) else {
            let msg = "not a git repository: \(ctx.root.path)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.rawRest, detail: msg)
        }
        let raw = ctx.rawRest.trimmingCharacters(in: CharacterSet.whitespaces)

        if raw.lowercased().hasPrefix("checkpoint") {
            let msg = raw.replacingOccurrences(of: #"(?i)^checkpoint\s*"#, with: "", options: NSString.CompareOptions.regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            let commitMsg = msg.isEmpty ? "chore(router): checkpoint [\(ctx.stamp)]" : msg

            if ctx.dryRun {
                logActionOk(badge: "GIT", target: "git add -A && git commit -m \(commitMsg)", detail: "dry-run")
                return FrameOutcome(ok: true, badge: "GIT", target: "checkpoint '\(commitMsg)'", detail: "dry-run")
            }

            let (addCode, _, addErr) = runGit(root: ctx.root, args: ["add", "-A"])
            if addCode != 0 {
                let errMsg = "git add -A failed: \(addErr)"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: errMsg)
                return FrameOutcome(ok: false, badge: "ERROR", target: "checkpoint", detail: errMsg)
            }

            let (_, statusOut, _) = runGit(root: ctx.root, args: ["status", "--porcelain"])
            if statusOut.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).isEmpty {
                logActionOk(badge: "GIT", target: "checkpoint", detail: "clean working tree · nothing to commit")
                return FrameOutcome(ok: true, badge: "GIT", target: "checkpoint", detail: "clean working tree")
            }

            let (cCode, cOut, cErr) = runGit(root: ctx.root, args: ["commit", "-m", commitMsg])
            if cCode != 0 {
                let errMsg = "git commit failed: \(cErr.isEmpty ? cOut : cErr)"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: errMsg)
                return FrameOutcome(ok: false, badge: "ERROR", target: "checkpoint", detail: errMsg)
            }
            logActionOk(badge: "GIT", target: "checkpoint '\(commitMsg)'", detail: "committed")
            return FrameOutcome(ok: true, badge: "GIT", target: "checkpoint '\(commitMsg)'", detail: "committed")
        }

        var parsedArgs = parseShellArgs(raw)
        if let first = parsedArgs.first?.lowercased() {
            switch first {
            case "statut": parsedArgs[0] = "status"
            case "journal": parsedArgs[0] = "log"
            case "ajouter": parsedArgs[0] = "add"
            case "branche": parsedArgs[0] = "branch"
            case "sauvegarde": parsedArgs[0] = "checkpoint"
            default: break
            }
        }
        let args = parsedArgs.isEmpty ? ["status", "--short"] : parsedArgs
        guard let sub = args.first?.lowercased(), allowedGitSubcommands.contains(sub) else {
            let msg = "disallowed git subcommand '\(args.first ?? "")'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: raw, detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "GIT", target: "git " + args.joined(separator: " "), detail: "dry-run")
            return FrameOutcome(ok: true, badge: "GIT", target: "git " + args.joined(separator: " "), detail: "dry-run")
        }
        let (code, out, err) = runGit(root: ctx.root, args: args)
        if code != 0 {
            let msg = "git \(args.joined(separator: " ")) failed: \(err.isEmpty ? out : err)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "git \(sub)", detail: msg)
        }
        let summary = out.components(separatedBy: "\n").first?.trimmingCharacters(in: CharacterSet.whitespaces) ?? "ok"
        logActionOk(badge: "GIT", target: "git " + args.joined(separator: " "), detail: summary)
        return FrameOutcome(ok: true, badge: "GIT", target: "git " + args.joined(separator: " "), detail: summary.isEmpty ? "ok" : summary)

    case "command", "cmd", "run", "sh":
        let cmd = extractCommandText(ctx: ctx)
        guard !cmd.isEmpty else {
            let msg = "empty command body"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "@@\(ctx.kind)", detail: msg)
        }
        let targetPreview = String(cmd.replacingOccurrences(of: "\n", with: " ; ").prefix(90))
        if ctx.dryRun {
            logActionOk(badge: "CMD", target: targetPreview, detail: "dry-run")
            return FrameOutcome(ok: true, badge: "CMD", target: targetPreview, detail: "dry-run", outputLog: cmd)
        }

        let auth = authorizeCommand(
            command: cmd,
            root: ctx.root,
            isTerminal: false,
            allowInteractivePrompt: allowInteractivePrompt
        )
        guard auth.allowed else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: auth.reason)
            return FrameOutcome(ok: false, badge: "ERROR", target: targetPreview, detail: auth.reason, outputLog: "$ \(cmd)\n\n[blocked: \(auth.reason)]")
        }

        onState?(.running)
        let settings = WorkspaceStore.shared.effectiveSettings(for: ctx.root)
        let res = runHeadlessCommand(root: ctx.root, command: cmd, timeout: settings.commandTimeoutSeconds)
        let ok = (res.exitCode == 0 && !res.timedOut)
        let detailText = res.timedOut ? "timed out (\(Int(settings.commandTimeoutSeconds))s)" : "exit \(res.exitCode)"

        let fullLog = "$ \(cmd)\n[exit \(res.exitCode)]\n\n\(res.output)"
        let hasCopyTag = ["copy", "copier"].contains(ctx.tag.lowercased())
        let shouldCopy: Bool = {
            if hasCopyTag { return true }
            switch settings.commandCopyMode {
            case .always:     return true
            case .standalone: return isStandalone
            case .explicit:   return false
            }
        }()

        let clipboardPayload: String = shouldCopy ? """
        # COMMAND OUTPUT (exit \(res.exitCode))
        Source: dump-src

        ```sh
        $ \(cmd)
        ```

        ```
        \(res.output.isEmpty ? "(no output)" : res.output)
        ```
        """ : ""

        let cmdChanges = [ActionChangeItem(
            label: "exit \(res.exitCode)",
            before: "$ \(cmd)",
            after: clipSnippet(res.output.isEmpty ? "(no output)" : res.output, maxLines: 18, maxChars: 1200)
        )]
        if ok {
            logActionOk(badge: "CMD", target: targetPreview, detail: shouldCopy ? "\(detailText) · copied" : detailText)
            return FrameOutcome(
                ok: true,
                badge: "CMD",
                target: targetPreview,
                detail: shouldCopy ? "\(detailText) · copied" : detailText,
                outputLog: fullLog,
                clipboardOutput: clipboardPayload,
                copiedToClipboard: shouldCopy,
                changes: cmdChanges
            )
        } else {
            let errDetail = res.output.isEmpty ? detailText : "\(detailText)\n\(clipSnippet(res.output, maxLines: 12, maxChars: 800))"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: "\(targetPreview) (\(detailText))")
            return FrameOutcome(
                ok: false,
                badge: "ERROR",
                target: targetPreview,
                detail: errDetail,
                outputLog: fullLog,
                clipboardOutput: clipboardPayload,
                copiedToClipboard: shouldCopy,
                changes: cmdChanges
            )
        }

    case "terminal", "term":
        let cmd = extractCommandText(ctx: ctx)
        guard !cmd.isEmpty else {
            let msg = "empty terminal command"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "@@\(ctx.kind)", detail: msg)
        }
        let targetPreview = String(cmd.replacingOccurrences(of: "\n", with: " ; ").prefix(90))
        if ctx.dryRun {
            logActionOk(badge: "TERM", target: targetPreview, detail: "dry-run")
            return FrameOutcome(ok: true, badge: "TERM", target: targetPreview, detail: "dry-run", outputLog: cmd)
        }

        let auth = authorizeCommand(
            command: cmd,
            root: ctx.root,
            isTerminal: true,
            allowInteractivePrompt: allowInteractivePrompt
        )
        guard auth.allowed else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: auth.reason)
            return FrameOutcome(ok: false, badge: "ERROR", target: targetPreview, detail: auth.reason, outputLog: "$ \(cmd)\n\n[blocked: \(auth.reason)]")
        }

        let settings = WorkspaceStore.shared.effectiveSettings(for: ctx.root)
        let launch = launchCommandInTerminal(root: ctx.root, command: cmd, preference: settings.terminalApp)
        if launch.ok {
            logActionOk(badge: "TERM", target: targetPreview, detail: "opened in \(launch.appName)")
            return FrameOutcome(
                ok: true,
                badge: "TERM",
                target: targetPreview,
                detail: "opened in \(launch.appName)",
                outputLog: "$ \(cmd)\n\nOpened in \(launch.appName)",
                changes: [ActionChangeItem(label: launch.appName, before: "", after: "$ \(cmd)")]
            )
        } else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: launch.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: targetPreview, detail: launch.error, outputLog: "$ \(cmd)\n\n[error: \(launch.error)]")
        }

    case "skill-tree":
        SkillStore.shared.reload(notify: false)
        let treeText = SkillStore.shared.buildSkillTreeText(filter: ctx.target)
        let label = ctx.target.isEmpty ? "all skills" : ctx.target
        let payload = """
        # SKILLS TREE: \(label)
        Source: dump-src

        ```
        \(treeText)
        ```
        """
        logActionOk(badge: "SKILLS", target: label, detail: "queued for clipboard")
        return FrameOutcome(
            ok: true,
            badge: "SKILLS",
            target: label,
            detail: "copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Skills Tree", before: "", after: clipSnippet(treeText))]
        )

    case "skill-read":
        SkillStore.shared.reload(notify: false)
        let query = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let matches = SkillStore.shared.matchingSkills(for: query)
        guard !matches.isEmpty else {
            let msg = "no skill matched '\(query)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: msg)
        }

        let payload: String
        if matches.count == 1, let s = matches.first {
            payload = """
            # SKILL: \(s.relPath) (\(s.name))
            Source: dump-src

            ```markdown
            \(s.rawContent.trimmingCharacters(in: .newlines))
            ```
            """
        } else {
            var chunks: [String] = ["# SKILLS DUMP (\(matches.count) skills)", "Source: dump-src", ""]
            for s in matches {
                chunks.append("======================================================================")
                chunks.append("SKILL: \(s.relPath) (\(s.name))")
                chunks.append("======================================================================")
                chunks.append(s.rawContent.trimmingCharacters(in: .newlines))
                chunks.append("")
            }
            payload = chunks.joined(separator: "\n")
        }

        let targetLabel = matches.count == 1 ? matches[0].relPath : "\(query) (\(matches.count) skills)"
        logActionOk(badge: "SKILLS", target: targetLabel, detail: "queued for clipboard")
        return FrameOutcome(
            ok: true,
            badge: "SKILLS",
            target: targetLabel,
            detail: "copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Loaded", before: "", after: matches.map { $0.relPath }.joined(separator: "\n"))]
        )

    case "skill-search":
        SkillStore.shared.reload(notify: false)
        let query = (ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest).trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            let msg = "empty skill search query"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: msg)
        }
        let regex = (try? NSRegularExpression(pattern: query, options: [.caseInsensitive]))
            ?? (try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: query), options: [.caseInsensitive]))
        var blocks: [String] = []
        for s in SkillStore.shared.skills {
            let lines = s.rawContent.components(separatedBy: "\n")
            var hitLines: [String] = []
            for (idx, line) in lines.enumerated() {
                let ns = line as NSString
                if regex?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                    hitLines.append("> L\(idx + 1): \(line)")
                }
            }
            if !hitLines.isEmpty {
                blocks.append("## \(s.relPath) (\(s.name))\n```markdown\n\(hitLines.prefix(12).joined(separator: "\n"))\n```")
            }
        }
        guard !blocks.isEmpty else {
            let msg = "no skills matched '\(query)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: msg)
        }
        let payload = """
        # SKILL SEARCH RESULTS: `\(query)` (\(blocks.count) skills)
        Source: dump-src

        \(blocks.joined(separator: "\n\n"))
        """
        logActionOk(badge: "SKILLS", target: query, detail: "\(blocks.count) skill(s) matched")
        return FrameOutcome(
            ok: true,
            badge: "SKILLS",
            target: query,
            detail: "\(blocks.count) skill(s) matched",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Search", before: query, after: clipSnippet(payload))]
        )

    case "skill-create":
        guard let (target, rel) = SkillStore.shared.resolveSkillPath(ctx.target) else {
            let msg = "invalid skill path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        let prevContent = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        let content = ctx.body.hasSuffix("\n") || ctx.body.isEmpty ? ctx.body : ctx.body + "\n"
        let res = writeFile(target: target, rel: "skills/\(rel)", content: content, info: "skill", dryRun: ctx.dryRun)
        if res.ok && !ctx.dryRun {
            if ctx.tag.lowercased() == "inactive" {
                SkillStore.shared.setActive(rel, false)
            } else {
                let parsed = SkillStore.shared.parseFrontmatter(content)
                if let activeDef = parsed.activeDefault {
                    SkillStore.shared.setActive(rel, activeDef)
                }
            }
            SkillStore.shared.reload()
        }
        return FrameOutcome(
            ok: res.ok,
            badge: res.badge,
            target: "skills/\(rel)",
            detail: res.detail,
            changes: [ActionChangeItem(label: res.badge, before: clipSnippet(prevContent), after: clipSnippet(content))]
        )

    case "skill-edit":
        guard let (target, rel) = SkillStore.shared.resolveSkillPath(ctx.target) else {
            let msg = "invalid skill path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path),
              let existing = try? String(contentsOf: target, encoding: .utf8) else {
            let msg = "skill does not exist: skills/\(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        let pairs = parseReplacePairs(body: ctx.body)
        if pairs.isEmpty {
            let msg = "no replace block found for skills/\(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        let (updated, modeInfo, replaceChanges) = applyReplacePairs(existing: existing, pairs: pairs)
        guard let finalContent = updated else {
            let msg = "skills/\(rel): \(modeInfo)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg, changes: replaceChanges)
        }
        let res = writeFile(target: target, rel: "skills/\(rel)", content: finalContent, info: "skill(\(modeInfo))", dryRun: ctx.dryRun)
        if res.ok && !ctx.dryRun {
            SkillStore.shared.reload()
        }
        return FrameOutcome(ok: res.ok, badge: res.badge, target: "skills/\(rel)", detail: res.detail, changes: replaceChanges)

    case "skill-insert":
        guard let (target, rel) = SkillStore.shared.resolveSkillPath(ctx.target) else {
            let msg = "invalid skill path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path),
              let existing = try? String(contentsOf: target, encoding: .utf8) else {
            let msg = "skill does not exist: skills/\(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        if !["after", "before"].contains(ctx.anchorMode) || ctx.anchor.isEmpty {
            let msg = "skill-insert requires `<path> after <anchor>` or `before <anchor>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        var lines = existing.components(separatedBy: "\n")
        let matches = lines.enumerated().filter { $0.element.contains(ctx.anchor) }.map { $0.offset }
        if matches.isEmpty {
            let msg = "anchor not found in skills/\(rel): '\(ctx.anchor)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        if matches.count > 1 {
            let msg = "anchor ambiguous (\(matches.count) matches) in skills/\(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        let pos = matches[0]
        let anchorLine = lines[pos]
        let insertPos = ctx.anchorMode == "after" ? pos + 1 : pos
        lines.insert(contentsOf: ctx.body.components(separatedBy: "\n"), at: insertPos)
        let res = writeFile(target: target, rel: "skills/\(rel)", content: lines.joined(separator: "\n"), info: "skill-insert:\(ctx.anchorMode)", dryRun: ctx.dryRun)
        if res.ok && !ctx.dryRun {
            SkillStore.shared.reload()
        }
        let ch = ActionChangeItem(label: "\(ctx.anchorMode) L\(pos + 1)", before: clipSnippet(anchorLine), after: clipSnippet(ctx.body))
        return FrameOutcome(ok: res.ok, badge: res.badge, target: "skills/\(rel)", detail: res.detail, changes: [ch])

    case "skill-move":
        var rawOld = ""
        var rawNew = ""
        if ctx.target.contains("->") {
            let parts = ctx.target.components(separatedBy: "->")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else if ctx.target.contains(" to ") {
            let parts = ctx.target.components(separatedBy: " to ")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else if ctx.target.contains(" vers ") {
            let parts = ctx.target.components(separatedBy: " vers ")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else {
            let msg = "skill-move requires '<old> -> <new>'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard let (oldURL, oldRel) = SkillStore.shared.resolveSkillPath(rawOld),
              let (newURL, newRel) = SkillStore.shared.resolveSkillPath(rawNew) else {
            let msg = "invalid skill move paths: '\(rawOld)' -> '\(rawNew)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: oldURL.path) else {
            let msg = "skill does not exist: skills/\(oldRel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(oldRel)", detail: msg)
        }
        let moveChanges = [ActionChangeItem(label: "Move Skill", before: "skills/\(oldRel)", after: "skills/\(newRel)")]
        if ctx.dryRun {
            logActionOk(badge: "MOVE", target: "skills/\(oldRel) -> skills/\(newRel)", detail: "dry-run")
            return FrameOutcome(ok: true, badge: "MOVE", target: "skills/\(oldRel) -> skills/\(newRel)", detail: "dry-run", changes: moveChanges)
        }
        do {
            try FileManager.default.createDirectory(at: newURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: oldURL, to: newURL)
            SkillStore.shared.renameStateKey(from: oldRel, to: newRel)
            SkillStore.shared.reload()
            logActionOk(badge: "MOVE", target: "skills/\(oldRel) -> skills/\(newRel)", detail: "moved")
            return FrameOutcome(ok: true, badge: "MOVE", target: "skills/\(oldRel) -> skills/\(newRel)", detail: "moved", changes: moveChanges)
        } catch {
            let msg = "skill move failed: \(error)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(oldRel)", detail: msg)
        }

    case "skill-delete":
        guard let (target, rel) = SkillStore.shared.resolveSkillPath(ctx.target) else {
            let msg = "invalid skill path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            let msg = "skill does not exist: skills/\(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "DELETE", target: "skills/\(rel)", detail: "dry-run (macOS Trash)")
            return FrameOutcome(ok: true, badge: "DELETE", target: "skills/\(rel)", detail: "dry-run")
        }
        do {
            try FileManager.default.trashItem(at: target, resultingItemURL: nil)
            SkillStore.shared.reload()
            logActionOk(badge: "DELETE", target: "skills/\(rel)", detail: "moved to macOS Trash")
            return FrameOutcome(ok: true, badge: "DELETE", target: "skills/\(rel)", detail: "moved to macOS Trash", changes: [ActionChangeItem(label: "Trash", before: "skills/\(rel)", after: "")])
        } catch {
            let msg = "skill delete failed: \(error)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }

    case "skill-enable", "skill-disable":
        SkillStore.shared.reload(notify: false)
        let enable = (ctx.kind == "skill-enable")
        var q = ctx.target.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        if q.hasPrefix("skills/") { q = String(q.dropFirst(7)) }
        let folderClean = q.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let badge = enable ? "SKILL+" : "SKILL-"

        if SkillStore.shared.folders.contains(where: { $0.lowercased() == folderClean.lowercased() }) || q.hasSuffix("/") {
            let folderMatches = SkillStore.shared.skills.filter { $0.folder.lowercased() == folderClean.lowercased() }
            if !ctx.dryRun {
                SkillStore.shared.setFolderActive(folderClean, enable)
            }
            let detail = "\(folderMatches.count) skill(s) \(enable ? "enabled" : "disabled")"
            logActionOk(badge: badge, target: "\(folderClean)/", detail: detail)
            return FrameOutcome(
                ok: true,
                badge: badge,
                target: "\(folderClean)/",
                detail: detail,
                changes: [ActionChangeItem(label: enable ? "Enabled Folder" : "Disabled Folder", before: "", after: folderMatches.map { $0.relPath }.joined(separator: "\n"))]
            )
        }

        let matched = SkillStore.shared.matchingSkills(for: q)
        guard !matched.isEmpty else {
            let msg = "no skill or folder matched '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        if !ctx.dryRun {
            for s in matched {
                SkillStore.shared.setActive(s.relPath, enable)
            }
        }
        let targetLabel = matched.count == 1 ? matched[0].relPath : "\(matched.count) skills"
        let detail = enable ? "activated" : "deactivated"
        logActionOk(badge: badge, target: targetLabel, detail: detail)
        return FrameOutcome(
            ok: true,
            badge: badge,
            target: targetLabel,
            detail: detail,
            changes: [ActionChangeItem(label: detail, before: "", after: matched.map { $0.relPath }.joined(separator: "\n"))]
        )

    default:
        if let devOutcome = handleDevToolsFrame(ctx, allowInteractivePrompt: allowInteractivePrompt, batch: batch) {
            return devOutcome
        }
        if let lifeOutcome = handleLifeFrame(ctx, allowInteractivePrompt: allowInteractivePrompt, batch: batch) {
            return lifeOutcome
        }
        let msg = "unknown action '@@\(ctx.kind)'"
        logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
        return FrameOutcome(ok: false, badge: "ERROR", target: "@@\(ctx.kind)", detail: msg)
    }
}

let routerBatchQueue = DispatchQueue(label: "clipboard-router.batch", qos: .userInitiated)

@discardableResult
func runPayload(
    root: URL,
    text: String,
    dryRun: Bool,
    store: ClipboardSourceStore?,
    asyncCommands: Bool = false,
    allowInteractivePrompt: Bool = true,
    onState: ((RouterState) -> Void)? = nil,
    onRunningSummary: ((String) -> Void)? = nil,
    completion: ((Bool) -> Void)? = nil
) -> Bool {
    let clean = normalizeText(text)
    guard !clean.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).isEmpty else {
        completion?(false)
        return false
    }

    let source = detectClipboardSource(text: clean)
    let preview = String(clean.components(separatedBy: "\n").first?.prefix(80) ?? "")
    let projectName = root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent
    let rawSnippet = String(clean.prefix(32_000))

    // Suppress yellow ignored flash when router's own clipboard output arrives
    if source == "dump-src" ||
       clean.hasPrefix("# SOURCE DUMP") ||
       clean.hasPrefix("# READ CONTEXT") ||
       clean.hasPrefix("# PROJECT FILE TREE") ||
       clean.hasPrefix("# SEARCH RESULTS") ||
       clean.hasPrefix("# COMMAND OUTPUT") ||
       clean.hasPrefix("# CONTEXT BUNDLE") ||
       clean.hasPrefix("# SKILLS") ||
       clean.hasPrefix("# SKILL") ||
       clean.hasPrefix("# PLAN") ||
       clean.hasPrefix("# CALENDAR") ||
       clean.hasPrefix("# REMINDERS") ||
       clean.hasPrefix("# MAIL") ||
       clean.hasPrefix("# TIMERS") ||
       clean.hasPrefix("# CONTACTS") ||
       clean.hasPrefix("# MESSAGES") ||
       clean.hasPrefix("# API ") ||
       clean.hasPrefix("# WEBSOCKET") {
        onState?(.copied)
        completion?(false)
        return false
    }

    if let st = store {
        st.load()
        if !st.recordSeen(source: source) {
            logIgnored(preview: preview, source: source, reason: "source '\(source)' disabled")
            EventHistoryStore.shared.append(RouterEvent(
                id: UUID().uuidString,
                timestamp: Date(),
                projectName: projectName,
                projectPath: root.path,
                sourceApp: source,
                status: "ignored",
                summary: "Blocked disabled source '\(source)'",
                actions: [],
                rawPreview: rawSnippet
            ))
            onState?(.ignored)
            completion?(false)
            return false
        }
    }

    let f = DateFormatter()
    f.dateFormat = "yyyyMMdd-HHmmss-SSS"
    let stamp = f.string(from: Date())
    let frames = extractFrames(root: root, text: clean, stamp: stamp, dryRun: dryRun, source: source)
    if frames.isEmpty {
        logIgnored(preview: preview, source: source)
        EventHistoryStore.shared.append(RouterEvent(
            id: UUID().uuidString,
            timestamp: Date(),
            projectName: projectName,
            projectPath: root.path,
            sourceApp: source,
            status: "ignored",
            summary: "No @@<action> frames · \(preview)",
            actions: [],
            rawPreview: rawSnippet
        ))
        onState?(.ignored)
        completion?(false)
        return false
    }

    let aiBadgeName = frames.first(where: { $0.kind == "ai" && !$0.target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?
        .target.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let effectiveActor = aiBadgeName.isEmpty ? source : aiBadgeName
    let eventSourceLabel = aiBadgeName.isEmpty ? source : (source == "unknown" ? aiBadgeName : "\(aiBadgeName) (\(source))")

    let executeBatch: () -> Bool = {
        logBanner("Clipboard Payload · \(timestamp())", subtitle: "\(frames.count) frame(s) · src=\(eventSourceLabel)")
        var okCount = 0
        var errCount = 0
        var isClipboardInflow = false
        var eventActions: [RouterEventAction] = []
        var capturedOutputs: [String] = []
        var clipboardOutputs: [String] = []
        var clipboardImages: [URL] = []
        let standalone = (frames.count == 1)
        let batchContext = BatchPermissionContext(frames: frames)

        for frame in frames {
            if ["read", "filetree", "grep", "skill-read", "skill-tree", "skill-search", "plan-tree", "plan-read", "plan-search"].contains(frame.kind) || lifeReadKinds.contains(frame.kind) || devToolsReadKinds.contains(frame.kind) {
                isClipboardInflow = true
            }
            let outcome = handleFrame(
                frame,
                isStandalone: standalone,
                allowInteractivePrompt: allowInteractivePrompt,
                aiActor: effectiveActor,
                onState: onState,
                batch: batchContext
            )
            if outcome.copiedToClipboard {
                isClipboardInflow = true
            }
            if !outcome.clipboardOutput.isEmpty {
                clipboardOutputs.append(outcome.clipboardOutput)
            }
            if !outcome.clipboardImageURLs.isEmpty {
                clipboardImages.append(contentsOf: outcome.clipboardImageURLs)
            }
            if !outcome.outputLog.isEmpty {
                capturedOutputs.append(outcome.outputLog)
            }
            eventActions.append(RouterEventAction(
                badge: outcome.badge,
                kind: frame.kind,
                target: outcome.target,
                detail: outcome.detail,
                ok: outcome.ok,
                changes: outcome.changes,
                backupId: outcome.backupId,
                wasNewFile: outcome.wasNewFile
            ))
            if outcome.ok {
                okCount += 1
            } else {
                errCount += 1
            }
        }

        if !clipboardOutputs.isEmpty || !clipboardImages.isEmpty {
            let finalClipboardText: String?
            if clipboardOutputs.isEmpty {
                finalClipboardText = nil
            } else if clipboardOutputs.count == 1 {
                finalClipboardText = clipboardOutputs[0]
            } else {
                finalClipboardText = """
                # CONTEXT BUNDLE (\(clipboardOutputs.count) items)
                Source: dump-src

                \(clipboardOutputs.joined(separator: "\n\n---\n\n"))
                """
            }
            let writePB = {
                writeDumpToPasteboard(text: finalClipboardText, imageURLs: clipboardImages)
            }
            if Thread.isMainThread { writePB() } else { DispatchQueue.main.sync { writePB() } }
        }

        logFooter(ok: okCount, err: errCount, dryRun: dryRun)

        let settings = WorkspaceStore.shared.effectiveSettings(for: root)
        let isMutatingBatch = eventActions.contains { ["NEW", "UPDATE", "MOVE", "DELETE"].contains($0.badge) }

        // Atomic Turn-Level Git Checkpoint: Single clean commit per AI response
        if okCount > 0 && errCount == 0 && !dryRun && !isClipboardInflow && isMutatingBatch {
            if settings.gitCheckpointMode == .turn && FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) {
                let mutatedTargets = eventActions
                    .filter { ["NEW", "UPDATE", "MOVE", "DELETE"].contains($0.badge) && $0.ok }
                    .map { $0.target }
                if !mutatedTargets.isEmpty {
                    var gitAddArgs = ["add"]
                    for t in mutatedTargets {
                        if t.contains("->") {
                            let parts = t.components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespaces) }
                            gitAddArgs.append(contentsOf: parts)
                        } else {
                            gitAddArgs.append(t)
                        }
                    }
                    _ = runGit(root: root, args: gitAddArgs)
                    let (_, statusOut, _) = runGit(root: root, args: ["status", "--porcelain"])
                    if !statusOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let commitMsg = "clipdump(turn): updated \(mutatedTargets.count) file(s) [\(timestamp())]"
                        let (cCode, _, _) = runGit(root: root, args: ["commit", "-m", commitMsg])
                        if cCode == 0 {
                            logActionOk(badge: "GIT", target: commitMsg, detail: "checkpoint auto-saved")
                        }
                    }
                }
            }
        }

        let eventStatus: String
        if okCount > 0 && errCount == 0 {
            if isClipboardInflow {
                eventStatus = "copied"
                onState?(.copied)
            } else if dryRun {
                eventStatus = "dry-run"
                onState?(.success)
            } else {
                eventStatus = "written"
                onState?(.success)
            }
        } else {
            eventStatus = "error"
            onState?(.error)

            // Auto Error Bundle: Gather all action failures & closest block diagnostics into clipboard
            let failedActions = eventActions.filter { !$0.ok }
            if !failedActions.isEmpty {
                var errChunks: [String] = [
                    "# CLIPDUMP ACTION ERRORS (\(failedActions.count) failure(s) in \(projectName))",
                    "Source: dump-src",
                    "> The following action(s) could not be applied to the codebase. Review the closest matching file blocks below to supply an exact replacement."
                ]
                for (errIdx, fa) in failedActions.enumerated() {
                    errChunks.append("""
                    ======================================================================
                    ERROR #\(errIdx + 1): @@\(fa.kind) `\(fa.target)`
                    ======================================================================
                    \(fa.detail)
                    """)
                }
                let errorPayload = errChunks.joined(separator: "\n\n")
                let writePB = {
                    writeDumpToPasteboard(text: errorPayload, imageURLs: [])
                }
                if Thread.isMainThread { writePB() } else { DispatchQueue.main.sync { writePB() } }
                logActionErr(index: 0, digest: "errs", msg: "Action failure diagnostics copied to clipboard for AI pasting.")
            }
        }

        let firstTarget = eventActions.first?.target ?? ""
        let firstBadge = eventActions.first?.badge ?? ""
        let summary: String
        if eventActions.count == 1 {
            summary = "\(firstBadge) \(firstTarget)"
        } else {
            summary = "\(eventActions.count) actions (\(okCount) ok, \(errCount) err) · \(firstBadge) \(firstTarget)"
        }

        _ = capturedOutputs
        EventHistoryStore.shared.append(RouterEvent(
            id: UUID().uuidString,
            timestamp: Date(),
            projectName: projectName,
            projectPath: root.path,
            sourceApp: eventSourceLabel,
            status: eventStatus,
            summary: summary,
            actions: eventActions,
            rawPreview: rawSnippet
        ))

        let success = (okCount > 0 && errCount == 0)
        if asyncCommands {
            DispatchQueue.main.async {
                completion?(success)
            }
        } else {
            completion?(success)
        }
        return success
    }

    let batchCommandSummary: String = {
        let items = frames.prefix(3).map { f -> String in
            let t = f.target.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? "@@\(f.kind)" : "@@\(f.kind): \(String(t.prefix(24)))"
        }
        return items.joined(separator: " · ") + (frames.count > 3 ? " (+\(frames.count - 3))" : "")
    }()
    if asyncCommands {
        onRunningSummary?(batchCommandSummary)
        onState?(.running)
        routerBatchQueue.async {
            _ = executeBatch()
        }
        return true
    } else {
        onRunningSummary?(batchCommandSummary)
        return executeBatch()
    }
}

// MARK: - 11. Native Spotlight Window (Folder Drill-Down, Cmd+Enter & Cmd+C)

final class DumpSrcPanel: NSPanel {
    override var canBecomeKey: Bool { return true }
    override var canBecomeMain: Bool { return true }
}

final class RealtimeSearchController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var indexer: ProjectIndexer
    var window: DumpSrcPanel!
    var searchField: NSTextField!
    var stagedBadge: NSTextField!
    var statusToast: NSTextField!
    var tableView: NSTableView!
    var filtered: [IndexedItem] = []

    var stagedPaths = Set<String>()
    var onSelected: (([String]) -> Void)?
    var onDismiss: (() -> Void)?
    private var toastTimer: Timer?
    private var keyMonitor: Any?

    init(indexer: ProjectIndexer) {
        self.indexer = indexer
        super.init()
        setupUI()
    }

    deinit {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
    }

    func setupUI() {
        let panel = DumpSrcPanel(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.delegate = self
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.center()

        let glass = NSVisualEffectView(frame: panel.contentView!.bounds)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 20
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]

        let rootStack = NSStackView(frame: glass.bounds)
        rootStack.orientation = .vertical
        rootStack.spacing = 14
        rootStack.edgeInsets = NSEdgeInsets(top: 48, left: 26, bottom: 20, right: 26)
        rootStack.autoresizingMask = [.width, .height]

        let searchBox = NSBox()
        searchBox.boxType = .custom
        searchBox.cornerRadius = 12
        searchBox.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.5)
        searchBox.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        searchBox.borderWidth = 1
        searchBox.wantsLayer = true

        let searchBoxStack = NSStackView()
        searchBoxStack.orientation = .horizontal
        searchBoxStack.spacing = 12
        searchBoxStack.alignment = .centerY
        searchBoxStack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

        let searchIcon = NSImageView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        if #available(macOS 11.0, *) {
            searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
            searchIcon.contentTintColor = NSColor.secondaryLabelColor
        }
        searchBoxStack.addArrangedSubview(searchIcon)

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 18, weight: .regular)
        searchField.placeholderString = L10n.t(
            "Search files, folders, or #tags to share with AI… (↑/↓ · ⏎ open · ⌘⏎ copy)",
            "Rechercher des fichiers, dossiers ou #tags pour l'IA… (↑/↓ · ⏎ ouvrir · ⌘⏎ copier)"
        )
        searchField.delegate = self
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchBoxStack.addArrangedSubview(searchField)

        searchBox.contentView = searchBoxStack
        rootStack.addArrangedSubview(searchBox)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 768, height: 370))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autoresizingMask = [.width, .height]

        tableView = NSTableView(frame: scroll.bounds)
        tableView.headerView = nil
        tableView.rowHeight = 44
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.delegate = self
        tableView.dataSource = self
        tableView.target = self
        tableView.doubleAction = #selector(onDoubleClicked)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        col.width = 750
        tableView.addTableColumn(col)

        scroll.documentView = tableView
        rootStack.addArrangedSubview(scroll)

        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 12
        bottomRow.alignment = .centerY

        stagedBadge = NSTextField(labelWithString: "Selected: 0 files · ~0 tokens")
        stagedBadge.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
        stagedBadge.textColor = NSColor.labelColor
        bottomRow.addArrangedSubview(stagedBadge)

        let tipLabel = NSTextField(labelWithString: "· ↑/↓ navigate · ⏎ open · ⌘⏎/⌘C copy · Space stage")
        tipLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        tipLabel.textColor = NSColor.tertiaryLabelColor
        bottomRow.addArrangedSubview(tipLabel)

        let spacerBottom = NSView()
        spacerBottom.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bottomRow.addArrangedSubview(spacerBottom)

        statusToast = NSTextField(labelWithString: "")
        statusToast.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        statusToast.textColor = NSColor.systemPurple
        bottomRow.addArrangedSubview(statusToast)

        let copyBtn = NSButton(title: L10n.t("Copy for AI (⌘⏎)", "Copier pour l'IA (⌘⏎)"), target: self, action: #selector(copyCommandTriggered))
        copyBtn.bezelStyle = .rounded
        bottomRow.addArrangedSubview(copyBtn)

        rootStack.addArrangedSubview(bottomRow)
        glass.addSubview(rootStack)
        panel.contentView = glass
        self.window = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.window.isVisible else { return event }

            if event.keyCode == 53 ||
               (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "w") {
                self.hidePanel()
                return nil
            }

            if event.keyCode == 125 {
                let maxRow = self.filtered.count - 1
                if maxRow >= 0 {
                    let next = min(maxRow, max(0, self.tableView.selectedRow + 1))
                    self.tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(next)
                    self.updateBottomTokenCount()
                }
                return nil
            }

            if event.keyCode == 126 {
                let maxRow = self.filtered.count - 1
                if maxRow >= 0 {
                    let prev = max(0, self.tableView.selectedRow - 1)
                    self.tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(prev)
                    self.updateBottomTokenCount()
                }
                return nil
            }

            if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "r" {
                self.indexer.reindex()
                self.updateFilter(query: self.searchField.stringValue)
                self.showToast("Reindexed")
                return nil
            }

            if (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "c") ||
               (event.modifierFlags.contains(.command) && event.keyCode == 36) {
                self.copyCommandTriggered()
                return nil
            }

            if event.keyCode == 36 && !event.modifierFlags.contains(.command) {
                let row = self.tableView.selectedRow
                if row >= 0 && row < self.filtered.count {
                    let item = self.filtered[row]
                    if item.kind == .directory {
                        self.drillDownIntoFolder(item.label)
                        return nil
                    } else {
                        self.copyCommandTriggered()
                        return nil
                    }
                }
            }

            if event.keyCode == 49 {
                let row = self.tableView.selectedRow
                if row >= 0 && row < self.filtered.count {
                    self.toggleStagedRow(row)
                    return nil
                }
            }

            return event
        }

        updateFilter(query: "")
    }

    func showToast(_ message: String) {
        toastTimer?.invalidate()
        statusToast.stringValue = message
        toastTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            self?.statusToast.stringValue = ""
        }
    }

    func show(onSelected: @escaping ([String]) -> Void, onDismiss: (() -> Void)? = nil) {
        self.onSelected = onSelected
        self.onDismiss = onDismiss
        updateFilter(query: searchField.stringValue)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(searchField)
    }

    func hidePanel() {
        window.orderOut(nil)
        onDismiss?()
    }

    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }

    func controlTextDidChange(_ obj: Notification) {
        updateFilter(query: searchField.stringValue)
    }

    func drillDownIntoFolder(_ folderPath: String) {
        searchField.stringValue = folderPath
        updateFilter(query: folderPath)
        window.makeFirstResponder(searchField)
        if let editor = searchField.currentEditor() {
            editor.selectedRange = NSRange(location: folderPath.count, length: 0)
        }
    }

    func updateFilter(query: String) {
        filtered = indexer.filter(query: query)
        tableView.reloadData()

        if !filtered.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        updateBottomTokenCount()
    }

    func updateBottomTokenCount() {
        var pathsToCount = Set<String>()

        if !stagedPaths.isEmpty {
            pathsToCount = stagedPaths
        } else {
            let row = tableView.selectedRow
            if row >= 0 && row < filtered.count {
                pathsToCount.formUnion(filtered[row].relPaths)
            } else {
                for item in filtered.prefix(15) {
                    pathsToCount.formUnion(item.relPaths)
                }
            }
        }

        var totalTextChars = 0
        var textOrPDFCount = 0
        var photoCount = 0

        for p in pathsToCount {
            let ext = "." + (p as NSString).pathExtension.lowercased()
            if imageExts.contains(ext) {
                photoCount += 1
            } else {
                textOrPDFCount += 1
                let size = indexer.allFileSizes[p] ?? 500
                totalTextChars += pdfExts.contains(ext) ? (size / 3) : size
            }
        }

        let prefix = stagedPaths.isEmpty ? "Selected" : "Staged"
        var parts: [String] = []
        if textOrPDFCount > 0 {
            parts.append(textOrPDFCount == 1 ? "1 file" : "\(textOrPDFCount) files")
        }
        if photoCount > 0 {
            parts.append(photoCount == 1 ? "1 photo" : "\(photoCount) photos")
        }
        if parts.isEmpty {
            parts.append("0 files")
        }

        if totalTextChars > 0 {
            let estimatedTokens = max(1, totalTextChars / 4)
            stagedBadge.stringValue = "\(prefix): \(parts.joined(separator: ", ")) · ~\(formatTokenCount(estimatedTokens)) tokens"
        } else {
            stagedBadge.stringValue = "\(prefix): \(parts.joined(separator: ", "))"
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if stagedPaths.isEmpty {
            updateBottomTokenCount()
        }
    }

    func toggleStagedRow(_ row: Int) {
        guard row >= 0 && row < filtered.count else { return }
        let item = filtered[row]
        let paths = Set(item.relPaths)

        if stagedPaths.isSuperset(of: paths) {
            stagedPaths.subtract(paths)
        } else {
            stagedPaths.formUnion(paths)
        }
        updateBottomTokenCount()
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return filtered.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = filtered[row]
        let cell = NSStackView(frame: NSRect(x: 0, y: 0, width: 750, height: 42))
        cell.orientation = .horizontal
        cell.spacing = 12
        cell.alignment = .centerY
        cell.edgeInsets = NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 10)

        let isStaged = stagedPaths.isSuperset(of: Set(item.relPaths))
        let chk = NSButton(checkboxWithTitle: "", target: self, action: #selector(onCheckboxClicked(_:)))
        chk.tag = row
        chk.state = isStaged ? .on : .off
        cell.addArrangedSubview(chk)

        let iconView = NSImageView(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        switch item.kind {
        case .directory:
            if #available(macOS 11.0, *) {
                iconView.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "folder")
                iconView.contentTintColor = NSColor.systemOrange
            } else {
                iconView.image = NSImage(named: NSImage.folderName)
            }
        case .tag:
            if #available(macOS 11.0, *) {
                iconView.image = NSImage(systemSymbolName: "tag.fill", accessibilityDescription: "tag")
                iconView.contentTintColor = NSColor.systemPurple
            } else {
                iconView.image = NSImage(named: NSImage.multipleDocumentsName)
            }
        case .file:
            let dottedExt = "." + item.ext.lowercased()
            if imageExts.contains(dottedExt), #available(macOS 11.0, *) {
                iconView.image = NSImage(systemSymbolName: "photo.fill", accessibilityDescription: "photo")
                iconView.contentTintColor = NSColor.systemTeal
            } else if pdfExts.contains(dottedExt), #available(macOS 11.0, *) {
                iconView.image = NSImage(systemSymbolName: "doc.richtext.fill", accessibilityDescription: "pdf")
                iconView.contentTintColor = NSColor.systemRed
            } else if #available(macOS 12.0, *), let utType = UTType(filenameExtension: item.ext) {
                iconView.image = NSWorkspace.shared.icon(for: utType)
            } else {
                iconView.image = NSImage(named: NSImage.multipleDocumentsName)
            }
        }
        cell.addArrangedSubview(iconView)

        let badgeLabel: String
        let badgeColor: NSColor
        switch item.kind {
        case .directory:
            badgeLabel = " DIR "
            badgeColor = NSColor.systemOrange
        case .tag:
            badgeLabel = " TAG "
            badgeColor = NSColor.systemPurple
        case .file:
            let dottedExt = "." + item.ext.lowercased()
            if imageExts.contains(dottedExt) {
                badgeLabel = " IMG "
                badgeColor = NSColor.systemTeal
            } else if pdfExts.contains(dottedExt) {
                badgeLabel = " PDF "
                badgeColor = NSColor.systemRed
            } else {
                badgeLabel = " FILE "
                badgeColor = NSColor.systemBlue
            }
        }

        let badge = NSTextField(labelWithString: badgeLabel)
        badge.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        badge.textColor = badgeColor
        cell.addArrangedSubview(badge)

        let title = NSTextField(labelWithString: item.label)
        title.font = NSFont.systemFont(ofSize: 14, weight: item.kind == .directory ? .semibold : .regular)
        title.cell?.lineBreakMode = .byTruncatingMiddle
        cell.addArrangedSubview(title)

        return cell
    }

    @objc func onCheckboxClicked(_ sender: NSButton) {
        toggleStagedRow(sender.tag)
    }

    @objc func onDoubleClicked() {
        let row = tableView.selectedRow
        if row >= 0 && row < filtered.count {
            let item = filtered[row]
            if item.kind == .directory {
                drillDownIntoFolder(item.label)
            } else {
                copyCommandTriggered()
            }
        }
    }

    @objc func copyCommandTriggered() {
        var toCopy: [String] = []

        if !stagedPaths.isEmpty {
            toCopy = Array(stagedPaths)
        } else {
            let row = tableView.selectedRow
            if row >= 0 && row < filtered.count {
                toCopy = filtered[row].relPaths
            } else {
                toCopy = Array(Set(filtered.flatMap { $0.relPaths }))
            }
        }

        guard !toCopy.isEmpty else { return }

        stagedPaths.removeAll()
        onSelected?(toCopy)
        hidePanel()
    }
}

// MARK: - 11B. Native Spotlight Skill Picker (Cmd+Shift+S)

struct SkillPickerEntry {
    enum EntryKind: Int { case folder = 0, skill = 1, tag = 2 }
    let kind: EntryKind
    let label: String
    let skillPaths: [String]
    let subtitle: String
}

final class DumpSkillsController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var window: DumpSrcPanel!
    var searchField: NSTextField!
    var stagedBadge: NSTextField!
    var tableView: NSTableView!
    var allEntries: [SkillPickerEntry] = []
    var filtered: [SkillPickerEntry] = []
    var stagedSkillPaths = Set<String>()
    var onCopied: ((Int, Int) -> Void)?
    var onDismiss: (() -> Void)?
    private var keyMonitor: Any?

    override init() {
        super.init()
        setupUI()
        rebuildEntries()
    }

    deinit {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
    }

    private func setupUI() {
        let panel = DumpSrcPanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 520),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.delegate = self
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.center()

        let glass = NSVisualEffectView(frame: panel.contentView!.bounds)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 20
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]

        let rootStack = NSStackView(frame: glass.bounds)
        rootStack.orientation = .vertical
        rootStack.spacing = 14
        rootStack.edgeInsets = NSEdgeInsets(top: 44, left: 26, bottom: 20, right: 26)
        rootStack.autoresizingMask = [.width, .height]

        let searchBox = NSBox()
        searchBox.boxType = .custom
        searchBox.cornerRadius = 12
        searchBox.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.5)
        searchBox.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        searchBox.borderWidth = 1
        searchBox.wantsLayer = true

        let sStack = NSStackView()
        sStack.orientation = .horizontal
        sStack.spacing = 12
        sStack.alignment = .centerY
        sStack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

        if let ico = makeSymbol("sparkles", pointSize: 16, weight: .medium, color: .systemPurple) {
            sStack.addArrangedSubview(NSImageView(image: ico))
        }

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 18, weight: .regular)
        searchField.placeholderString = L10n.t(
            "Search skills, folders, or #tags… (↑/↓ · ⏎ open · Space stage · ⌘⏎ copy)",
            "Rechercher compétences, dossiers ou #tags… (↑/↓ · ⏎ ouvrir · Espace · ⌘⏎ copier)"
        )
        searchField.delegate = self
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sStack.addArrangedSubview(searchField)

        searchBox.contentView = sStack
        rootStack.addArrangedSubview(searchBox)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 728, height: 340))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autoresizingMask = [.width, .height]

        tableView = NSTableView(frame: scroll.bounds)
        tableView.headerView = nil
        tableView.rowHeight = 46
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.delegate = self
        tableView.dataSource = self
        tableView.target = self
        tableView.doubleAction = #selector(onDoubleClicked)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("skillMain"))
        col.width = 710
        tableView.addTableColumn(col)
        scroll.documentView = tableView
        rootStack.addArrangedSubview(scroll)

        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 12
        bottomRow.alignment = .centerY

        stagedBadge = NSTextField(labelWithString: "")
        stagedBadge.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
        bottomRow.addArrangedSubview(stagedBadge)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bottomRow.addArrangedSubview(spacer)

        let mgrBtn = NSButton(title: L10n.t("Copy Manager", "Copier Manager"), target: self, action: #selector(copyManagerTriggered))
        mgrBtn.bezelStyle = .rounded
        bottomRow.addArrangedSubview(mgrBtn)

        let copyBtn = NSButton(title: L10n.t("Copy Skills (⌘⏎)", "Copier (⌘⏎)"), target: self, action: #selector(copyCommandTriggered))
        copyBtn.bezelStyle = .rounded
        bottomRow.addArrangedSubview(copyBtn)

        rootStack.addArrangedSubview(bottomRow)
        glass.addSubview(rootStack)
        panel.contentView = glass
        self.window = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.window.isVisible else { return event }

            if event.keyCode == 53 ||
               (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "w") {
                self.hidePanel()
                return nil
            }
            if event.keyCode == 125 {
                let maxRow = self.filtered.count - 1
                if maxRow >= 0 {
                    let next = min(maxRow, max(0, self.tableView.selectedRow + 1))
                    self.tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(next)
                    self.updateBottomTokenCount()
                }
                return nil
            }
            if event.keyCode == 126 {
                let maxRow = self.filtered.count - 1
                if maxRow >= 0 {
                    let prev = max(0, self.tableView.selectedRow - 1)
                    self.tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(prev)
                    self.updateBottomTokenCount()
                }
                return nil
            }
            if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "r" {
                self.rebuildEntries()
                self.updateFilter(query: self.searchField.stringValue)
                return nil
            }
            if (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "c") ||
               (event.modifierFlags.contains(.command) && event.keyCode == 36) {
                self.copyCommandTriggered()
                return nil
            }
            if event.keyCode == 36 && !event.modifierFlags.contains(.command) {
                let row = self.tableView.selectedRow
                if row >= 0 && row < self.filtered.count {
                    let item = self.filtered[row]
                    if item.kind == .folder {
                        self.searchField.stringValue = item.label
                        self.updateFilter(query: item.label)
                        return nil
                    } else {
                        self.copyCommandTriggered()
                        return nil
                    }
                }
            }
            if event.keyCode == 49 {
                let row = self.tableView.selectedRow
                if row >= 0 && row < self.filtered.count {
                    self.toggleStagedRow(row)
                    return nil
                }
            }
            return event
        }
    }

    func rebuildEntries() {
        SkillStore.shared.reload(notify: false)
        let skills = SkillStore.shared.skills
        var entries: [SkillPickerEntry] = []

        let byFolder = Dictionary(grouping: skills, by: { $0.folder })
        for folder in byFolder.keys.sorted() {
            let paths = (byFolder[folder] ?? []).map { $0.relPath }.sorted()
            entries.append(SkillPickerEntry(
                kind: .folder,
                label: "\(folder)/",
                skillPaths: paths,
                subtitle: L10n.t("\(paths.count) skill(s)", "\(paths.count) compétence(s)")
            ))
        }

        for s in skills {
            let stateWord = s.isActive ? "ACTIVE" : "OFF"
            entries.append(SkillPickerEntry(
                kind: .skill,
                label: s.relPath,
                skillPaths: [s.relPath],
                subtitle: "[\(stateWord)] \(s.name) - \(s.description)"
            ))
        }

        var tagMap: [String: Set<String>] = [:]
        for s in skills {
            for t in s.tags {
                tagMap[t.lowercased(), default: []].insert(s.relPath)
            }
        }
        for tag in tagMap.keys.sorted() {
            let paths = Array(tagMap[tag] ?? []).sorted()
            entries.append(SkillPickerEntry(
                kind: .tag,
                label: "#\(tag)",
                skillPaths: paths,
                subtitle: L10n.t("\(paths.count) tagged skill(s)", "\(paths.count) compétence(s)")
            ))
        }
        self.allEntries = entries
    }

    func show(onCopied: @escaping (Int, Int) -> Void, onDismiss: (() -> Void)? = nil) {
        self.onCopied = onCopied
        self.onDismiss = onDismiss
        rebuildEntries()
        updateFilter(query: searchField.stringValue)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(searchField)
    }

    func hidePanel() {
        window.orderOut(nil)
        onDismiss?()
    }

    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }

    func controlTextDidChange(_ obj: Notification) {
        updateFilter(query: searchField.stringValue)
    }

    func updateFilter(query: String) {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty {
            filtered = allEntries
        } else {
            let tokens = q.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            filtered = allEntries.filter { entry in
                let hay = "\(entry.label) \(entry.subtitle)".lowercased()
                return tokens.allSatisfy { tok in
                    let clean = tok.replacingOccurrences(of: "^[#@]+", with: "", options: .regularExpression)
                    return hay.contains(tok) || hay.contains(clean)
                }
            }
        }
        tableView.reloadData()
        if !filtered.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        updateBottomTokenCount()
    }

    private func updateBottomTokenCount() {
        var paths = Set<String>()
        if !stagedSkillPaths.isEmpty {
            paths = stagedSkillPaths
        } else {
            let row = tableView.selectedRow
            if row >= 0 && row < filtered.count {
                paths.formUnion(filtered[row].skillPaths)
            }
        }
        let byPath = Dictionary(uniqueKeysWithValues: SkillStore.shared.skills.map { ($0.relPath, $0) })
        let totalChars = paths.reduce(0) { $0 + (byPath[$1]?.rawContent.count ?? 0) }
        let tok = max(0, totalChars / 4)
        stagedBadge.stringValue = "\(stagedSkillPaths.isEmpty ? L10n.t("Selected", "Sélection") : L10n.t("Staged", "Prêts")): \(paths.count) · ~\(formatTokenCount(tok)) tokens"
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if stagedSkillPaths.isEmpty {
            updateBottomTokenCount()
        }
    }

    private func toggleStagedRow(_ row: Int) {
        guard row >= 0 && row < filtered.count else { return }
        let paths = Set(filtered[row].skillPaths)
        if stagedSkillPaths.isSuperset(of: paths) {
            stagedSkillPaths.subtract(paths)
        } else {
            stagedSkillPaths.formUnion(paths)
        }
        updateBottomTokenCount()
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return filtered.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = filtered[row]
        let cell = NSStackView(frame: NSRect(x: 0, y: 0, width: 710, height: 44))
        cell.orientation = .horizontal
        cell.spacing = 10
        cell.alignment = .centerY
        cell.edgeInsets = NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 10)

        let isStaged = !entry.skillPaths.isEmpty && stagedSkillPaths.isSuperset(of: Set(entry.skillPaths))
        let chk = NSButton(checkboxWithTitle: "", target: self, action: #selector(onCheckboxClicked(_:)))
        chk.tag = row
        chk.state = isStaged ? .on : .off
        cell.addArrangedSubview(chk)

        let (sym, color, badgeText): (String, NSColor, String) = {
            switch entry.kind {
            case .folder: return ("folder.fill", .systemOrange, " DIR ")
            case .tag:    return ("tag.fill", .systemPurple, " TAG ")
            case .skill:  return ("sparkles", .systemBlue, " SKILL ")
            }
        }()

        if let img = makeSymbol(sym, pointSize: 15, weight: .medium, color: color) {
            cell.addArrangedSubview(NSImageView(image: img))
        }

        let badge = NSTextField(labelWithString: badgeText)
        badge.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        badge.textColor = color
        cell.addArrangedSubview(badge)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        let title = NSTextField(labelWithString: entry.label)
        title.font = NSFont.systemFont(ofSize: 13.5, weight: entry.kind == .folder ? .semibold : .regular)
        title.lineBreakMode = .byTruncatingMiddle
        let sub = NSTextField(labelWithString: entry.subtitle)
        sub.font = NSFont.systemFont(ofSize: 11)
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(sub)
        cell.addArrangedSubview(stack)

        return cell
    }

    @objc func onCheckboxClicked(_ sender: NSButton) {
        toggleStagedRow(sender.tag)
    }

    @objc func onDoubleClicked() {
        let row = tableView.selectedRow
        guard row >= 0 && row < filtered.count else { return }
        if filtered[row].kind == .folder {
            searchField.stringValue = filtered[row].label
            updateFilter(query: filtered[row].label)
        } else {
            copyCommandTriggered()
        }
    }

    @objc func copyManagerTriggered() {
        let prompt = SkillStore.shared.buildManagerPrompt()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(prompt, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        onCopied?(1, max(1, prompt.count / 4))
        hidePanel()
    }

    @objc func copyCommandTriggered() {
        var toCopy: [String] = []
        if !stagedSkillPaths.isEmpty {
            toCopy = Array(stagedSkillPaths).sorted()
        } else {
            let row = tableView.selectedRow
            if row >= 0 && row < filtered.count {
                toCopy = filtered[row].skillPaths
            }
        }
        guard !toCopy.isEmpty else { return }

        let byPath = Dictionary(uniqueKeysWithValues: SkillStore.shared.skills.map { ($0.relPath, $0) })
        let items = toCopy.compactMap { byPath[$0] }
        guard !items.isEmpty else { return }

        let payload: String
        if items.count == 1, let s = items.first {
            payload = """
            # SKILL: \(s.relPath) (\(s.name))
            Source: dump-src

            ```markdown
            \(s.rawContent.trimmingCharacters(in: .newlines))
            ```
            """
        } else {
            var chunks: [String] = ["# SKILLS DUMP (\(items.count) skills)", "Source: dump-src", ""]
            for s in items {
                chunks.append("======================================================================")
                chunks.append("SKILL: \(s.relPath) (\(s.name))")
                chunks.append("======================================================================")
                chunks.append(s.rawContent.trimmingCharacters(in: .newlines))
                chunks.append("")
            }
            payload = chunks.joined(separator: "\n")
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(payload, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))

        let tokens = max(1, payload.count / 4)
        stagedSkillPaths.removeAll()
        onCopied?(items.count, tokens)
        hidePanel()
    }
}

// MARK: - 11C. Native Spotlight Plan Picker (Cmd+Shift+P)

final class DumpPlansController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var window: DumpSrcPanel!
    var searchField: NSTextField!
    var stagedBadge: NSTextField!
    var tableView: NSTableView!
    var root: URL?
    var allPlans: [ProjectPlan] = []
    var filtered: [ProjectPlan] = []
    var stagedPlanIds = Set<String>()
    var onCopied: (([ProjectPlan], Int) -> Void)?
    var onDismiss: (() -> Void)?
    private var keyMonitor: Any?

    override init() {
        super.init()
        setupUI()
    }

    deinit {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
    }

    private func setupUI() {
        let panel = DumpSrcPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.delegate = self
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.center()

        let glass = NSVisualEffectView(frame: panel.contentView!.bounds)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 20
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]

        let rootStack = NSStackView(frame: glass.bounds)
        rootStack.orientation = .vertical
        rootStack.spacing = 14
        rootStack.edgeInsets = NSEdgeInsets(top: 44, left: 26, bottom: 20, right: 26)
        rootStack.autoresizingMask = [.width, .height]

        let searchBox = NSBox()
        searchBox.boxType = .custom
        searchBox.cornerRadius = 12
        searchBox.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.5)
        searchBox.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        searchBox.borderWidth = 1
        searchBox.wantsLayer = true

        let sStack = NSStackView()
        sStack.orientation = .horizontal
        sStack.spacing = 12
        sStack.alignment = .centerY
        sStack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

        if let ico = makeSymbol("doc.text.fill", pointSize: 16, weight: .medium, color: .systemBlue) {
            sStack.addArrangedSubview(NSImageView(image: ico))
        }

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 18, weight: .regular)
        searchField.placeholderString = L10n.t(
            "Search plans to share with AI… (↑/↓ · Space stage · ⌘⏎ / ⏎ copy)",
            "Rechercher des plans pour l'IA… (↑/↓ · Espace · ⌘⏎ / ⏎ copier)"
        )
        searchField.delegate = self
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sStack.addArrangedSubview(searchField)

        searchBox.contentView = sStack
        rootStack.addArrangedSubview(searchBox)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 708, height: 300))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autoresizingMask = [.width, .height]

        tableView = NSTableView(frame: scroll.bounds)
        tableView.headerView = nil
        tableView.rowHeight = 48
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.delegate = self
        tableView.dataSource = self
        tableView.target = self
        tableView.doubleAction = #selector(copyCommandTriggered)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("planMain"))
        col.width = 690
        tableView.addTableColumn(col)
        scroll.documentView = tableView
        rootStack.addArrangedSubview(scroll)

        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 12
        bottomRow.alignment = .centerY

        stagedBadge = NSTextField(labelWithString: "")
        stagedBadge.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
        bottomRow.addArrangedSubview(stagedBadge)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bottomRow.addArrangedSubview(spacer)

        let copyBtn = NSButton(title: L10n.t("Copy Plans for AI (⌘⏎)", "Copier pour l'IA (⌘⏎)"), target: self, action: #selector(copyCommandTriggered))
        copyBtn.bezelStyle = .rounded
        bottomRow.addArrangedSubview(copyBtn)

        rootStack.addArrangedSubview(bottomRow)
        glass.addSubview(rootStack)
        panel.contentView = glass
        self.window = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.window.isVisible else { return event }

            if event.keyCode == 53 ||
               (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "w") {
                self.hidePanel()
                return nil
            }
            if event.keyCode == 125 {
                let maxRow = self.filtered.count - 1
                if maxRow >= 0 {
                    let next = min(maxRow, max(0, self.tableView.selectedRow + 1))
                    self.tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(next)
                    self.updateBottomTokenCount()
                }
                return nil
            }
            if event.keyCode == 126 {
                let maxRow = self.filtered.count - 1
                if maxRow >= 0 {
                    let prev = max(0, self.tableView.selectedRow - 1)
                    self.tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(prev)
                    self.updateBottomTokenCount()
                }
                return nil
            }
            if (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "c") ||
               event.keyCode == 36 {
                self.copyCommandTriggered()
                return nil
            }
            if event.keyCode == 49 {
                let row = self.tableView.selectedRow
                if row >= 0 && row < self.filtered.count {
                    self.toggleStagedRow(row)
                    return nil
                }
            }
            return event
        }
    }

    func show(root: URL, onCopied: @escaping ([ProjectPlan], Int) -> Void, onDismiss: (() -> Void)? = nil) {
        self.root = root
        self.onCopied = onCopied
        self.onDismiss = onDismiss
        self.allPlans = PlanStore.shared.plans(for: root.path)
        updateFilter(query: searchField.stringValue)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(searchField)
    }

    func hidePanel() {
        window.orderOut(nil)
        onDismiss?()
    }

    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }

    func controlTextDidChange(_ obj: Notification) {
        updateFilter(query: searchField.stringValue)
    }

    func updateFilter(query: String) {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty {
            filtered = allPlans
        } else {
            let tokens = q.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            filtered = allPlans.filter { p in
                let hay = "\(p.title) \(p.authorAI) \(p.content)".lowercased()
                return tokens.allSatisfy { hay.contains($0) }
            }
        }
        tableView.reloadData()
        if !filtered.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        updateBottomTokenCount()
    }

    private func selectedPlans() -> [ProjectPlan] {
        if !stagedPlanIds.isEmpty {
            return allPlans.filter { stagedPlanIds.contains($0.id) }
        }
        let row = tableView.selectedRow
        if row >= 0 && row < filtered.count {
            return [filtered[row]]
        }
        return []
    }

    private func updateBottomTokenCount() {
        let sel = selectedPlans()
        let chars = sel.reduce(0) { $0 + $1.title.count + $1.content.count }
        let tok = sel.isEmpty ? 0 : max(1, chars / 4)
        let prefix = stagedPlanIds.isEmpty ? L10n.t("Selected", "Sélection") : L10n.t("Staged", "Prêts")
        stagedBadge.stringValue = "\(prefix): \(sel.count) · ~\(formatTokenCount(tok)) tokens"
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if stagedPlanIds.isEmpty {
            updateBottomTokenCount()
        }
    }

    private func toggleStagedRow(_ row: Int) {
        guard row >= 0 && row < filtered.count else { return }
        let id = filtered[row].id
        if stagedPlanIds.contains(id) {
            stagedPlanIds.remove(id)
        } else {
            stagedPlanIds.insert(id)
        }
        updateBottomTokenCount()
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return filtered.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let plan = filtered[row]
        let cell = NSStackView(frame: NSRect(x: 0, y: 0, width: 690, height: 46))
        cell.orientation = .horizontal
        cell.spacing = 10
        cell.alignment = .centerY
        cell.edgeInsets = NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 10)

        let chk = NSButton(checkboxWithTitle: "", target: self, action: #selector(onCheckboxClicked(_:)))
        chk.tag = row
        chk.state = stagedPlanIds.contains(plan.id) ? .on : .off
        cell.addArrangedSubview(chk)

        if let img = makeSymbol("doc.text.fill", pointSize: 15, weight: .medium, color: .systemBlue) {
            cell.addArrangedSubview(NSImageView(image: img))
        }

        let badge = NSTextField(labelWithString: " PLAN ")
        badge.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        badge.textColor = .systemBlue
        cell.addArrangedSubview(badge)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1

        let title = NSTextField(labelWithString: plan.title.isEmpty ? "Untitled Plan" : plan.title)
        title.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle

        let firstLine = plan.content
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#*-> ")) }
            .first { !$0.isEmpty } ?? ""
        let author = plan.authorAI.isEmpty ? "AI" : plan.authorAI
        let subText = "\(author) · \(relativeTimeString(from: plan.updatedAt))" + (firstLine.isEmpty ? "" : " · \(firstLine)")
        let sub = NSTextField(labelWithString: subText)
        sub.font = NSFont.systemFont(ofSize: 11)
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingTail

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(sub)
        cell.addArrangedSubview(stack)

        return cell
    }

    @objc func onCheckboxClicked(_ sender: NSButton) {
        toggleStagedRow(sender.tag)
    }

    @objc func copyCommandTriggered() {
        let chosen = selectedPlans()
        guard !chosen.isEmpty else { return }

        let payload = PlanStore.shared.exportPlansBundleForAI(chosen)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(payload, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))

        let tokens = max(1, payload.count / 4)
        stagedPlanIds.removeAll()
        onCopied?(chosen, tokens)
        hidePanel()
    }
}

// MARK: - 12. Sources Window Manager (Apple Settings Style)

final class SourcesWindowManager: NSObject {
    static let shared = SourcesWindowManager()
    private var window: NSWindow?
    private var store: ClipboardSourceStore?

    func show(store: ClipboardSourceStore) {
        self.store = store
        store.load()
        let items = store.sortedSources()

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: min(580, max(280, items.count * 56 + 160))),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "Clipboard Sources"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.backgroundColor = .clear
        w.center()

        let glass = NSVisualEffectView(frame: w.contentView!.bounds)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 18
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]

        let container = NSStackView(frame: glass.bounds)
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 16
        container.edgeInsets = NSEdgeInsets(top: 42, left: 26, bottom: 22, right: 26)
        container.autoresizingMask = [.width, .height]

        let headerLabel = NSTextField(labelWithString: "Clipboard Sources")
        headerLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        container.addArrangedSubview(headerLabel)

        let subLabel = NSTextField(labelWithString: "Manage applications authorized to route clipboard actions.")
        subLabel.font = NSFont.systemFont(ofSize: 12)
        subLabel.textColor = NSColor.secondaryLabelColor
        container.addArrangedSubview(subLabel)

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 408, height: 320))
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = 12
        scrollView.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.4).cgColor
        scrollView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.3).cgColor
        scrollView.layer?.borderWidth = 1
        scrollView.autoresizingMask = [.width, .height]

        let listStack = NSStackView(frame: NSRect(x: 0, y: 0, width: 388, height: max(80, items.count * 52)))
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 0

        for (idx, item) in items.enumerated() {
            let name = item.0
            let enabled = (item.1["enabled"] as? Bool) ?? true
            let count = (item.1["count"] as? Int) ?? 0

            let row = NSStackView(frame: NSRect(x: 0, y: 0, width: 388, height: 50))
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)

            let iconView = NSImageView(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
            if #available(macOS 12.0, *) {
                iconView.image = NSWorkspace.shared.icon(for: .application)
            } else {
                iconView.image = NSImage(named: NSImage.multipleDocumentsName)
            }
            row.addArrangedSubview(iconView)

            let labelStack = NSStackView()
            labelStack.orientation = .vertical
            labelStack.alignment = .leading
            labelStack.spacing = 2

            let nameLbl = NSTextField(labelWithString: name)
            nameLbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            labelStack.addArrangedSubview(nameLbl)

            let countLbl = NSTextField(labelWithString: "\(count) actions captured")
            countLbl.font = NSFont.systemFont(ofSize: 11)
            countLbl.textColor = NSColor.secondaryLabelColor
            labelStack.addArrangedSubview(countLbl)
            row.addArrangedSubview(labelStack)

            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(spacer)

            let sw = NSSwitch()
            sw.state = enabled ? .on : .off
            sw.identifier = NSUserInterfaceItemIdentifier(name)
            sw.target = self
            sw.action = #selector(toggleSwitch(_:))
            row.addArrangedSubview(sw)

            listStack.addArrangedSubview(row)

            if idx < items.count - 1 {
                let sep = NSBox()
                sep.boxType = .separator
                listStack.addArrangedSubview(sep)
            }
        }

        scrollView.documentView = listStack
        container.addArrangedSubview(scrollView)

        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 10

        let enableAllBtn = NSButton(title: "Enable All", target: self, action: #selector(enableAll))
        let disableAllBtn = NSButton(title: "Disable All", target: self, action: #selector(disableAll))

        let spacerBottom = NSView()
        spacerBottom.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let doneBtn = NSButton(title: "Done", target: self, action: #selector(closeWindow))
        doneBtn.bezelStyle = .rounded
        doneBtn.keyEquivalent = "\r"

        bottomRow.addArrangedSubview(enableAllBtn)
        bottomRow.addArrangedSubview(disableAllBtn)
        bottomRow.addArrangedSubview(spacerBottom)
        bottomRow.addArrangedSubview(doneBtn)
        container.addArrangedSubview(bottomRow)

        glass.addSubview(container)
        w.contentView = glass
        self.window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func toggleSwitch(_ sender: NSSwitch) {
        guard let name = sender.identifier?.rawValue, let st = store else { return }
        st.setEnabled(name, sender.state == .on)
    }

    @objc func enableAll() {
        guard let st = store else { return }
        for item in st.sources { st.setEnabled(item.key, true) }
        show(store: st)
    }

    @objc func disableAll() {
        guard let st = store else { return }
        for item in st.sources { st.setEnabled(item.key, false) }
        show(store: st)
    }

    @objc func closeWindow() {
        window?.close()
    }
}

// MARK: - 12B. Settings Window Manager (Command Security, Allowlist & Terminal)

final class SettingsWindowManager: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = SettingsWindowManager()

    private var window: NSWindow?
    private var securityPopup: NSPopUpButton!
    private var copyModePopup: NSPopUpButton!
    private var terminalPopup: NSPopUpButton!
    private var timeoutPopup: NSPopUpButton!
    private var prefixField: NSTextField!
    private var prefixTable: NSTableView!

    private let securityModes: [CommandSecurityMode] = [.prompt, .allowlist, .auto]
    private let copyModes: [CommandCopyMode] = [.standalone, .explicit, .always]
    private let terminalChoices: [TerminalAppChoice] = [.auto, .terminal, .ghostty, .iterm, .warp]
    private let timeoutChoices: [Double] = [15, 30, 60, 120]

    func show() {
        if window == nil {
            setupWindow()
            NotificationCenter.default.addObserver(self, selector: #selector(syncUI), name: .routerSettingsDidChange, object: nil)
        }
        syncUI()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupWindow() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 540),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.title = "Router Settings"
        w.minSize = NSSize(width: 480, height: 460)
        w.isReleasedWhenClosed = false
        w.center()

        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)

        let titleLbl = NSTextField(labelWithString: "Command & Terminal Execution")
        titleLbl.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        root.addArrangedSubview(titleLbl)

        func makeRow(label: String, control: NSView) -> NSStackView {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 10
            let lbl = NSTextField(labelWithString: label)
            lbl.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            lbl.alignment = .right
            lbl.widthAnchor.constraint(equalToConstant: 155).isActive = true
            row.addArrangedSubview(lbl)
            row.addArrangedSubview(control)
            return row
        }

        securityPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for m in securityModes { securityPopup.addItem(withTitle: m.displayTitle) }
        securityPopup.target = self
        securityPopup.action = #selector(onSecurityChanged)
        root.addArrangedSubview(makeRow(label: "Security Policy:", control: securityPopup))

        copyModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for c in copyModes { copyModePopup.addItem(withTitle: c.displayTitle) }
        copyModePopup.target = self
        copyModePopup.action = #selector(onCopyModeChanged)
        root.addArrangedSubview(makeRow(label: "Clipboard Output:", control: copyModePopup))

        terminalPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for t in terminalChoices { terminalPopup.addItem(withTitle: t.displayTitle) }
        terminalPopup.target = self
        terminalPopup.action = #selector(onTerminalChanged)
        root.addArrangedSubview(makeRow(label: "Terminal App:", control: terminalPopup))

        timeoutPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for sec in timeoutChoices { timeoutPopup.addItem(withTitle: "\(Int(sec)) seconds") }
        timeoutPopup.target = self
        timeoutPopup.action = #selector(onTimeoutChanged)
        root.addArrangedSubview(makeRow(label: "Command Timeout:", control: timeoutPopup))

        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        root.addArrangedSubview(sep)
        sep.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        let allowTitle = NSTextField(labelWithString: "Allowed Command Prefixes (Bypass Prompt)")
        allowTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        root.addArrangedSubview(allowTitle)

        let allowHint = NSTextField(labelWithString: "Examples: swiftc, swift test, npm test, pytest. Chained commands require all segments to match.")
        allowHint.font = NSFont.systemFont(ofSize: 11)
        allowHint.textColor = .secondaryLabelColor
        allowHint.lineBreakMode = .byWordWrapping
        root.addArrangedSubview(allowHint)

        let addRow = NSStackView()
        addRow.orientation = .horizontal
        addRow.spacing = 8

        prefixField = NSTextField()
        prefixField.placeholderString = "Add prefix (e.g. swift test)"
        prefixField.widthAnchor.constraint(greaterThanOrEqualToConstant: 320).isActive = true
        addRow.addArrangedSubview(prefixField)

        let addBtn = NSButton(title: "Add", target: self, action: #selector(onAddPrefix))
        addBtn.bezelStyle = .rounded
        addBtn.keyEquivalent = "\r"
        addRow.addArrangedSubview(addBtn)

        let removeBtn = NSButton(title: "Remove", target: self, action: #selector(onRemovePrefix))
        removeBtn.bezelStyle = .rounded
        addRow.addArrangedSubview(removeBtn)

        root.addArrangedSubview(addRow)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        prefixTable = NSTableView()
        prefixTable.headerView = nil
        prefixTable.usesAlternatingRowBackgroundColors = true
        prefixTable.rowHeight = 24
        prefixTable.dataSource = self
        prefixTable.delegate = self

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("prefix"))
        col.width = 460
        prefixTable.addTableColumn(col)
        scroll.documentView = prefixTable

        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true

        let footer = NSStackView()
        footer.orientation = .horizontal
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let doneBtn = NSButton(title: "Done", target: self, action: #selector(closeWindow))
        doneBtn.bezelStyle = .rounded
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(doneBtn)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        let container = NSView(frame: w.contentView!.bounds)
        container.autoresizingMask = [.width, .height]
        container.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: container.topAnchor),
            root.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        w.contentView = container
        self.window = w
    }

    @objc func syncUI() {
        let s = CommandSettingsStore.shared.settings
        if let idx = securityModes.firstIndex(of: s.commandSecurityMode) {
            securityPopup.selectItem(at: idx)
        }
        if let idx = copyModes.firstIndex(of: s.commandCopyMode) {
            copyModePopup.selectItem(at: idx)
        }
        if let idx = terminalChoices.firstIndex(of: s.terminalApp) {
            terminalPopup.selectItem(at: idx)
        }
        if let idx = timeoutChoices.firstIndex(of: s.commandTimeoutSeconds) {
            timeoutPopup.selectItem(at: idx)
        }
        prefixTable?.reloadData()
    }

    @objc private func onSecurityChanged() {
        let idx = securityPopup.indexOfSelectedItem
        guard idx >= 0 && idx < securityModes.count else { return }
        CommandSettingsStore.shared.update { $0.commandSecurityMode = securityModes[idx] }
    }

    @objc private func onCopyModeChanged() {
        let idx = copyModePopup.indexOfSelectedItem
        guard idx >= 0 && idx < copyModes.count else { return }
        CommandSettingsStore.shared.update { $0.commandCopyMode = copyModes[idx] }
    }

    @objc private func onTerminalChanged() {
        let idx = terminalPopup.indexOfSelectedItem
        guard idx >= 0 && idx < terminalChoices.count else { return }
        CommandSettingsStore.shared.update { $0.terminalApp = terminalChoices[idx] }
    }

    @objc private func onTimeoutChanged() {
        let idx = timeoutPopup.indexOfSelectedItem
        guard idx >= 0 && idx < timeoutChoices.count else { return }
        CommandSettingsStore.shared.update { $0.commandTimeoutSeconds = timeoutChoices[idx] }
    }

    @objc private func onAddPrefix() {
        let val = prefixField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !val.isEmpty else { return }
        CommandSettingsStore.shared.addAllowedPrefix(val)
        prefixField.stringValue = ""
    }

    @objc private func onRemovePrefix() {
        let row = prefixTable.selectedRow
        guard row >= 0 else { return }
        CommandSettingsStore.shared.removeAllowedPrefix(at: row)
    }

    @objc private func closeWindow() {
        window?.close()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return CommandSettingsStore.shared.settings.allowedCommandPrefixes.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let list = CommandSettingsStore.shared.settings.allowedCommandPrefixes
        guard row >= 0 && row < list.count else { return nil }
        let cell = NSTableCellView()
        let lbl = NSTextField(labelWithString: list[row])
        lbl.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(lbl)
        NSLayoutConstraint.activate([
            lbl.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            lbl.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            lbl.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}

// MARK: - 13. Native Apple-Style Glass App Window (Projects, Activity, Trusted Apps, Settings)

final class SidebarNavButton: NSView {
    private let bgBox = NSBox()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")

    var isSelected: Bool = false { didSet { updateAppearance() } }
    var onSelect: (() -> Void)?

    init(title: String, symbol: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        heightAnchor.constraint(equalToConstant: 36).isActive = true

        bgBox.boxType = .custom
        bgBox.cornerRadius = 8
        bgBox.borderWidth = 0
        bgBox.contentViewMargins = .zero
        bgBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgBox)

        let row = NSStackView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.orientation = .horizontal
        row.spacing = 9
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 17).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 17).isActive = true
        iconView.image = makeSymbol(symbol, pointSize: 13.5, weight: .medium)
        row.addArrangedSubview(iconView)

        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        row.addArrangedSubview(titleLabel)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)

        badgeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        badgeLabel.textColor = .secondaryLabelColor
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeLabel.isHidden = true
        row.addArrangedSubview(badgeLabel)

        if let content = bgBox.contentView {
            content.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: content.topAnchor),
                row.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                row.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }

        NSLayoutConstraint.activate([
            bgBox.topAnchor.constraint(equalTo: topAnchor),
            bgBox.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgBox.trailingAnchor.constraint(equalTo: trailingAnchor),
            bgBox.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    func setTitle(_ title: String) {
        titleLabel.stringValue = title
    }

    func setBadge(_ text: String?) {
        if let t = text, !t.isEmpty {
            badgeLabel.stringValue = t
            badgeLabel.isHidden = false
        } else {
            badgeLabel.isHidden = true
        }
    }

    private func updateAppearance() {
        if isSelected {
            bgBox.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.18)
            titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
            titleLabel.textColor = NSColor.labelColor
            if #available(macOS 11.0, *) {
                iconView.contentTintColor = NSColor.controlAccentColor
            }
        } else {
            bgBox.fillColor = .clear
            titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.textColor = NSColor.secondaryLabelColor
            if #available(macOS 11.0, *) {
                iconView.contentTintColor = NSColor.secondaryLabelColor
            }
        }
    }

}

final class GitRailCanvasView: NSView {
    var node: GitCommitNode? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    private static let palette: [NSColor] = [
        .systemBlue, .systemPurple, .systemGreen, .systemOrange, .systemPink, .systemTeal
    ]

    private func colorForLane(_ lane: Int) -> NSColor {
        return Self.palette[abs(lane) % Self.palette.count]
    }

    private func xForLane(_ lane: Int) -> CGFloat {
        return 18.0 + CGFloat(min(lane, 9)) * 18.0
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let n = node else { return }

        let midY = bounds.height / 2.0
        let bottomY = bounds.height
        let nodeX = xForLane(n.lane)
        let nodeColor = colorForLane(n.lane)

        for l in n.passingThroughLanes {
            let x = xForLane(l)
            colorForLane(l).withAlphaComponent(0.75).setStroke()
            let p = NSBezierPath()
            p.lineWidth = 2.4
            p.move(to: NSPoint(x: x, y: 0))
            p.line(to: NSPoint(x: x, y: bottomY))
            p.stroke()
        }

        for l in n.incomingTopLanes {
            let topX = xForLane(l)
            colorForLane(l).withAlphaComponent(0.88).setStroke()
            let p = NSBezierPath()
            p.lineWidth = 2.4
            p.move(to: NSPoint(x: topX, y: 0))
            if l == n.lane {
                p.line(to: NSPoint(x: nodeX, y: midY))
            } else {
                p.curve(
                    to: NSPoint(x: nodeX, y: midY),
                    controlPoint1: NSPoint(x: topX, y: midY * 0.55),
                    controlPoint2: NSPoint(x: nodeX, y: midY * 0.45)
                )
            }
            p.stroke()
        }

        for l in n.outgoingBottomLanes {
            let botX = xForLane(l)
            let strokeColor = (l == n.lane) ? nodeColor : colorForLane(l)
            strokeColor.withAlphaComponent(0.88).setStroke()
            let p = NSBezierPath()
            p.lineWidth = 2.4
            p.move(to: NSPoint(x: nodeX, y: midY))
            if l == n.lane {
                p.line(to: NSPoint(x: botX, y: bottomY))
            } else {
                p.curve(
                    to: NSPoint(x: botX, y: bottomY),
                    controlPoint1: NSPoint(x: nodeX, y: midY + (bottomY - midY) * 0.45),
                    controlPoint2: NSPoint(x: botX, y: midY + (bottomY - midY) * 0.55)
                )
            }
            p.stroke()
        }

        if n.isHead {
            let haloR: CGFloat = 9.5
            let haloRect = NSRect(x: nodeX - haloR, y: midY - haloR, width: haloR * 2, height: haloR * 2)
            nodeColor.withAlphaComponent(0.22).setFill()
            NSBezierPath(ovalIn: haloRect).fill()
        }

        let r: CGFloat = n.isHead ? 6.2 : 4.8
        let circleRect = NSRect(x: nodeX - r, y: midY - r, width: r * 2, height: r * 2)
        let dotPath = NSBezierPath(ovalIn: circleRect)
        nodeColor.setFill()
        dotPath.fill()
        NSColor.windowBackgroundColor.setStroke()
        dotPath.lineWidth = n.isHead ? 2.2 : 1.5
        dotPath.stroke()
    }
}

final class GitGraphPageController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let view = NSView()
    weak var menuController: MenuBarController?

    private var titleLbl: NSTextField!
    private var subLbl: NSTextField!
    private var workspacePopup: NSPopUpButton!
    private var checkpointBtn: ActionButton!
    private var refreshBtn: ActionButton!
    private var branchBox: NSBox!
    private var stateBox: NSBox!
    private var branchBadgeLbl: NSTextField!
    private var statusBadgeLbl: NSTextField!
    private var commitCountLbl: NSTextField!
    private var statusBarRow: NSStackView!
    private var didSetInitialSplit = false

    private var toggleDiffBtn: ActionButton!
    private var unifiedBox: NSBox!
    private var splitView: NSSplitView!
    private var diffPaneView: NSView!
    private var gitTable: NSTableView!
    private var diffHeaderLbl: NSTextField!
    private var copyDiffBtn: ActionButton!
    private var diffTextView: NSTextView!
    private var isDiffVisible = true

    private var emptyCard: NSBox!
    private var emptyTitleLbl: NSTextField!
    private var emptySubLbl: NSTextField!
    private var initGitBtn: ActionButton!

    private var snapshot = GitGraphSnapshot(isGitRepo: false, currentBranch: "", dirtyCount: 0, commits: [])
    private var selectedCommit: GitCommitNode?
    private var currentDiffText: String = ""

    init(menuController: MenuBarController?) {
        self.menuController = menuController
        super.init()
        setupUI()
    }

    private func setupUI() {
        let headerRow = NSStackView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 10
        headerRow.setContentHuggingPriority(.required, for: .vertical)
        headerRow.setContentCompressionResistancePriority(.required, for: .vertical)
        headerRow.heightAnchor.constraint(equalToConstant: 46).isActive = true

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        titleLbl = NSTextField(labelWithString: "Git")
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        subLbl = NSTextField(labelWithString: "")
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        subLbl.lineBreakMode = .byTruncatingTail
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let hSpacer = NSView()
        hSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(hSpacer)

        workspacePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        workspacePopup.controlSize = .small
        workspacePopup.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        workspacePopup.target = self
        workspacePopup.action = #selector(onProjectChanged(_:))
        headerRow.addArrangedSubview(workspacePopup)

        toggleDiffBtn = makeActionButton("Diff", symbol: "sidebar.right", accent: false) { [weak self] in
            self?.toggleDiffPane()
        }
        headerRow.addArrangedSubview(toggleDiffBtn)

        checkpointBtn = makeActionButton("Checkpoint", symbol: "checkmark.seal", accent: false) { [weak self] in
            self?.promptCheckpoint()
        }
        headerRow.addArrangedSubview(checkpointBtn)

        refreshBtn = makeActionButton("", symbol: "arrow.clockwise", controlSize: .regular) { [weak self] in
            self?.reload()
        }
        headerRow.addArrangedSubview(refreshBtn)

        // Compact fixed-height status strip
        statusBarRow = NSStackView()
        statusBarRow.translatesAutoresizingMaskIntoConstraints = false
        statusBarRow.orientation = .horizontal
        statusBarRow.spacing = 8
        statusBarRow.alignment = .centerY
        statusBarRow.setContentHuggingPriority(.required, for: .vertical)
        statusBarRow.setContentCompressionResistancePriority(.required, for: .vertical)
        statusBarRow.heightAnchor.constraint(equalToConstant: 26).isActive = true

        branchBox = makePillBox(tint: .systemBlue)
        branchBox.setContentHuggingPriority(.required, for: .vertical)
        branchBox.setContentHuggingPriority(.required, for: .horizontal)
        branchBadgeLbl = NSTextField(labelWithString: "main")
        branchBadgeLbl.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        branchBadgeLbl.textColor = .systemBlue
        attachLabel(branchBadgeLbl, to: branchBox)
        statusBarRow.addArrangedSubview(branchBox)

        stateBox = makePillBox(tint: .systemGreen)
        stateBox.setContentHuggingPriority(.required, for: .vertical)
        stateBox.setContentHuggingPriority(.required, for: .horizontal)
        statusBadgeLbl = NSTextField(labelWithString: "")
        statusBadgeLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        attachLabel(statusBadgeLbl, to: stateBox)
        statusBarRow.addArrangedSubview(stateBox)

        let sSpacer = NSView()
        sSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        statusBarRow.addArrangedSubview(sSpacer)

        commitCountLbl = NSTextField(labelWithString: "")
        commitCountLbl.font = NSFont.systemFont(ofSize: 11.5)
        commitCountLbl.textColor = .tertiaryLabelColor
        statusBarRow.addArrangedSubview(commitCountLbl)

        // Horizontal Side-by-Side Split View (Full-height Commit Graph left + Diff Inspector right)
        splitView = NSSplitView()
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.setContentHuggingPriority(.init(1), for: .vertical)
        splitView.setContentHuggingPriority(.init(1), for: .horizontal)

        let tableScroll = NSScrollView()
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableScroll.hasVerticalScroller = true
        tableScroll.drawsBackground = false
        tableScroll.borderType = .noBorder

        gitTable = NSTableView()
        gitTable.headerView = nil
        gitTable.backgroundColor = .clear
        gitTable.rowHeight = 52
        gitTable.intercellSpacing = NSSize(width: 0, height: 0)
        gitTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        gitTable.delegate = self
        gitTable.dataSource = self

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("gitRow"))
        col.resizingMask = .autoresizingMask
        col.width = 420
        gitTable.addTableColumn(col)
        tableScroll.documentView = gitTable

        let graphPane = NSView()
        graphPane.addSubview(tableScroll)
        NSLayoutConstraint.activate([
            tableScroll.topAnchor.constraint(equalTo: graphPane.topAnchor, constant: 4),
            tableScroll.leadingAnchor.constraint(equalTo: graphPane.leadingAnchor, constant: 4),
            tableScroll.trailingAnchor.constraint(equalTo: graphPane.trailingAnchor, constant: -4),
            tableScroll.bottomAnchor.constraint(equalTo: graphPane.bottomAnchor, constant: -4)
        ])

        diffPaneView = NSView()
        let diffPane = diffPaneView!
        diffPane.wantsLayer = true
        diffPane.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.025).cgColor

        let dBar = NSStackView()
        dBar.translatesAutoresizingMaskIntoConstraints = false
        dBar.orientation = .horizontal
        dBar.alignment = .centerY

        diffHeaderLbl = NSTextField(labelWithString: "")
        diffHeaderLbl.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        diffHeaderLbl.lineBreakMode = .byTruncatingTail
        diffHeaderLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        dBar.addArrangedSubview(diffHeaderLbl)

        let dSpacer = NSView()
        dSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        dBar.addArrangedSubview(dSpacer)

        copyDiffBtn = makeActionButton("Copy Diff for AI", symbol: "doc.on.doc", controlSize: .small) { [weak self] in
            self?.copyCurrentDiff()
        }
        dBar.addArrangedSubview(copyDiffBtn)

        let dSep = NSBox()
        dSep.boxType = .separator
        dSep.translatesAutoresizingMaskIntoConstraints = false

        let dScroll = NSScrollView()
        dScroll.translatesAutoresizingMaskIntoConstraints = false
        dScroll.hasVerticalScroller = true
        dScroll.drawsBackground = false
        dScroll.borderType = .noBorder

        diffTextView = NSTextView()
        diffTextView.isEditable = false
        diffTextView.isSelectable = true
        diffTextView.drawsBackground = false
        diffTextView.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        diffTextView.textColor = .labelColor
        diffTextView.textContainerInset = NSSize(width: 14, height: 10)
        diffTextView.isVerticallyResizable = true
        diffTextView.isHorizontallyResizable = false
        diffTextView.autoresizingMask = [.width]
        diffTextView.textContainer?.widthTracksTextView = true
        dScroll.documentView = diffTextView

        diffPane.addSubview(dBar)
        diffPane.addSubview(dSep)
        diffPane.addSubview(dScroll)
        NSLayoutConstraint.activate([
            dBar.topAnchor.constraint(equalTo: diffPane.topAnchor, constant: 10),
            dBar.leadingAnchor.constraint(equalTo: diffPane.leadingAnchor, constant: 14),
            dBar.trailingAnchor.constraint(equalTo: diffPane.trailingAnchor, constant: -14),

            dSep.topAnchor.constraint(equalTo: dBar.bottomAnchor, constant: 8),
            dSep.leadingAnchor.constraint(equalTo: diffPane.leadingAnchor),
            dSep.trailingAnchor.constraint(equalTo: diffPane.trailingAnchor),

            dScroll.topAnchor.constraint(equalTo: dSep.bottomAnchor),
            dScroll.leadingAnchor.constraint(equalTo: diffPane.leadingAnchor),
            dScroll.trailingAnchor.constraint(equalTo: diffPane.trailingAnchor),
            dScroll.bottomAnchor.constraint(equalTo: diffPane.bottomAnchor, constant: -4)
        ])

        let gWidth = graphPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
        gWidth.priority = .defaultLow
        gWidth.isActive = true

        let dWidth = diffPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
        dWidth.priority = .defaultLow
        dWidth.isActive = true

        splitView.addArrangedSubview(graphPane)
        splitView.addArrangedSubview(diffPane)

        unifiedBox = NSBox()
        unifiedBox.boxType = .custom
        unifiedBox.cornerRadius = 13
        unifiedBox.contentViewMargins = .zero
        unifiedBox.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.55)
        unifiedBox.borderColor = NSColor.labelColor.withAlphaComponent(0.09)
        unifiedBox.borderWidth = 0.75
        unifiedBox.translatesAutoresizingMaskIntoConstraints = false
        unifiedBox.setContentHuggingPriority(.init(1), for: .vertical)
        unifiedBox.setContentHuggingPriority(.init(1), for: .horizontal)
        if let content = unifiedBox.contentView {
            content.addSubview(splitView)
            NSLayoutConstraint.activate([
                splitView.topAnchor.constraint(equalTo: content.topAnchor),
                splitView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                splitView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                splitView.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }

        // Empty / Non-Git State Card
        let eStack = NSStackView()
        eStack.orientation = .vertical
        eStack.alignment = .centerX
        eStack.spacing = 12
        eStack.edgeInsets = NSEdgeInsets(top: 34, left: 30, bottom: 34, right: 30)
        if let icon = makeSymbol("arrow.triangle.branch", pointSize: 38, weight: .regular, color: .secondaryLabelColor) {
            eStack.addArrangedSubview(NSImageView(image: icon))
        }
        emptyTitleLbl = NSTextField(labelWithString: "")
        emptyTitleLbl.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        emptySubLbl = NSTextField(labelWithString: "")
        emptySubLbl.font = NSFont.systemFont(ofSize: 12.5)
        emptySubLbl.textColor = .secondaryLabelColor
        initGitBtn = makeActionButton("", symbol: "plus", accent: true) { [weak self] in
            self?.initializeGitForActiveProject()
        }
        eStack.addArrangedSubview(emptyTitleLbl)
        eStack.addArrangedSubview(emptySubLbl)
        eStack.addArrangedSubview(initGitBtn)
        emptyCard = makeGlassCardBox(highlighted: false, innerStack: eStack)

        view.addSubview(headerRow)
        view.addSubview(statusBarRow)
        view.addSubview(unifiedBox)
        view.addSubview(emptyCard)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            statusBarRow.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 10),
            statusBarRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            statusBarRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            unifiedBox.topAnchor.constraint(equalTo: statusBarRow.bottomAnchor, constant: 12),
            unifiedBox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            unifiedBox.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            unifiedBox.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -22),

            emptyCard.topAnchor.constraint(equalTo: statusBarRow.bottomAnchor, constant: 14),
            emptyCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            emptyCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28)
        ])

        updateLocalization()
    }

    private func makePillBox(tint: NSColor) -> NSBox {
        let b = NSBox()
        b.boxType = .custom
        b.cornerRadius = 8
        b.borderWidth = 0
        b.contentViewMargins = .zero
        b.fillColor = tint.withAlphaComponent(0.13)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }

    private func attachLabel(_ label: NSTextField, to box: NSBox) {
        let s = NSStackView()
        s.edgeInsets = NSEdgeInsets(top: 3, left: 10, bottom: 3, right: 10)
        s.addArrangedSubview(label)
        s.translatesAutoresizingMaskIntoConstraints = false
        if let c = box.contentView {
            c.addSubview(s)
            NSLayoutConstraint.activate([
                s.topAnchor.constraint(equalTo: c.topAnchor),
                s.leadingAnchor.constraint(equalTo: c.leadingAnchor),
                s.trailingAnchor.constraint(equalTo: c.trailingAnchor),
                s.bottomAnchor.constraint(equalTo: c.bottomAnchor)
            ])
        }
    }

    func updateLocalization() {
        titleLbl.stringValue = L10n.t("Git History", "Historique Git")
        subLbl.stringValue = L10n.t(
            "Visual branch graph, commits, and diffs for your project.",
            "Graphe des branches, commits et modifications de votre projet."
        )
        toggleDiffBtn?.title = isDiffVisible
            ? L10n.t("Hide Diff", "Masquer diff")
            : L10n.t("Show Diff", "Afficher diff")
        checkpointBtn.title = L10n.t("Checkpoint", "Sauvegarder")
        copyDiffBtn.title = L10n.t("Copy Diff for AI", "Copier le diff pour l'IA")
        emptyTitleLbl.stringValue = L10n.t("This folder doesn't use Git yet", "Ce dossier n'utilise pas encore Git")
        emptySubLbl.stringValue = L10n.t(
            "Non-git folders like Obsidian vaults work normally without Git, or you can enable Git history here.",
            "Les dossiers sans Git (comme Obsidian) fonctionnent normalement, ou vous pouvez activer l'historique ici."
        )
        initGitBtn.title = L10n.t("Initialize Git Here", "Initialiser Git ici")
    }

    func reload() {
        updateLocalization()
        reloadWorkspacePopup()

        guard let root = menuController?.root else {
            unifiedBox.isHidden = true
            statusBarRow.isHidden = true
            checkpointBtn.isEnabled = false
            emptyCard.isHidden = false
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snap = GitGraphService.loadSnapshot(root: root)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.snapshot = snap
                if !snap.isGitRepo {
                    self.unifiedBox.isHidden = true
                    self.statusBarRow.isHidden = true
                    self.checkpointBtn.isEnabled = false
                    self.emptyCard.isHidden = false
                    return
                }

                self.emptyCard.isHidden = true
                self.statusBarRow.isHidden = false
                self.unifiedBox.isHidden = false
                self.checkpointBtn.isEnabled = true

                self.branchBadgeLbl.stringValue = "⎇ \(snap.currentBranch)"
                if snap.dirtyCount == 0 {
                    self.stateBox.fillColor = NSColor.systemGreen.withAlphaComponent(0.13)
                    self.statusBadgeLbl.stringValue = L10n.t("Working tree clean", "Aucune modification en attente")
                    self.statusBadgeLbl.textColor = .systemGreen
                } else {
                    self.stateBox.fillColor = NSColor.systemOrange.withAlphaComponent(0.14)
                    self.statusBadgeLbl.stringValue = L10n.t(
                        "\(snap.dirtyCount) uncommitted change(s)",
                        "\(snap.dirtyCount) modification(s) en attente"
                    )
                    self.statusBadgeLbl.textColor = .systemOrange
                }
                self.commitCountLbl.stringValue = "\(snap.commits.count) commits"

                self.gitTable.reloadData()
                if !self.didSetInitialSplit {
                    self.didSetInitialSplit = true
                    DispatchQueue.main.async {
                        let w = self.splitView.bounds.width
                        if w > 240 {
                            self.splitView.setPosition(w * 0.58, ofDividerAt: 0)
                        }
                    }
                }
                if !snap.commits.isEmpty {
                    self.gitTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                    self.loadDiff(for: snap.commits[0], root: root)
                } else {
                    self.selectedCommit = nil
                    self.currentDiffText = ""
                    self.diffHeaderLbl.stringValue = L10n.t("No commits yet", "Aucun commit pour l'instant")
                    self.diffTextView.string = ""
                }
            }
        }
    }

    private func reloadWorkspacePopup() {
        workspacePopup.removeAllItems()
        let workspaces = WorkspaceStore.shared.workspaces
        if workspaces.isEmpty {
            workspacePopup.addItem(withTitle: L10n.t("No Workspace", "Aucun espace"))
            workspacePopup.isEnabled = false
            return
        }
        workspacePopup.isEnabled = true
        for ws in workspaces {
            let item = NSMenuItem(title: ws.name, action: nil, keyEquivalent: "")
            item.representedObject = ws.id
            workspacePopup.menu?.addItem(item)
        }
        if let activeId = WorkspaceStore.shared.activeWorkspaceId,
           let idx = workspaces.firstIndex(where: { $0.id == activeId }) {
            workspacePopup.selectItem(at: idx)
        }
    }

    private func buildColoredDiff(_ raw: String) -> NSAttributedString {
        let baseFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        let result = NSMutableAttributedString()
        let lines = raw.components(separatedBy: "\n")

        for (idx, line) in lines.enumerated() {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: NSColor.labelColor
            ]
            if line.hasPrefix("+") && !line.hasPrefix("+++") {
                attrs[.foregroundColor] = NSColor.systemGreen
                attrs[.backgroundColor] = NSColor.systemGreen.withAlphaComponent(0.08)
            } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                attrs[.foregroundColor] = NSColor.systemRed
                attrs[.backgroundColor] = NSColor.systemRed.withAlphaComponent(0.08)
            } else if line.hasPrefix("@@") {
                attrs[.foregroundColor] = NSColor.systemBlue
                attrs[.font] = boldFont
            } else if line.hasPrefix("diff --git") || line.hasPrefix("commit ") {
                attrs[.foregroundColor] = NSColor.labelColor
                attrs[.font] = boldFont
            } else if line.hasPrefix("Author:") || line.hasPrefix("Date:") || line.hasPrefix("index ") {
                attrs[.foregroundColor] = NSColor.secondaryLabelColor
            }
            let suffix = idx < lines.count - 1 ? "\n" : ""
            result.append(NSAttributedString(string: line + suffix, attributes: attrs))
        }
        return result
    }

    private func loadDiff(for commit: GitCommitNode, root: URL) {
        self.selectedCommit = commit
        self.diffHeaderLbl.stringValue = "\(commit.shortHash) - \(commit.subject)"
        self.diffTextView.string = L10n.t("Loading commit diff…", "Chargement du diff…")
        let targetHash = commit.hash

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let diff = GitGraphService.loadCommitDetails(root: root, hash: targetHash)
            let colored = self?.buildColoredDiff(diff)
            DispatchQueue.main.async {
                guard let self = self, self.selectedCommit?.hash == targetHash else { return }
                self.currentDiffText = diff
                if let attr = colored {
                    self.diffTextView.textStorage?.setAttributedString(attr)
                } else {
                    self.diffTextView.string = diff
                }
            }
        }
    }

    private func copyCurrentDiff() {
        guard let commit = selectedCommit, !currentDiffText.isEmpty else { return }
        let payload = """
        # GIT COMMIT: \(commit.shortHash) (\(commit.subject))
        Source: dump-src

        ```diff
        \(currentDiffText)
        ```
        """
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(payload, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        menuController?.setRouterState(.copied, holdDuration: 1.2)
    }

    private func promptCheckpoint() {
        guard let root = menuController?.root else { return }
        let alert = NSAlert()
        alert.messageText = L10n.t("Save Git Checkpoint", "Créer un point de sauvegarde Git")
        alert.informativeText = L10n.t(
            "Stages all changes and creates a commit in \(root.lastPathComponent).",
            "Enregistre toutes les modifications dans \(root.lastPathComponent)."
        )
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        input.placeholderString = L10n.t("Checkpoint message…", "Message de sauvegarde…")
        alert.accessoryView = input
        alert.addButton(withTitle: L10n.t("Save Commit", "Enregistrer"))
        alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))

        if alert.runModal() == .alertFirstButtonReturn {
            let msg = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let commitMsg = msg.isEmpty ? "chore: checkpoint" : msg
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                _ = runGit(root: root, args: ["add", "-A"])
                _ = runGit(root: root, args: ["commit", "-m", commitMsg])
                DispatchQueue.main.async {
                    self?.reload()
                    self?.menuController?.setRouterState(.success, holdDuration: 1.2)
                }
            }
        }
    }

    private func initializeGitForActiveProject() {
        guard let root = menuController?.root else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runGit(root: root, args: ["init"])
            DispatchQueue.main.async {
                self?.reload()
            }
        }
    }

    private func toggleDiffPane() {
        isDiffVisible.toggle()
        diffPaneView.isHidden = !isDiffVisible
        splitView.adjustSubviews()
        if isDiffVisible {
            let w = splitView.bounds.width
            if w > 240 {
                splitView.setPosition(w * 0.58, ofDividerAt: 0)
            }
        }
        updateLocalization()
    }

    @objc private func onProjectChanged(_ sender: NSPopUpButton) {
        guard let id = sender.selectedItem?.representedObject as? String else { return }
        menuController?.switchWorkspace(id: id)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return snapshot.commits.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < snapshot.commits.count else { return nil }
        let c = snapshot.commits[row]

        let rowView = NSStackView()
        rowView.orientation = .horizontal
        rowView.spacing = 8
        rowView.alignment = .centerY
        rowView.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 12)

        let maxVisibleLane = max(c.lane, max(c.incomingTopLanes.max() ?? 0, max(c.passingThroughLanes.max() ?? 0, c.outgoingBottomLanes.max() ?? 0)))
        let railWidth = max(40, 26 + CGFloat(min(maxVisibleLane + 1, 9)) * 18)

        let rail = GitRailCanvasView()
        rail.node = c
        rail.translatesAutoresizingMaskIntoConstraints = false
        rail.widthAnchor.constraint(equalToConstant: railWidth).isActive = true
        rail.heightAnchor.constraint(equalToConstant: 52).isActive = true
        rowView.addArrangedSubview(rail)

        let commitStack = NSStackView()
        commitStack.orientation = .vertical
        commitStack.alignment = .leading
        commitStack.spacing = 2
        commitStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let line1 = NSStackView()
        line1.orientation = .horizontal
        line1.spacing = 6
        line1.alignment = .centerY

        for ref in c.refs.prefix(2) {
            let isHeadRef = ref.contains("HEAD")
            let tint: NSColor = isHeadRef ? .systemBlue : (ref.hasPrefix("tag:") ? .systemOrange : .systemPurple)
            let pBox = makePillBox(tint: tint)
            pBox.cornerRadius = 5
            let lbl = NSTextField(labelWithString: ref.replacingOccurrences(of: "HEAD -> ", with: ""))
            lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            lbl.textColor = tint
            let pStack = NSStackView()
            pStack.edgeInsets = NSEdgeInsets(top: 1.5, left: 6, bottom: 1.5, right: 6)
            pStack.addArrangedSubview(lbl)
            pStack.translatesAutoresizingMaskIntoConstraints = false
            if let pc = pBox.contentView {
                pc.addSubview(pStack)
                NSLayoutConstraint.activate([
                    pStack.topAnchor.constraint(equalTo: pc.topAnchor),
                    pStack.leadingAnchor.constraint(equalTo: pc.leadingAnchor),
                    pStack.trailingAnchor.constraint(equalTo: pc.trailingAnchor),
                    pStack.bottomAnchor.constraint(equalTo: pc.bottomAnchor)
                ])
            }
            line1.addArrangedSubview(pBox)
        }

        let subjLbl = NSTextField(labelWithString: c.subject)
        subjLbl.font = NSFont.systemFont(ofSize: 13, weight: c.isHead ? .semibold : .medium)
        subjLbl.lineBreakMode = .byTruncatingTail
        subjLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        line1.addArrangedSubview(subjLbl)

        let line2 = NSTextField(labelWithString: "\(c.shortHash) · \(c.author) · \(c.relDate)")
        line2.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        line2.textColor = .secondaryLabelColor
        line2.lineBreakMode = .byTruncatingTail

        commitStack.addArrangedSubview(line1)
        commitStack.addArrangedSubview(line2)
        rowView.addArrangedSubview(commitStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        rowView.addArrangedSubview(spacer)

        return rowView
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = gitTable.selectedRow
        if row >= 0 && row < snapshot.commits.count, let root = menuController?.root {
            loadDiff(for: snapshot.commits[row], root: root)
        }
    }
}

final class SkillEditorWindowManager: NSObject {
    static let shared = SkillEditorWindowManager()

    private var window: NSWindow?
    private var editingOldRelPath: String?

    private var nameField: NSTextField!
    private var folderField: NSTextField!
    private var fileField: NSTextField!
    private var descField: NSTextField!
    private var tagsField: NSTextField!
    private var langPopup: NSPopUpButton!
    private var bodyTextView: NSTextView!

    func show(editing skill: SkillItem? = nil, defaultFolder: String = "custom") {
        self.editingOldRelPath = skill?.relPath
        if window == nil {
            setupWindow()
        }
        if let s = skill {
            window?.title = L10n.t("Edit Skill", "Modifier la compétence")
            nameField.stringValue = s.name
            folderField.stringValue = s.folder
            fileField.stringValue = s.fileName
            descField.stringValue = s.description
            tagsField.stringValue = s.tags.joined(separator: ", ")
            let langIdx = s.language == "fr" ? 1 : (s.language == "en" ? 0 : 2)
            langPopup.selectItem(at: langIdx)
            bodyTextView.string = s.body
        } else {
            window?.title = L10n.t("New Skill", "Nouvelle compétence")
            nameField.stringValue = ""
            folderField.stringValue = defaultFolder
            fileField.stringValue = ""
            descField.stringValue = ""
            tagsField.stringValue = ""
            langPopup.selectItem(at: L10n.isFrench ? 1 : 0)
            bodyTextView.string = ""
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupWindow() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.minSize = NSSize(width: 500, height: 420)
        w.isReleasedWhenClosed = false
        w.center()

        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)

        func makeRow(_ label: String, _ control: NSView) -> NSStackView {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 10
            row.alignment = .centerY
            let lbl = NSTextField(labelWithString: label)
            lbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            lbl.alignment = .right
            lbl.widthAnchor.constraint(equalToConstant: 105).isActive = true
            row.addArrangedSubview(lbl)
            row.addArrangedSubview(control)
            return row
        }

        nameField = NSTextField()
        nameField.placeholderString = L10n.t("Skill name (e.g. Case Brief)", "Nom (ex: Fiche d'arrêt)")
        let r1 = makeRow(L10n.t("Name:", "Nom :"), nameField)
        root.addArrangedSubview(r1)
        r1.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        folderField = NSTextField()
        folderField.placeholderString = "coding / law-obsidian / custom"
        let r2 = makeRow(L10n.t("Folder:", "Dossier :"), folderField)
        root.addArrangedSubview(r2)
        r2.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        fileField = NSTextField()
        fileField.placeholderString = L10n.t("Optional filename (e.g. bug-audit.md)", "Nom du fichier (ex: fiche-arret.md)")
        let r3 = makeRow(L10n.t("File:", "Fichier :"), fileField)
        root.addArrangedSubview(r3)
        r3.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        descField = NSTextField()
        descField.placeholderString = L10n.t("1-line summary shown in Manager Prompt", "Description courte vue par le Gestionnaire")
        let r4 = makeRow(L10n.t("Summary:", "Résumé :"), descField)
        root.addArrangedSubview(r4)
        r4.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        tagsField = NSTextField()
        tagsField.placeholderString = "droit, obsidian, swift"
        let r5 = makeRow("Tags:", tagsField)
        root.addArrangedSubview(r5)
        r5.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        langPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        langPopup.addItems(withTitles: ["English (en)", "Français (fr)", "All (all)"])
        let r6 = makeRow(L10n.t("Language:", "Langue :"), langPopup)
        root.addArrangedSubview(r6)

        let bodyLbl = NSTextField(labelWithString: L10n.t("Prompt Instructions (Markdown):", "Instructions du prompt (Markdown) :"))
        bodyLbl.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        root.addArrangedSubview(bodyLbl)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        bodyTextView = NSTextView()
        bodyTextView.isRichText = false
        bodyTextView.isAutomaticQuoteSubstitutionEnabled = false
        bodyTextView.isAutomaticDashSubstitutionEnabled = false
        bodyTextView.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        bodyTextView.textContainerInset = NSSize(width: 10, height: 10)
        bodyTextView.isVerticallyResizable = true
        bodyTextView.isHorizontallyResizable = false
        bodyTextView.autoresizingMask = [.width]
        bodyTextView.textContainer?.widthTracksTextView = true
        scroll.documentView = bodyTextView

        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let cancelBtn = NSButton(title: L10n.t("Cancel", "Annuler"), target: self, action: #selector(onCancel))
        let saveBtn = NSButton(title: L10n.t("Save Skill", "Enregistrer"), target: self, action: #selector(onSave))
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"
        btnRow.addArrangedSubview(spacer)
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(saveBtn)
        root.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        let host = NSView(frame: w.contentView!.bounds)
        host.autoresizingMask = [.width, .height]
        host.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: host.topAnchor),
            root.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        w.contentView = host
        self.window = w
    }

    @objc private func onCancel() {
        window?.close()
    }

    @objc private func onSave() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let folderClean = folderField.stringValue.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ \t\n"))
        let folder = folderClean.isEmpty ? "custom" : folderClean

        let slugFallback = name.lowercased()
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let rawFile = fileField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileBase = rawFile.isEmpty ? (slugFallback.isEmpty ? "skill" : slugFallback) : rawFile
        let combinedPath = "\(folder)/\(fileBase)"

        guard let (targetURL, newRel) = SkillStore.shared.resolveSkillPath(combinedPath) else { return }

        let langChoices = ["en", "fr", "all"]
        let langIdx = max(0, min(langPopup.indexOfSelectedItem, langChoices.count - 1))
        let tags = tagsField.stringValue
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " #")) }
            .filter { !$0.isEmpty }

        let serialized = SkillStore.shared.serializeSkill(
            name: name,
            description: descField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            language: langChoices[langIdx],
            tags: tags,
            body: bodyTextView.string
        )

        try? FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? serialized.write(to: targetURL, atomically: true, encoding: .utf8)

        if let oldRel = editingOldRelPath, oldRel != newRel,
           let (oldURL, _) = SkillStore.shared.resolveSkillPath(oldRel) {
            try? FileManager.default.trashItem(at: oldURL, resultingItemURL: nil)
            SkillStore.shared.renameStateKey(from: oldRel, to: newRel)
        }

        SkillStore.shared.reload()
        window?.close()
    }
}

final class SkillsPageController: NSObject, NSSearchFieldDelegate {
    let view = NSView()
    weak var menuController: MenuBarController?

    private var titleLbl: NSTextField!
    private var subLbl: NSTextField!
    private var managerBtn: ActionButton!
    private var shareSkillsBtn: ActionButton!
    private var newFolderBtn: ActionButton!
    private var newSkillBtn: ActionButton!

    private var folderPopup: NSPopUpButton!
    private var searchField: NSSearchField!
    private var folderToggleRow: NSStackView!
    private var skillsScroll: NSScrollView!
    private var skillsStack: NSStackView!

    init(menuController: MenuBarController?) {
        self.menuController = menuController
        super.init()
        setupUI()
    }

    private func setupUI() {
        let headerRow = NSStackView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.setContentHuggingPriority(.required, for: .vertical)
        headerRow.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        titleLbl = NSTextField(labelWithString: "Skills")
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        subLbl = NSTextField(labelWithString: "")
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        subLbl.lineBreakMode = .byTruncatingTail
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let hSpacer = NSView()
        hSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(hSpacer)

        managerBtn = makeActionButton(L10n.t("Manager Prompt", "Gestionnaire"), symbol: "doc.on.clipboard", accent: true) { [weak self] in
            self?.menuController?.onCopyManagerPrompt()
        }
        headerRow.addArrangedSubview(managerBtn)

        shareSkillsBtn = makeActionButton(L10n.t("Share (⌘⇧S)", "Partager (⌘⇧S)"), symbol: "sparkles") { [weak self] in
            self?.menuController?.onDumpSkills()
        }
        headerRow.addArrangedSubview(shareSkillsBtn)

        let filterBar = NSStackView()
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.orientation = .horizontal
        filterBar.spacing = 8
        filterBar.alignment = .centerY
        filterBar.setContentHuggingPriority(.required, for: .vertical)
        filterBar.setContentCompressionResistancePriority(.required, for: .vertical)

        folderPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        folderPopup.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        folderPopup.target = self
        folderPopup.action = #selector(onFilterChanged)
        filterBar.addArrangedSubview(folderPopup)

        folderToggleRow = NSStackView()
        folderToggleRow.orientation = .horizontal
        folderToggleRow.spacing = 6
        filterBar.addArrangedSubview(folderToggleRow)

        searchField = NSSearchField()
        searchField.delegate = self
        searchField.setContentHuggingPriority(.init(1), for: .horizontal)
        searchField.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        filterBar.addArrangedSubview(searchField)

        newFolderBtn = makeActionButton(L10n.t("Folder", "Dossier"), symbol: "folder.badge.plus", controlSize: .small) { [weak self] in
            self?.promptNewFolder()
        }
        filterBar.addArrangedSubview(newFolderBtn)

        newSkillBtn = makeActionButton(L10n.t("New Skill", "Nouvelle"), symbol: "plus", controlSize: .small) { [weak self] in
            let folder = self?.selectedFolderName() ?? "custom"
            SkillEditorWindowManager.shared.show(editing: nil, defaultFolder: folder)
        }
        filterBar.addArrangedSubview(newSkillBtn)

        let finderBtn = makeActionButton("", symbol: "folder", controlSize: .small) {
            NSWorkspace.shared.activateFileViewerSelecting([SkillStore.shared.skillsRoot])
        }
        finderBtn.toolTip = L10n.t("Open Skills Folder in Finder", "Ouvrir le dossier des compétences")
        filterBar.addArrangedSubview(finderBtn)

        let pane = makeScrollableStackPane()
        skillsScroll = pane.scroll
        skillsScroll.translatesAutoresizingMaskIntoConstraints = false
        skillsStack = pane.stack
        skillsStack.edgeInsets = NSEdgeInsets(top: 6, left: 28, bottom: 28, right: 28)
        skillsStack.spacing = 10

        view.addSubview(headerRow)
        view.addSubview(filterBar)
        view.addSubview(skillsScroll)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            filterBar.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            filterBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            filterBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            skillsScroll.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 12),
            skillsScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skillsScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            skillsScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func selectedFolderName() -> String? {
        let rep = folderPopup.selectedItem?.representedObject as? String
        if rep == "__all__" || rep == "__active__" { return nil }
        return rep
    }

    func reload() {
        titleLbl.stringValue = L10n.t("Skills & Prompts", "Compétences & Prompts")
        subLbl.stringValue = L10n.t(
            "Organize prompts in folders, toggle active ones, and copy the Manager Prompt.",
            "Organisez vos prompts par dossiers, activez ceux utiles et copiez le Gestionnaire."
        )
        managerBtn.title = L10n.t("Manager Prompt", "Copier Gestionnaire")
        shareSkillsBtn.title = L10n.t("Share (⌘⇧S)", "Partager (⌘⇧S)")
        newFolderBtn.title = L10n.t("Folder", "Dossier")
        newSkillBtn.title = L10n.t("New Skill", "Nouvelle")
        searchField.placeholderString = L10n.t("Search skills…", "Rechercher…")

        let prevRep = (folderPopup.selectedItem?.representedObject as? String) ?? "__all__"
        folderPopup.removeAllItems()

        let allItem = NSMenuItem(title: L10n.t("All Folders", "Tous les dossiers"), action: nil, keyEquivalent: "")
        allItem.representedObject = "__all__"
        folderPopup.menu?.addItem(allItem)

        let actItem = NSMenuItem(title: L10n.t("Active Only", "Actives uniquement"), action: nil, keyEquivalent: "")
        actItem.representedObject = "__active__"
        folderPopup.menu?.addItem(actItem)

        for f in SkillStore.shared.folders {
            let item = NSMenuItem(title: "\(f)/", action: nil, keyEquivalent: "")
            item.representedObject = f
            folderPopup.menu?.addItem(item)
        }

        if let idx = (0..<folderPopup.numberOfItems).first(where: { (folderPopup.item(at: $0)?.representedObject as? String) == prevRep }) {
            folderPopup.selectItem(at: idx)
        } else {
            folderPopup.selectItem(at: 0)
        }

        reloadCards()
    }

    private func reloadCards() {
        folderToggleRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let folder = selectedFolderName() {
            let enableFolderBtn = makeActionButton(L10n.t("Enable All", "Tout activer"), controlSize: .small) {
                SkillStore.shared.setFolderActive(folder, true)
            }
            let disableFolderBtn = makeActionButton(L10n.t("Disable All", "Tout désactiver"), controlSize: .small) {
                SkillStore.shared.setFolderActive(folder, false)
            }
            folderToggleRow.addArrangedSubview(enableFolderBtn)
            folderToggleRow.addArrangedSubview(disableFolderBtn)
        }

        let stack = skillsStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let rep = (folderPopup.selectedItem?.representedObject as? String) ?? "__all__"
        let q = searchField.stringValue.trimmingCharacters(in: .whitespaces).lowercased()

        let filtered = SkillStore.shared.skills.filter { s in
            if rep == "__active__" && !s.isActive { return false }
            if rep != "__all__" && rep != "__active__" && s.folder != rep { return false }
            if !q.isEmpty {
                let hay = "\(s.name) \(s.description) \(s.relPath) \(s.tags.joined(separator: " "))".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }

        if filtered.isEmpty {
            let emptyStack = NSStackView()
            emptyStack.orientation = .vertical
            emptyStack.alignment = .centerX
            emptyStack.spacing = 12
            emptyStack.edgeInsets = NSEdgeInsets(top: 34, left: 30, bottom: 34, right: 30)

            if let ico = makeSymbol("sparkles", pointSize: 36, weight: .regular, color: .controlAccentColor) {
                emptyStack.addArrangedSubview(NSImageView(image: ico))
            }
            let eTitle = NSTextField(labelWithString: L10n.t("No skills yet", "Aucune compétence pour l'instant"))
            eTitle.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
            let eSub = NSTextField(labelWithString: L10n.t(
                "Create a folder and add your first skill, or ask an AI using @@skill-create.",
                "Créez un dossier et votre première compétence, ou utilisez @@skill-create avec l'IA."
            ))
            eSub.font = NSFont.systemFont(ofSize: 12.5)
            eSub.textColor = .secondaryLabelColor
            let createBtn = makeActionButton(L10n.t("Create First Skill", "Créer une compétence"), symbol: "plus", accent: true) { [weak self] in
                let folder = self?.selectedFolderName() ?? "custom"
                SkillEditorWindowManager.shared.show(editing: nil, defaultFolder: folder)
            }
            emptyStack.addArrangedSubview(eTitle)
            emptyStack.addArrangedSubview(eSub)
            emptyStack.addArrangedSubview(createBtn)

            let card = makeGlassCardBox(highlighted: false, innerStack: emptyStack)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        for s in filtered {
            let card = makeSkillCard(s)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
        }
    }

    private func makeSkillCard(_ skill: SkillItem) -> NSBox {
        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 10
        cardStack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.spacing = 10
        topRow.alignment = .centerY

        let infoStack = NSStackView()
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 3
        infoStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let titleRow = NSStackView()
        titleRow.orientation = .horizontal
        titleRow.spacing = 8
        titleRow.alignment = .centerY

        let nameLbl = NSTextField(labelWithString: skill.name)
        nameLbl.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        titleRow.addArrangedSubview(nameLbl)

        let folderLbl = NSTextField(labelWithString: "\(skill.folder)/")
        folderLbl.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        folderLbl.textColor = .systemBlue
        titleRow.addArrangedSubview(folderLbl)

        let langLbl = NSTextField(labelWithString: skill.language.uppercased())
        langLbl.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        langLbl.textColor = .secondaryLabelColor
        titleRow.addArrangedSubview(langLbl)

        let tokLbl = NSTextField(labelWithString: "~\(formatTokenCount(skill.estimatedTokens)) tok")
        tokLbl.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        tokLbl.textColor = .tertiaryLabelColor
        titleRow.addArrangedSubview(tokLbl)

        infoStack.addArrangedSubview(titleRow)

        let descText = skill.description.isEmpty ? skill.relPath : skill.description
        let descLbl = NSTextField(labelWithString: descText)
        descLbl.font = NSFont.systemFont(ofSize: 12)
        descLbl.textColor = .secondaryLabelColor
        descLbl.lineBreakMode = .byTruncatingTail
        infoStack.addArrangedSubview(descLbl)

        topRow.addArrangedSubview(infoStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(spacer)

        let sw = makeActionSwitch(isOn: skill.isActive) { isOn in
            SkillStore.shared.setActive(skill.relPath, isOn)
        }
        topRow.addArrangedSubview(sw)

        cardStack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
        cardStack.addArrangedSubview(sep)
        sep.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        btnRow.alignment = .centerY

        let copyBtn = makeActionButton(L10n.t("Copy Prompt", "Copier"), symbol: "doc.on.clipboard", controlSize: .small) { [weak self] in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(skill.body.isEmpty ? skill.rawContent : skill.body, forType: .string)
            pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            self?.menuController?.setRouterState(.copied, holdDuration: 1.2)
        }
        btnRow.addArrangedSubview(copyBtn)

        let editBtn = makeActionButton(L10n.t("Edit", "Modifier"), symbol: "pencil", controlSize: .small) {
            SkillEditorWindowManager.shared.show(editing: skill)
        }
        btnRow.addArrangedSubview(editBtn)

        let improveBtn = makeActionButton(L10n.t("Improve with AI", "Améliorer avec l'IA"), symbol: "wand.and.stars", controlSize: .small) { [weak self] in
            let prompt = SkillStore.shared.buildSkillImprovementPrompt(for: skill)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(prompt, forType: .string)
            pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            self?.menuController?.setRouterState(.copied, holdDuration: 1.2)
        }
        btnRow.addArrangedSubview(improveBtn)

        let bSpacer = NSView()
        bSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        btnRow.addArrangedSubview(bSpacer)

        let trashBtn = makeActionButton("", symbol: "trash", controlSize: .small) {
            try? FileManager.default.trashItem(at: skill.fileURL, resultingItemURL: nil)
            SkillStore.shared.reload()
        }
        trashBtn.toolTip = L10n.t("Move Skill to Trash", "Mettre à la corbeille")
        btnRow.addArrangedSubview(trashBtn)

        cardStack.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        return makeGlassCardBox(highlighted: false, innerStack: cardStack)
    }

    private func promptNewFolder() {
        let alert = NSAlert()
        alert.messageText = L10n.t("New Skill Folder", "Nouveau dossier de compétences")
        alert.informativeText = L10n.t("Group related prompts (e.g. coding, law-obsidian).", "Regroupez vos prompts par thème (ex: coding, droit).")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "custom"
        alert.accessoryView = input
        alert.addButton(withTitle: L10n.t("Create", "Créer"))
        alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))
        if alert.runModal() == .alertFirstButtonReturn {
            _ = SkillStore.shared.createFolder(input.stringValue)
        }
    }

    @objc private func onFilterChanged() {
        reloadCards()
    }

    func controlTextDidChange(_ obj: Notification) {
        reloadCards()
    }
}

final class AIDomeBotView: NSView {
    var routerState: RouterState = .normal {
        didSet {
            if oldValue != routerState {
                if routerState == .copied || routerState == .success {
                    triggerBlink()
                    bounceAmount = 1.0
                } else if routerState == .error {
                    shakeAmount = 1.0
                }
                needsDisplay = true
            }
        }
    }
    var onTap: (() -> Void)?

    private var animTimer: Timer?
    private var eyeOffset: CGPoint = .zero
    private var domeShift: CGPoint = .zero
    private var blinkProgress: CGFloat = 0.0
    private var isBlinking: Bool = false
    private var nextBlinkAt: TimeInterval = CACurrentMediaTime() + 2.8
    private var startTime: TimeInterval = CACurrentMediaTime()
    private var lastTickTime: TimeInterval = 0

    private var currentR: CGFloat = 0.28
    private var currentG: CGFloat = 0.58
    private var currentB: CGFloat = 1.0
    private var currentEyeR: CGFloat = 1.0
    private var currentEyeG: CGFloat = 1.0
    private var currentEyeB: CGFloat = 1.0
    private var bounceAmount: CGFloat = 0.0
    private var shakeAmount: CGFloat = 0.0
    private var isHovered: Bool = false
    private var hoverBoost: CGFloat = 0.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        syncInitialColors()
        startAnimationLoop()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.masksToBounds = true
        syncInitialColors()
        startAnimationLoop()
    }

    deinit {
        animTimer?.invalidate()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        triggerBlink()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    private func targetDomeColor(for state: RouterState) -> NSColor {
        if state == .paused {
            return NSColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1.0)
        }
        if state == .running {
            let pair = thinkingPulseColors()
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                return pair.low.blended(withFraction: 0.5, of: pair.high) ?? pair.low
            }
            let wave = CGFloat(0.5 + 0.5 * sin((CACurrentMediaTime() - startTime) * 4.0))
            return pair.low.blended(withFraction: wave, of: pair.high) ?? pair.low
        }
        return colorForState(state)
    }

    private func syncInitialColors() {
        if let c = targetDomeColor(for: routerState).usingColorSpace(.sRGB) {
            currentR = c.redComponent
            currentG = c.greenComponent
            currentB = c.blueComponent
        }
        let isWhite = (routerState == .paused)
        currentEyeR = isWhite ? 0.08 : 1.0
        currentEyeG = isWhite ? 0.10 : 1.0
        currentEyeB = isWhite ? 0.14 : 1.0
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        lastTickTime = 0
        if window == nil {
            animTimer?.invalidate()
            animTimer = nil
        } else if animTimer == nil {
            startAnimationLoop()
        }
    }

    func triggerBlink() {
        isBlinking = true
        blinkProgress = 0.0
    }

    override func mouseDown(with event: NSEvent) {
        triggerBlink()
        bounceAmount = 0.75
        onTap?()
    }

    private func startAnimationLoop() {
        animTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        animTimer = t
    }

    private func tick() {
        guard let win = window, win.isVisible, !isHiddenOrHasHiddenAncestor else { return }

        let now = CACurrentMediaTime()
        let rawDt = lastTickTime > 0 ? (now - lastTickTime) : (1.0 / 30.0)
        lastTickTime = now
        let dt = min(0.05, max(0.001, rawDt))

        let tc = targetDomeColor(for: routerState).usingColorSpace(.sRGB)
        let targetEyeVal: (CGFloat, CGFloat, CGFloat) = (routerState == .paused) ? (0.08, 0.10, 0.14) : (1.0, 1.0, 1.0)
        let domeColorDiff: CGFloat = tc.map {
            abs($0.redComponent - currentR) + abs($0.greenComponent - currentG) + abs($0.blueComponent - currentB)
        } ?? 0
        let eyeColorDiff: CGFloat =
            abs(targetEyeVal.0 - currentEyeR) + abs(targetEyeVal.1 - currentEyeG) + abs(targetEyeVal.2 - currentEyeB)
        let isColorAnimating = domeColorDiff > 0.003 || eyeColorDiff > 0.003

        // CPU load reduction: stay idle when window is in background unless easing color or running
        if !win.isKeyWindow && !isHovered && bounceAmount == 0 && shakeAmount == 0 && routerState != .running && !isColorAnimating {
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        // Frame-rate independent soft color easing
        if let tc = tc {
            if !reduceMotion && domeColorDiff > 0.003 {
                let colorEase = CGFloat(1.0 - exp(-dt * 5.0))
                currentR += (tc.redComponent - currentR) * colorEase
                currentG += (tc.greenComponent - currentG) * colorEase
                currentB += (tc.blueComponent - currentB) * colorEase
            } else {
                currentR = tc.redComponent
                currentG = tc.greenComponent
                currentB = tc.blueComponent
            }
        }

        if !reduceMotion && eyeColorDiff > 0.003 {
            let eyeEase = CGFloat(1.0 - exp(-dt * 6.0))
            currentEyeR += (targetEyeVal.0 - currentEyeR) * eyeEase
            currentEyeG += (targetEyeVal.1 - currentEyeG) * eyeEase
            currentEyeB += (targetEyeVal.2 - currentEyeB) * eyeEase
        } else {
            currentEyeR = targetEyeVal.0
            currentEyeG = targetEyeVal.1
            currentEyeB = targetEyeVal.2
        }

        bounceAmount *= 0.88
        if bounceAmount < 0.005 { bounceAmount = 0 }
        shakeAmount *= 0.86
        if shakeAmount < 0.005 { shakeAmount = 0 }
        hoverBoost += ((isHovered ? 1.0 : 0.0) - hoverBoost) * 0.16

        if isBlinking {
            blinkProgress += 0.16
            if blinkProgress >= 1.0 {
                isBlinking = false
                blinkProgress = 0.0
                let doubleBlink = Int.random(in: 0...4) == 0
                nextBlinkAt = now + (doubleBlink ? 0.22 : Double.random(in: 2.4...5.2))
            }
        } else if now >= nextBlinkAt {
            isBlinking = true
            blinkProgress = 0.0
        }

        var dirX: CGFloat = 0
        var dirY: CGFloat = 0
        let s = max(0.75, bounds.height / 84.0)
        if routerState == .running {
            let t = now - startTime
            dirX = CGFloat(sin(t * 2.6)) * 0.65
            dirY = 0.25
        } else if routerState != .paused {
            let mouseScreen = NSEvent.mouseLocation
            let localCenter = CGPoint(x: bounds.width - 48.0 * s, y: 26.0 * s)
            let winCenter = convert(localCenter, to: nil)
            let screenCenter = win.convertPoint(toScreen: winCenter)

            let dx = mouseScreen.x - screenCenter.x
            let dy = mouseScreen.y - screenCenter.y
            let dist = hypot(dx, dy)
            if dist > 0.001 {
                let norm = min(1.0, dist / (dist + 180.0))
                dirX = (dx / dist) * norm
                dirY = (dy / dist) * norm
            }
        }

        let targetEye = CGPoint(x: dirX * 8.5 * s, y: dirY * 5.5 * s)
        let targetShift = CGPoint(x: dirX * 2.6 * s, y: dirY * 1.8 * s)

        eyeOffset.x += (targetEye.x - eyeOffset.x) * 0.20
        eyeOffset.y += (targetEye.y - eyeOffset.y) * 0.20
        domeShift.x += (targetShift.x - domeShift.x) * 0.14
        domeShift.y += (targetShift.y - domeShift.y) * 0.14

        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let w = bounds.width
        let h = bounds.height
        let s = h / 84.0
        let now = CACurrentMediaTime()
        let breath = CGFloat(sin((now - startTime) * 2.0)) * 1.2 * s
        let bounceY = sin(bounceAmount * .pi) * 5.0 * s
        let shakeX = sin((now - startTime) * 44.0) * 4.0 * s * shakeAmount

        let baseColor = NSColor(srgbRed: currentR, green: currentG, blue: currentB, alpha: 1.0)
        let eyeFillColor = NSColor(srgbRed: currentEyeR, green: currentEyeG, blue: currentEyeB, alpha: 1.0)
        let cs = CGColorSpaceCreateDeviceRGB()

        // Dome rising smoothly from under the bottom edge (unclipped on the left)
        let cx = w - 42.0 * s + domeShift.x * 0.4 + shakeX
        let cy = -30.0 * s + domeShift.y * 0.4 + breath + bounceY + hoverBoost * 2.2 * s
        let r = 92.0 * s + hoverBoost * 1.2 * s
        let domeCenter = CGPoint(x: cx, y: cy)
        let domeRect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
        let domePath = NSBezierPath(ovalIn: domeRect)

        // Soft outer state aura (fits cleanly inside left edge)
        ctx.saveGState()
        let auraCols = [
            baseColor.withAlphaComponent(routerState == .paused ? 0.16 : 0.28).cgColor,
            baseColor.withAlphaComponent(0.0).cgColor
        ] as CFArray
        if let aura = CGGradient(colorsSpace: cs, colors: auraCols, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(aura, startCenter: domeCenter, startRadius: r * 0.85, endCenter: domeCenter, endRadius: r + 12 * s, options: [])
        }
        ctx.restoreGState()

        // Main vibrant dome gradient fill
        ctx.saveGState()
        domePath.addClip()

        let topBright = baseColor.blended(withFraction: routerState == .paused ? 0.55 : 0.34, of: .white)?.cgColor ?? baseColor.cgColor
        let midCol = baseColor.cgColor
        let deepCol = baseColor.blended(withFraction: routerState == .paused ? 0.10 : 0.22, of: .black)?.cgColor ?? baseColor.cgColor
        if let grad = CGGradient(colorsSpace: cs, colors: [topBright, midCol, deepCol] as CFArray, locations: [0.0, 0.55, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: cx - 22 * s, y: cy + r),
                end: CGPoint(x: cx + 36 * s, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // Translucent glossy sheen (startRadius: 0 avoids center pinhole dot)
        let sheenCols = [
            NSColor.white.withAlphaComponent(0.28).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ] as CFArray
        if let sheen = CGGradient(colorsSpace: cs, colors: sheenCols, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(
                sheen,
                startCenter: CGPoint(x: cx - 10 * s, y: cy + r * 0.72),
                startRadius: 0,
                endCenter: CGPoint(x: cx - 10 * s, y: cy + r * 0.65),
                endRadius: r * 0.68,
                options: []
            )
        }

        // Crisp subtle rim highlight
        if routerState == .paused {
            NSColor.black.withAlphaComponent(0.14).setStroke()
        } else {
            NSColor.white.withAlphaComponent(0.28).setStroke()
        }
        domePath.lineWidth = 1.8 * s
        domePath.stroke()

        // Expressive eyes on the dome
        let rawOpenness: CGFloat = isBlinking ? max(0.08, 1.0 - 0.92 * sin(blinkProgress * .pi)) : 1.0
        let openness = routerState == .paused ? min(rawOpenness, 0.78) : rawOpenness

        let faceX = cx - 10.0 * s + domeShift.x * 0.55 + shakeX
        let faceY = 25.0 * s + domeShift.y * 0.55 + breath * 0.8 + bounceY + hoverBoost * 1.6 * s

        let leftCenter = CGPoint(x: faceX - 13.0 * s + eyeOffset.x, y: faceY + 3.2 * s + eyeOffset.y)
        let rightCenter = CGPoint(x: faceX + 13.5 * s + eyeOffset.x, y: faceY - 2.0 * s + eyeOffset.y)

        let eyeW: CGFloat = 8.4 * s
        let eyeH: CGFloat = max(2.4 * s, 21.5 * s * openness)
        let tilt = 0.24 - (eyeOffset.x / (22.0 * s)) * 0.14

        let rightTilt = -tilt
        ctx.setShadow(
            offset: CGSize(width: 0, height: -1 * s),
            blur: 5.0 * s,
            color: (routerState == .paused ? NSColor.clear : NSColor.black.withAlphaComponent(0.16)).cgColor
        )
        eyeFillColor.setFill()
        eyeFillColor.setStroke()

        for (idx, ec) in [leftCenter, rightCenter].enumerated() {
            let scaleFactor: CGFloat = idx == 0 ? 0.94 : 1.0
            let wScaled = eyeW * scaleFactor
            let hScaled = eyeH * scaleFactor
            let rScaled = min(wScaled, hScaled) / 2.0

            ctx.saveGState()
            ctx.translateBy(x: ec.x, y: ec.y)
            ctx.rotate(by: rightTilt)

            switch routerState {
            case .success:
                // Happy smiling arches
                if isBlinking {
                    let pillRect = CGRect(x: -wScaled / 2, y: -hScaled / 2, width: wScaled, height: hScaled)
                    NSBezierPath(roundedRect: pillRect, xRadius: rScaled, yRadius: rScaled).fill()
                } else {
                    let arc = NSBezierPath()
                    arc.lineWidth = 5.4 * s * scaleFactor
                    arc.lineCapStyle = .round
                    let span = 6.8 * s * scaleFactor
                    let lift = 7.4 * s * scaleFactor
                    arc.move(to: CGPoint(x: -span, y: -2.2 * s))
                    arc.curve(
                        to: CGPoint(x: span, y: -2.2 * s),
                        controlPoint1: CGPoint(x: -span * 0.45, y: lift),
                        controlPoint2: CGPoint(x: span * 0.45, y: lift)
                    )
                    arc.stroke()
                }

            case .error:
                // Angry inward-slanted brow eyes (\ /)
                let aw = 10.6 * s * scaleFactor
                let ah = max(2.4 * s, 14.5 * s * openness * scaleFactor)
                let br = min(aw, ah) * 0.45
                let outerTopY = ah * 0.52
                let innerTopY = isBlinking ? ah * 0.15 : ah * 0.05
                let leftTopY = (idx == 0) ? outerTopY : innerTopY
                let rightTopY = (idx == 0) ? innerTopY : outerTopY
                let botY = -ah * 0.48

                let angry = NSBezierPath()
                angry.move(to: CGPoint(x: -aw / 2, y: leftTopY))
                angry.line(to: CGPoint(x: aw / 2, y: rightTopY))
                angry.line(to: CGPoint(x: aw / 2, y: botY + br))
                angry.appendArc(withCenter: CGPoint(x: aw / 2 - br, y: botY + br), radius: br, startAngle: 0, endAngle: -90, clockwise: true)
                angry.line(to: CGPoint(x: -aw / 2 + br, y: botY))
                angry.appendArc(withCenter: CGPoint(x: -aw / 2 + br, y: botY + br), radius: br, startAngle: -90, endAngle: -180, clockwise: true)
                angry.close()
                angry.fill()

            case .running:
                // Focused cyan-teal pill eyes pulsing gently while command runs
                let pulse = 0.72 + 0.28 * CGFloat(0.5 + 0.5 * sin((now - startTime) * 5.2))
                let rw = wScaled * 1.06
                let rh = max(2.4 * s, hScaled * 0.78 * pulse)
                let rr = min(rw, rh) / 2.0
                let pillRect = CGRect(x: -rw / 2, y: -rh / 2, width: rw, height: rh)
                NSBezierPath(roundedRect: pillRect, xRadius: rr, yRadius: rr).fill()

            case .ignored:
                // Deadpan "whatever" flat-top half-lidded eyes
                let mw = 11.2 * s * scaleFactor
                let mh = max(2.2 * s, 10.5 * s * openness * scaleFactor)
                let br = min(mw, mh) * 0.48
                let topY = mh * 0.22
                let botY = -mh * 0.65

                let meh = NSBezierPath()
                meh.move(to: CGPoint(x: -mw / 2, y: topY))
                meh.line(to: CGPoint(x: mw / 2, y: topY))
                meh.line(to: CGPoint(x: mw / 2, y: botY + br))
                meh.appendArc(withCenter: CGPoint(x: mw / 2 - br, y: botY + br), radius: br, startAngle: 0, endAngle: -90, clockwise: true)
                meh.line(to: CGPoint(x: -mw / 2 + br, y: botY))
                meh.appendArc(withCenter: CGPoint(x: -mw / 2 + br, y: botY + br), radius: br, startAngle: -90, endAngle: -180, clockwise: true)
                meh.close()
                meh.fill()

            default:
                // Normal / Copied / Paused (black eyes on white dome)
                let pillRect = CGRect(x: -wScaled / 2, y: -hScaled / 2, width: wScaled, height: hScaled)
                NSBezierPath(roundedRect: pillRect, xRadius: rScaled, yRadius: rScaled).fill()
            }

            ctx.restoreGState()
        }

        ctx.restoreGState()
    }
}

func renderAIMarkdown(_ raw: String) -> NSAttributedString {
    let baseFont = NSFont.systemFont(ofSize: 12.5, weight: .regular)
    let boldFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    let italicFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
    let monoFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    let codeBg = NSColor.labelColor.withAlphaComponent(0.07)

    let out = NSMutableAttributedString()
    let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

    func appendInline(_ text: String, base: NSFont, color: NSColor) {
        let chars = Array(text)
        var i = 0
        var buf = ""

        func flushPlain() {
            if !buf.isEmpty {
                out.append(NSAttributedString(string: buf, attributes: [.font: base, .foregroundColor: color]))
                buf = ""
            }
        }

        while i < chars.count {
            if i + 1 < chars.count && chars[i] == "*" && chars[i + 1] == "*" {
                if let end = (i + 2 ..< chars.count - 1).first(where: { chars[$0] == "*" && chars[$0 + 1] == "*" }) {
                    flushPlain()
                    let inner = String(chars[(i + 2)..<end])
                    let bFont = NSFont.systemFont(ofSize: base.pointSize, weight: .bold)
                    out.append(NSAttributedString(string: inner, attributes: [.font: bFont, .foregroundColor: color]))
                    i = end + 2
                    continue
                }
            }
            if chars[i] == "`" {
                if let end = (i + 1 ..< chars.count).first(where: { chars[$0] == "`" }) {
                    flushPlain()
                    let inner = String(chars[(i + 1)..<end])
                    out.append(NSAttributedString(string: " \(inner) ", attributes: [
                        .font: monoFont,
                        .foregroundColor: NSColor.labelColor,
                        .backgroundColor: codeBg
                    ]))
                    i = end + 1
                    continue
                }
            }
            if chars[i] == "*" && !(i + 1 < chars.count && chars[i + 1] == "*") {
                if let end = (i + 1 ..< chars.count).first(where: { chars[$0] == "*" }) {
                    flushPlain()
                    let inner = String(chars[(i + 1)..<end])
                    let iFont = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
                    out.append(NSAttributedString(string: inner, attributes: [.font: iFont, .foregroundColor: color]))
                    i = end + 1
                    continue
                }
            }
            buf.append(chars[i])
            i += 1
        }
        flushPlain()
    }

    var inCodeBlock = false
    var firstLine = true

    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") {
            inCodeBlock.toggle()
            continue
        }

        if !firstLine {
            out.append(NSAttributedString(string: "\n", attributes: [.font: baseFont]))
        }
        firstLine = false

        if inCodeBlock {
            let pStyle = NSMutableParagraphStyle()
            pStyle.firstLineHeadIndent = 10
            pStyle.headIndent = 10
            pStyle.lineSpacing = 2
            out.append(NSAttributedString(string: line, attributes: [
                .font: monoFont,
                .foregroundColor: NSColor.labelColor,
                .backgroundColor: codeBg,
                .paragraphStyle: pStyle
            ]))
            continue
        }

        if trimmed.isEmpty {
            continue
        }

        let pStyle = NSMutableParagraphStyle()
        pStyle.lineSpacing = 3
        pStyle.paragraphSpacing = 3

        if trimmed.hasPrefix("### ") {
            pStyle.paragraphSpacingBefore = 5
            let content = String(trimmed.dropFirst(4))
            let startIdx = out.length
            appendInline(content, base: NSFont.systemFont(ofSize: 13, weight: .semibold), color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("## ") {
            pStyle.paragraphSpacingBefore = 7
            let content = String(trimmed.dropFirst(3))
            let startIdx = out.length
            appendInline(content, base: NSFont.systemFont(ofSize: 14, weight: .bold), color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("# ") {
            pStyle.paragraphSpacingBefore = 8
            let content = String(trimmed.dropFirst(2))
            let startIdx = out.length
            appendInline(content, base: NSFont.systemFont(ofSize: 15.5, weight: .bold), color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("> ") {
            pStyle.firstLineHeadIndent = 12
            pStyle.headIndent = 12
            let content = String(trimmed.dropFirst(2))
            let startIdx = out.length
            appendInline(content, base: italicFont, color: .secondaryLabelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [x] ") {
            pStyle.firstLineHeadIndent = 2
            pStyle.headIndent = 18
            let content = String(trimmed.dropFirst(6))
            let startIdx = out.length
            out.append(NSAttributedString(string: "☑ ", attributes: [.font: boldFont, .foregroundColor: NSColor.systemGreen]))
            appendInline(content, base: baseFont, color: .secondaryLabelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
            pStyle.firstLineHeadIndent = 2
            pStyle.headIndent = 18
            let content = String(trimmed.dropFirst(6))
            let startIdx = out.length
            out.append(NSAttributedString(string: "☐ ", attributes: [.font: boldFont, .foregroundColor: NSColor.controlAccentColor]))
            appendInline(content, base: baseFont, color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            pStyle.firstLineHeadIndent = 4
            pStyle.headIndent = 16
            let content = String(trimmed.dropFirst(2))
            let startIdx = out.length
            out.append(NSAttributedString(string: "•  ", attributes: [.font: boldFont, .foregroundColor: NSColor.secondaryLabelColor]))
            appendInline(content, base: baseFont, color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if let numRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
            pStyle.firstLineHeadIndent = 4
            pStyle.headIndent = 18
            let prefix = String(trimmed[numRange])
            let content = String(trimmed[numRange.upperBound...])
            let startIdx = out.length
            out.append(NSAttributedString(string: prefix, attributes: [.font: boldFont, .foregroundColor: NSColor.secondaryLabelColor]))
            appendInline(content, base: baseFont, color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else {
            let startIdx = out.length
            appendInline(trimmed, base: baseFont, color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        }
    }

    return out
}

final class AutoSizingMarkdownTextView: NSTextView {
    private static let inlineBoldRx = try? NSRegularExpression(pattern: #"\*\*([^\*\n]+)\*\*"#)
    private static let inlineCodeRx = try? NSRegularExpression(pattern: #"`([^`\n]+)`"#)
    private static let inlineItalRx = try? NSRegularExpression(pattern: #"(?<!\*)\*([^\*\n]+)\*(?!\*)"#)

    var onDebouncedEdit: ((String) -> Void)?
    private var lastLayoutWidth: CGFloat = 0
    private var saveWorkItem: DispatchWorkItem?
    private var isStyling = false

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        commonInit()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        isEditable = true
        isSelectable = true
        isRichText = false
        allowsUndo = true
        drawsBackground = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        textContainer?.widthTracksTextView = true
        textContainer?.lineFragmentPadding = 0
        textContainerInset = NSSize(width: 0, height: 4)
        font = NSFont.systemFont(ofSize: 13, weight: .regular)
        textColor = .labelColor
        setContentHuggingPriority(.defaultHigh, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    override var intrinsicContentSize: NSSize {
        guard let lm = layoutManager, let tc = textContainer else {
            return super.intrinsicContentSize
        }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let h = max(48, ceil(used.height + textContainerInset.height * 2 + 6))
        return NSSize(width: NSView.noIntrinsicMetric, height: h)
    }

    override func layout() {
        super.layout()
        if abs(bounds.width - lastLayoutWidth) > 0.5 && bounds.width > 10 {
            lastLayoutWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    func setMarkdownText(_ text: String) {
        if string != text {
            string = text
        }
        applyLiveMarkdownStyling()
        invalidateIntrinsicContentSize()
    }

    override func didChangeText() {
        super.didChangeText()
        applyLiveMarkdownStyling()
        invalidateIntrinsicContentSize()

        saveWorkItem?.cancel()
        let latest = string
        let work = DispatchWorkItem { [weak self] in
            self?.onDebouncedEdit?(latest)
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func applyLiveMarkdownStyling() {
        guard !isStyling, let ts = textStorage else { return }
        isStyling = true
        let fullText = ts.string
        let ns = fullText as NSString
        guard ns.length > 0 else { isStyling = false; return }

        let baseFont = NSFont.systemFont(ofSize: 13, weight: .regular)
        let boldFont = NSFont.systemFont(ofSize: 13, weight: .bold)
        let italicFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
        let monoFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let codeBg = NSColor.labelColor.withAlphaComponent(0.065)

        let defaultPara = NSMutableParagraphStyle()
        defaultPara.lineSpacing = 3.5
        defaultPara.paragraphSpacing = 4

        ts.beginEditing()
        ts.setAttributes([
            .font: baseFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: defaultPara
        ], range: NSRange(location: 0, length: ns.length))

        var inCodeFence = false
        var pos = 0
        while pos < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: pos, length: 0))
            let line = ns.substring(with: lineRange)
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                ts.addAttributes([
                    .font: monoFont,
                    .foregroundColor: NSColor.tertiaryLabelColor
                ], range: lineRange)
                pos = NSMaxRange(lineRange)
                continue
            }

            if inCodeFence {
                ts.addAttributes([
                    .font: monoFont,
                    .foregroundColor: NSColor.labelColor,
                    .backgroundColor: codeBg
                ], range: lineRange)
                pos = NSMaxRange(lineRange)
                continue
            }

            if trimmed.hasPrefix("### ") {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 3
                p.paragraphSpacingBefore = 6
                p.paragraphSpacing = 3
                ts.addAttributes([
                    .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: p
                ], range: lineRange)
            } else if trimmed.hasPrefix("## ") {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 3
                p.paragraphSpacingBefore = 8
                p.paragraphSpacing = 4
                ts.addAttributes([
                    .font: NSFont.systemFont(ofSize: 15, weight: .bold),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: p
                ], range: lineRange)
            } else if trimmed.hasPrefix("# ") {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 3
                p.paragraphSpacingBefore = 10
                p.paragraphSpacing = 5
                ts.addAttributes([
                    .font: NSFont.systemFont(ofSize: 17, weight: .bold),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: p
                ], range: lineRange)
            } else if trimmed.hasPrefix("> ") {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 3.5
                p.firstLineHeadIndent = 12
                p.headIndent = 12
                ts.addAttributes([
                    .font: italicFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: p
                ], range: lineRange)
            }

            // Inline **bold**, `code`, and *italic* within the line (hoisted static regexes)
            if let boldRx = Self.inlineBoldRx {
                for m in boldRx.matches(in: fullText, range: lineRange) {
                    ts.addAttribute(.font, value: boldFont, range: m.range(at: 1))
                }
            }
            if let codeRx = Self.inlineCodeRx {
                for m in codeRx.matches(in: fullText, range: lineRange) {
                    ts.addAttributes([
                        .font: monoFont,
                        .backgroundColor: codeBg
                    ], range: m.range)
                }
            }
            if let italRx = Self.inlineItalRx {
                for m in italRx.matches(in: fullText, range: lineRange) {
                    ts.addAttribute(.font, value: italicFont, range: m.range(at: 1))
                }
            }

            pos = NSMaxRange(lineRange)
        }

        ts.endEditing()
        isStyling = false
    }
}

final class EditableTitleField: NSTextField, NSTextFieldDelegate {
    var onDebouncedTitle: ((String) -> Void)?
    private var saveWork: DispatchWorkItem?

    func enableLiveSave(_ handler: @escaping (String) -> Void) {
        self.onDebouncedTitle = handler
        self.isEditable = true
        self.isBordered = false
        self.drawsBackground = false
        self.focusRingType = .none
        self.delegate = self
    }

    func controlTextDidChange(_ obj: Notification) {
        saveWork?.cancel()
        let val = stringValue
        let work = DispatchWorkItem { [weak self] in
            self?.onDebouncedTitle?(val)
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
}

final class DashboardPageController: NSObject {
    let view = NSView()
    weak var menuController: MenuBarController?
    var onOpenActivity: (() -> Void)?
    var onOpenProjects: (() -> Void)?

    private var titleLbl: NSTextField!
    private var subLbl: NSTextField!
    private var workspacePopup: NSPopUpButton!
    private var scroll: NSScrollView!
    private var stack: NSStackView!

    private var bottomDock: NSBox!
    private var domeBotView: AIDomeBotView!
    private var domeHeadlineLabel: NSTextField!
    private var domeSubtitleLabel: NSTextField!
    private var editingPlanId: String?

    init(menuController: MenuBarController?) {
        self.menuController = menuController
        super.init()
        setupUI()
    }

    private func setupUI() {
        let headerRow = NSStackView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 10
        headerRow.setContentHuggingPriority(.required, for: .vertical)
        headerRow.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2
        titleStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        titleLbl = NSTextField(labelWithString: "Dashboard")
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        subLbl = NSTextField(labelWithString: "")
        subLbl.font = NSFont.systemFont(ofSize: 12.5)
        subLbl.textColor = .secondaryLabelColor
        subLbl.lineBreakMode = .byTruncatingTail
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(spacer)

        workspacePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        workspacePopup.controlSize = .small
        workspacePopup.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        workspacePopup.target = self
        workspacePopup.action = #selector(onProjectChanged(_:))
        headerRow.addArrangedSubview(workspacePopup)

        let pane = makeScrollableStackPane()
        scroll = pane.scroll
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack = pane.stack
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 20, bottom: 20, right: 20)
        stack.spacing = 12

        // Bottom-Docked Grok-Style Dome Bar
        bottomDock = NSBox()
        bottomDock.boxType = .custom
        bottomDock.cornerRadius = 0
        bottomDock.borderWidth = 0
        bottomDock.contentViewMargins = .zero
        bottomDock.translatesAutoresizingMaskIntoConstraints = false

        let dockSep = NSBox()
        dockSep.boxType = .separator
        dockSep.translatesAutoresizingMaskIntoConstraints = false

        domeBotView = AIDomeBotView(frame: NSRect(x: 0, y: 0, width: 144, height: 84))
        domeBotView.translatesAutoresizingMaskIntoConstraints = false
        domeBotView.widthAnchor.constraint(equalToConstant: 144).isActive = true
        domeBotView.heightAnchor.constraint(equalToConstant: 84).isActive = true
        domeBotView.onTap = { [weak self] in
            self?.menuController?.onDumpSrc()
        }
        domeBotView.toolTip = L10n.t("Click to Share Files (⌘⇧D)", "Cliquer pour partager des fichiers (⌘⇧D)")

        let dockInfoCol = NSStackView()
        dockInfoCol.translatesAutoresizingMaskIntoConstraints = false
        dockInfoCol.orientation = .vertical
        dockInfoCol.alignment = .leading
        dockInfoCol.spacing = 4
        dockInfoCol.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        domeHeadlineLabel = NSTextField(labelWithString: "")
        domeHeadlineLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        domeHeadlineLabel.lineBreakMode = .byTruncatingTail
        domeHeadlineLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        dockInfoCol.addArrangedSubview(domeHeadlineLabel)

        domeSubtitleLabel = NSTextField(labelWithString: "")
        domeSubtitleLabel.font = NSFont.systemFont(ofSize: 12)
        domeSubtitleLabel.textColor = .secondaryLabelColor
        domeSubtitleLabel.lineBreakMode = .byTruncatingTail
        domeSubtitleLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        dockInfoCol.addArrangedSubview(domeSubtitleLabel)

        if let dc = bottomDock.contentView {
            dc.addSubview(dockInfoCol)
            dc.addSubview(domeBotView)
            dc.addSubview(dockSep)
            NSLayoutConstraint.activate([
                dockSep.topAnchor.constraint(equalTo: dc.topAnchor),
                dockSep.leadingAnchor.constraint(equalTo: dc.leadingAnchor),
                dockSep.trailingAnchor.constraint(equalTo: dc.trailingAnchor),

                domeBotView.trailingAnchor.constraint(equalTo: dc.trailingAnchor),
                domeBotView.bottomAnchor.constraint(equalTo: dc.bottomAnchor),
                domeBotView.topAnchor.constraint(equalTo: dc.topAnchor, constant: 1),

                dockInfoCol.leadingAnchor.constraint(equalTo: dc.leadingAnchor, constant: 24),
                dockInfoCol.trailingAnchor.constraint(equalTo: domeBotView.leadingAnchor, constant: -12),
                dockInfoCol.centerYAnchor.constraint(equalTo: dc.centerYAnchor)
            ])
        }

        view.addSubview(headerRow)
        view.addSubview(scroll)
        view.addSubview(bottomDock)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            scroll.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomDock.topAnchor),

            bottomDock.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomDock.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomDock.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bottomDock.heightAnchor.constraint(equalToConstant: 85)
        ])

        applyDockAppearance()
    }

    private func applyDockAppearance() {
        let light = isLightThemeActive()
        bottomDock.fillColor = light
            ? NSColor.white.withAlphaComponent(0.92)
            : NSColor.controlBackgroundColor.withAlphaComponent(0.72)
    }

    func updateState(_ state: RouterState) {
        applyDockAppearance()
        domeBotView.routerState = state
        let copy = domeStatusCopy(for: state)
        domeHeadlineLabel.stringValue = copy.headline
        domeSubtitleLabel.stringValue = copy.subtitle
    }

    private func domeStatusCopy(for state: RouterState) -> (headline: String, subtitle: String) {
        let ws = WorkspaceStore.shared.activeWorkspace
        let activePlan = ws.flatMap { PlanStore.shared.activePlan(for: $0.path) }

        switch state {
        case .normal:
            if let plan = activePlan {
                let prog = plan.tasks.isEmpty ? "" : " (\(plan.doneCount)/\(plan.tasks.count))"
                return (
                    L10n.t("Plan: \(plan.title)\(prog)", "Plan : \(plan.title)\(prog)"),
                    L10n.t("Watching clipboard · copy AI output with @@plan, @@plan-edit, or @@plan-insert.", "Écoute active · utilisez @@plan, @@plan-edit ou @@plan-insert.")
                )
            }
            if let name = ws?.name {
                return (
                    L10n.t("Watching Clipboard for \(name)", "Écoute active pour \(name)"),
                    L10n.t("Copy from any AI to update files/plans, or click the dome to share files.", "Copiez depuis une IA ou cliquez sur le dôme pour partager.")
                )
            }
            return (
                L10n.t("AI Bridge Ready", "Pont IA prêt"),
                L10n.t("Open Projects to connect your first folder or Obsidian vault.", "Ouvrez Projets pour connecter un dossier.")
            )
        case .paused:
            return (
                L10n.t("Standing By (Paused)", "En pause"),
                L10n.t("Clipboard monitoring is paused. Resume anytime from Settings or the menu bar.", "Surveillance en pause. Réactivez dans Réglages.")
            )
        case .running:
            let activeCmd = (menuController?.runningSummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !activeCmd.isEmpty {
                return (
                    L10n.t("Running: \(activeCmd)", "Exécution : \(activeCmd)"),
                    L10n.t("Processing in background… wait for the pulse to finish.", "Traitement en cours… patientez pendant le clignotement.")
                )
            }
            return (
                L10n.t("Thinking & Processing…", "Traitement en cours…"),
                L10n.t("Running clipboard commands in the background.", "Exécution des commandes en arrière-plan.")
            )
        case .success:
            return (
                L10n.t("Updated Workspace!", "Espace mis à jour !"),
                L10n.t("Files or plans saved cleanly from your clipboard.", "Fichiers ou plans enregistrés.")
            )
        case .copied:
            return (
                L10n.t("Copied Context for AI", "Copié pour l'IA"),
                L10n.t("Ready to paste into Claude, Grok, Gemini, or ChatGPT.", "Prêt à coller dans Claude, Grok, Gemini ou ChatGPT.")
            )
        case .error:
            return (
                L10n.t("Action Needs Attention", "Vérification requise"),
                L10n.t("Open Activity to inspect what failed.", "Ouvrez Activité pour voir le détail.")
            )
        case .ignored:
            return (
                L10n.t("Regular Copy Ignored", "Copie normale ignorée"),
                L10n.t("No @@ instructions found in that clipboard copy.", "Aucune instruction @@ détectée.")
            )
        }
    }

    func reload() {
        titleLbl.stringValue = L10n.t("Dashboard", "Tableau de bord")
        subLbl.stringValue = L10n.t(
            "Plans, breakdowns, and diagrams shared across AI conversations.",
            "Plans, réflexions et diagrammes partagés au fil des conversations IA."
        )

        reloadWorkspacePopup()
        updateState(menuController?.blobState ?? .normal)

        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        guard let root = menuController?.root else {
            let eStack = NSStackView()
            eStack.orientation = .vertical
            eStack.alignment = .centerX
            eStack.spacing = 12
            eStack.edgeInsets = NSEdgeInsets(top: 32, left: 26, bottom: 32, right: 26)
            if let ico = makeSymbol("folder.badge.plus", pointSize: 36, weight: .regular, color: .controlAccentColor) {
                eStack.addArrangedSubview(NSImageView(image: ico))
            }
            let msg = NSTextField(labelWithString: L10n.t(
                "Connect a workspace folder to start using Plans",
                "Connectez un dossier pour utiliser les Plans"
            ))
            msg.font = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
            let pickBtn = makeActionButton(L10n.t("Open Projects", "Ouvrir Projets"), symbol: "folder", accent: true) { [weak self] in
                self?.onOpenProjects?()
            }
            eStack.addArrangedSubview(msg)
            eStack.addArrangedSubview(pickBtn)
            let card = makeGlassCardBox(highlighted: false, innerStack: eStack)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
            return
        }

        buildPlansSection(root: root, fullMode: true)
    }

    private enum MarkdownUIBlock {
        case prose(String)
        case checkbox(lineIndex: Int, done: Bool, text: String)
        case code(lang: String, body: String)
        case actions(raw: String)
        case details(summary: String, body: String)
        case divider
        case mermaid(source: String)
        case chart(source: String)
        case callout(kind: String, body: String)
        case table(headers: [String], rows: [[String]])
    }

    private func parseMarkdownUIBlocks(_ raw: String) -> [MarkdownUIBlock] {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownUIBlock] = []
        var proseBuf: [String] = []

        func flushProse() {
            let joined = proseBuf.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty {
                blocks.append(.prose(joined))
            }
            proseBuf.removeAll()
        }

        let checkRx = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s*\[([ xX✓])\]\s*(.+)$"#)
        let calloutRx = try! NSRegularExpression(pattern: #"^\s*>\s*\[!([A-Za-z]+)\]\s*(.*)$"#)
        let tableSepRx = try! NSRegularExpression(pattern: #"^\s*\|?(?:\s*:?-{2,}:?\s*\|)+\s*(?:\s*:?-{2,}:?\s*\|?)?\s*$"#)
        let dividerRx = try! NSRegularExpression(pattern: #"^\s*(?:---+|\*\*\*+|___+)\s*$"#)
        let summaryRx = try! NSRegularExpression(pattern: #"^\s*<summary>(.*?)</summary>\s*$"#, options: [.caseInsensitive])

        func splitTableRow(_ line: String) -> [String] {
            var s = line.trimmingCharacters(in: .whitespaces)
            if s.hasPrefix("|") { s.removeFirst() }
            if s.hasSuffix("|") { s.removeLast() }
            return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Fenced code / Chart / Mermaid / Actions button strip
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushProse()
                let markerChar = trimmed.hasPrefix("```") ? "`" : "~"
                let lang = trimmed.drop(while: { String($0) == markerChar }).trimmingCharacters(in: .whitespaces).lowercased()
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(String(repeating: markerChar, count: 3)) {
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                let body = codeLines.joined(separator: "\n")
                if lang == "mermaid" {
                    blocks.append(.mermaid(source: body))
                } else if lang == "chart" || lang == "charts" {
                    blocks.append(.chart(source: body))
                } else if lang == "actions" || lang == "buttons" {
                    blocks.append(.actions(raw: body))
                } else {
                    blocks.append(.code(lang: lang, body: body))
                }
                i += 1
                continue
            }

            // 2. Collapsible <details><summary>...</summary>...</details>
            if trimmed.lowercased().hasPrefix("<details") {
                flushProse()
                var summaryText = L10n.t("Details", "Détails")
                var innerLines: [String] = []
                i += 1
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    if lt.lowercased().hasPrefix("</details>") {
                        i += 1
                        break
                    }
                    let lns = lt as NSString
                    if innerLines.isEmpty, let sm = summaryRx.firstMatch(in: lt, range: NSRange(location: 0, length: lns.length)) {
                        summaryText = lns.substring(with: sm.range(at: 1)).trimmingCharacters(in: .whitespaces)
                    } else {
                        innerLines.append(lines[i])
                    }
                    i += 1
                }
                blocks.append(.details(summary: summaryText, body: innerLines.joined(separator: "\n")))
                continue
            }

            // 3. Horizontal divider (--- / ***)
            let ns = line as NSString
            if dividerRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                flushProse()
                blocks.append(.divider)
                i += 1
                continue
            }

            // 4. Callout block (> [!NOTE], > [!TIP], > [!WARNING], > [!IMPORTANT], > [!IDEA])
            if let cm = calloutRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                flushProse()
                let kind = ns.substring(with: cm.range(at: 1)).uppercased()
                let firstRest = ns.substring(with: cm.range(at: 2)).trimmingCharacters(in: .whitespaces)
                var cLines: [String] = firstRest.isEmpty ? [] : [firstRest]
                i += 1
                while i < lines.count {
                    let nextT = lines[i].trimmingCharacters(in: .whitespaces)
                    if nextT.hasPrefix(">") {
                        var stripped = String(nextT.dropFirst())
                        if stripped.hasPrefix(" ") { stripped.removeFirst() }
                        cLines.append(stripped)
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.callout(kind: kind, body: cLines.joined(separator: "\n")))
                continue
            }

            // 5. Markdown Table
            if line.contains("|"), i + 1 < lines.count {
                let nextLine = lines[i + 1]
                if tableSepRx.firstMatch(in: nextLine, range: NSRange(location: 0, length: (nextLine as NSString).length)) != nil {
                    flushProse()
                    let headers = splitTableRow(line)
                    var rows: [[String]] = []
                    i += 2
                    while i < lines.count && lines[i].contains("|") && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        rows.append(splitTableRow(lines[i]))
                        i += 1
                    }
                    blocks.append(.table(headers: headers, rows: rows))
                    continue
                }
            }

            // 6. Interactive Checkbox line
            if let km = checkRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                flushProse()
                let mark = ns.substring(with: km.range(at: 1))
                let done = (mark.lowercased() == "x" || mark == "✓")
                let text = ns.substring(with: km.range(at: 2)).trimmingCharacters(in: .whitespaces)
                blocks.append(.checkbox(lineIndex: i, done: done, text: text))
                i += 1
                continue
            }

            proseBuf.append(line)
            i += 1
        }
        flushProse()
        return blocks
    }

    private func makeRenderedMarkdownView(_ markdown: String, placeholder: String) -> NSTextField {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        let lbl = NSTextField(wrappingLabelWithString: "")
        if trimmed.isEmpty {
            lbl.attributedStringValue = NSAttributedString(
                string: placeholder,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13),
                    .foregroundColor: NSColor.tertiaryLabelColor
                ]
            )
        } else {
            lbl.attributedStringValue = renderAIMarkdown(trimmed)
        }
        lbl.isEditable = false
        lbl.isSelectable = true
        lbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        return lbl
    }

    private func makeCalloutView(kind: String, body: String) -> NSBox {
        let (symbol, color, title): (String, NSColor, String) = {
            switch kind {
            case "TIP", "IDEA":        return ("lightbulb.fill", ChartPalette.teal, kind.capitalized)
            case "WARNING", "CAUTION": return ("exclamationmark.triangle.fill", ChartPalette.amber, kind.capitalized)
            case "IMPORTANT":          return ("exclamationmark.circle.fill", ChartPalette.violet, "Important")
            case "DANGER", "ERROR":    return ("xmark.octagon.fill", ChartPalette.rose, kind.capitalized)
            default:                   return ("info.circle.fill", ChartPalette.indigo, kind.capitalized)
            }
        }()

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 14)

        let hdr = NSStackView()
        hdr.orientation = .horizontal
        hdr.spacing = 6
        hdr.alignment = .centerY
        if let ico = makeSymbol(symbol, pointSize: 13, weight: .semibold, color: color) {
            hdr.addArrangedSubview(NSImageView(image: ico))
        }
        let tLbl = NSTextField(labelWithString: title)
        tLbl.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        tLbl.textColor = color
        hdr.addArrangedSubview(tLbl)
        stack.addArrangedSubview(hdr)

        if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let bLbl = makeRenderedMarkdownView(body, placeholder: "")
            stack.addArrangedSubview(bLbl)
            bLbl.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -30).isActive = true
        }

        let stripe = NSView()
        stripe.wantsLayer = true
        stripe.layer?.backgroundColor = color.withAlphaComponent(0.85).cgColor
        stripe.translatesAutoresizingMaskIntoConstraints = false

        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 11
        box.contentViewMargins = .zero
        box.fillColor = color.withAlphaComponent(isLightThemeActive() ? 0.075 : 0.13)
        box.borderColor = color.withAlphaComponent(0.24)
        box.borderWidth = 0.75
        box.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let c = box.contentView {
            c.addSubview(stripe)
            c.addSubview(stack)
            NSLayoutConstraint.activate([
                stripe.topAnchor.constraint(equalTo: c.topAnchor),
                stripe.bottomAnchor.constraint(equalTo: c.bottomAnchor),
                stripe.leadingAnchor.constraint(equalTo: c.leadingAnchor),
                stripe.widthAnchor.constraint(equalToConstant: 4),

                stack.topAnchor.constraint(equalTo: c.topAnchor),
                stack.leadingAnchor.constraint(equalTo: c.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: c.trailingAnchor),
                stack.bottomAnchor.constraint(equalTo: c.bottomAnchor)
            ])
        }
        return box
    }

    private func buildRunnableCommand(lang: String, body: String) -> String? {
        let lower = lang.lowercased()
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch lower {
        case "sh", "bash", "zsh", "shell", "fish", "cmd", "terminal", "console":
            return body
        case "python", "python3", "py":
            return "python3 - <<'CLIPDUMP_PY_EOF'\n\(body)\nCLIPDUMP_PY_EOF"
        case "node", "js", "javascript":
            return "node - <<'CLIPDUMP_JS_EOF'\n\(body)\nCLIPDUMP_JS_EOF"
        case "swift":
            return "swift - <<'CLIPDUMP_SWIFT_EOF'\n\(body)\nCLIPDUMP_SWIFT_EOF"
        case "ruby", "rb":
            return "ruby - <<'CLIPDUMP_RB_EOF'\n\(body)\nCLIPDUMP_RB_EOF"
        default:
            return nil
        }
    }

    private func executePlanCommand(
        _ command: String,
        isTerminal: Bool = false,
        onStatus: ((String, NSColor, String?) -> Void)? = nil
    ) {
        guard let root = menuController?.root else {
            onStatus?(L10n.t("No active workspace", "Aucun espace actif"), .systemRed, nil)
            return
        }
        let auth = authorizeCommand(command: command, root: root, isTerminal: isTerminal, allowInteractivePrompt: true)
        guard auth.allowed else {
            onStatus?(auth.reason, .systemOrange, nil)
            return
        }
        if isTerminal {
            let termPref = CommandSettingsStore.shared.settings.terminalApp
            let res = launchCommandInTerminal(root: root, command: command, preference: termPref)
            onStatus?(
                res.ok ? L10n.t("Opened in \(res.appName)", "Ouvert dans \(res.appName)") : res.error,
                res.ok ? .systemGreen : .systemRed,
                nil
            )
            menuController?.setRouterState(res.ok ? .success : .error, holdDuration: 1.2)
            return
        }

        let cmdOneLine = command.replacingOccurrences(of: "\n", with: " ; ").trimmingCharacters(in: .whitespaces)
        menuController?.runningSummary = String(cmdOneLine.prefix(64))
        menuController?.setRouterState(.running, holdDuration: 60)
        onStatus?(L10n.t("Running…", "Exécution…"), .controlAccentColor, nil)
        let started = CACurrentMediaTime()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = runHeadlessCommand(root: root, command: command, timeout: 60)
            let elapsedMs = Int((CACurrentMediaTime() - started) * 1000)
            DispatchQueue.main.async {
                let ok = !res.timedOut && res.exitCode == 0
                let statusText = res.timedOut
                    ? L10n.t("Timed out (60s)", "Expiré (60s)")
                    : "\(L10n.t("Exit", "Code")) \(res.exitCode) · \(elapsedMs)ms"
                onStatus?(statusText, ok ? .systemGreen : .systemRed, res.output.isEmpty ? L10n.t("(no output)", "(aucune sortie)") : res.output)
                self?.menuController?.setRouterState(ok ? .success : .error, holdDuration: 1.4)
            }
        }
    }

    private func makeCodeBlockCard(lang: String, body: String) -> NSBox {
        let runnableCmd = buildRunnableCommand(lang: lang, body: body)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 10, right: 12)

        let top = NSStackView()
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 6
        let langLbl = NSTextField(labelWithString: lang.isEmpty ? "CODE" : lang.uppercased())
        langLbl.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        langLbl.textColor = runnableCmd != nil ? ChartPalette.teal : .secondaryLabelColor
        top.addArrangedSubview(langLbl)
        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        top.addArrangedSubview(sp)

        // Inline collapsible output drawer (shown after Run ▶)
        let outputWrap = NSStackView()
        outputWrap.orientation = .vertical
        outputWrap.alignment = .leading
        outputWrap.spacing = 4
        outputWrap.isHidden = true

        let outSep = NSBox(); outSep.boxType = .separator; outSep.translatesAutoresizingMaskIntoConstraints = false
        outputWrap.addArrangedSubview(outSep)
        outSep.widthAnchor.constraint(equalTo: outputWrap.widthAnchor).isActive = true

        let outHeader = NSStackView()
        outHeader.orientation = .horizontal
        outHeader.alignment = .centerY
        outHeader.spacing = 6

        let outDot = NSView()
        outDot.wantsLayer = true
        outDot.layer?.cornerRadius = 3.5
        outDot.translatesAutoresizingMaskIntoConstraints = false
        outDot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        outDot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        outHeader.addArrangedSubview(outDot)

        let outStatusLbl = NSTextField(labelWithString: "")
        outStatusLbl.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        outStatusLbl.textColor = .secondaryLabelColor
        outHeader.addArrangedSubview(outStatusLbl)

        let outSp = NSView(); outSp.setContentHuggingPriority(.init(1), for: .horizontal)
        outHeader.addArrangedSubview(outSp)

        var lastOutputText = ""
        let copyOutBtn = makeActionButton(L10n.t("Copy", "Copier"), symbol: "doc.on.doc", controlSize: .small) { [weak self] in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(lastOutputText, forType: .string)
            pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            self?.menuController?.syncPasteboardSnapshot()
            self?.menuController?.setRouterState(.copied, holdDuration: 1.0)
        }
        copyOutBtn.isBordered = false
        outHeader.addArrangedSubview(copyOutBtn)

        let closeOutBtn = makeActionButton("", symbol: "xmark", controlSize: .small) {
            outputWrap.isHidden = true
        }
        closeOutBtn.isBordered = false
        closeOutBtn.toolTip = L10n.t("Hide output", "Masquer la sortie")
        outHeader.addArrangedSubview(closeOutBtn)

        outputWrap.addArrangedSubview(outHeader)
        outHeader.widthAnchor.constraint(equalTo: outputWrap.widthAnchor).isActive = true

        let outScroll = NSScrollView()
        outScroll.translatesAutoresizingMaskIntoConstraints = false
        outScroll.hasVerticalScroller = true
        outScroll.hasHorizontalScroller = true
        outScroll.autohidesScrollers = true
        outScroll.drawsBackground = true
        outScroll.backgroundColor = NSColor.labelColor.withAlphaComponent(isLightThemeActive() ? 0.045 : 0.14)
        outScroll.borderType = .bezelBorder
        outScroll.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let outTV = NSTextView()
        outTV.isEditable = false
        outTV.isSelectable = true
        outTV.drawsBackground = false
        outTV.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        outTV.textColor = .labelColor
        outTV.textContainerInset = NSSize(width: 8, height: 6)
        outTV.isVerticallyResizable = true
        outTV.isHorizontallyResizable = true
        outTV.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        outTV.textContainer?.widthTracksTextView = false
        outTV.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        outScroll.documentView = outTV
        let outHeightConstraint = outScroll.heightAnchor.constraint(equalToConstant: 96)
        outHeightConstraint.isActive = true
        outputWrap.addArrangedSubview(outScroll)
        outScroll.widthAnchor.constraint(equalTo: outputWrap.widthAnchor).isActive = true

        if let cmd = runnableCmd {
            let runBtn = makeActionButton(L10n.t("Run", "Lancer"), symbol: "play.fill", controlSize: .small) { [weak self] in
                outputWrap.isHidden = false
                outScroll.isHidden = true
                outStatusLbl.stringValue = L10n.t("Starting…", "Démarrage…")
                outDot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
                self?.executePlanCommand(cmd, isTerminal: false) { status, color, output in
                    outputWrap.isHidden = false
                    outDot.layer?.backgroundColor = color.cgColor
                    outStatusLbl.stringValue = status
                    if let out = output {
                        lastOutputText = out
                        outTV.string = out
                        let outLines = max(2, out.components(separatedBy: "\n").count)
                        outHeightConstraint.constant = min(200, max(54, CGFloat(outLines) * 15 + 16))
                        outScroll.isHidden = false
                        copyOutBtn.isHidden = false
                    } else {
                        copyOutBtn.isHidden = true
                    }
                }
            }
            runBtn.isBordered = true
            runBtn.contentTintColor = ChartPalette.teal
            runBtn.toolTip = L10n.t("Run script (gated by Security Policy)", "Exécuter le script (soumis aux réglages de sécurité)")
            top.addArrangedSubview(runBtn)

            let termBtn = makeActionButton("", symbol: "terminal", controlSize: .small) { [weak self] in
                self?.executePlanCommand(cmd, isTerminal: true) { status, color, _ in
                    outputWrap.isHidden = false
                    outScroll.isHidden = true
                    copyOutBtn.isHidden = true
                    outDot.layer?.backgroundColor = color.cgColor
                    outStatusLbl.stringValue = status
                }
            }
            termBtn.isBordered = false
            termBtn.toolTip = L10n.t("Open in Terminal", "Ouvrir dans le Terminal")
            top.addArrangedSubview(termBtn)
        }

        let copyBtn = makeActionButton(L10n.t("Copy", "Copier"), symbol: "doc.on.doc", controlSize: .small) { [weak self] in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(body, forType: .string)
            pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            self?.menuController?.syncPasteboardSnapshot()
            self?.menuController?.setRouterState(.copied, holdDuration: 1.1)
        }
        copyBtn.isBordered = false
        top.addArrangedSubview(copyBtn)
        stack.addArrangedSubview(top)
        top.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        // Bounded scrollable monospace code viewer (never blows up window width or height)
        let lineCount = max(1, body.components(separatedBy: "\n").count)
        let desiredH = min(280, max(32, CGFloat(lineCount) * 16 + 14))
        let codeScroll = NSScrollView()
        codeScroll.translatesAutoresizingMaskIntoConstraints = false
        codeScroll.hasVerticalScroller = lineCount > 16
        codeScroll.hasHorizontalScroller = true
        codeScroll.autohidesScrollers = true
        codeScroll.drawsBackground = false
        codeScroll.borderType = .noBorder
        codeScroll.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let codeTV = NSTextView()
        codeTV.isEditable = false
        codeTV.isSelectable = true
        codeTV.drawsBackground = false
        codeTV.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        codeTV.textColor = .labelColor
        codeTV.textContainerInset = NSSize(width: 2, height: 2)
        codeTV.isVerticallyResizable = true
        codeTV.isHorizontallyResizable = true
        codeTV.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        codeTV.textContainer?.widthTracksTextView = false
        codeTV.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        codeTV.string = body
        codeScroll.documentView = codeTV
        codeScroll.heightAnchor.constraint(equalToConstant: desiredH).isActive = true

        stack.addArrangedSubview(codeScroll)
        codeScroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        stack.addArrangedSubview(outputWrap)
        outputWrap.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        return makeGlassCardBox(highlighted: false, innerStack: stack)
    }

    private func makeActionsCard(raw: String) -> NSBox {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8

        let statusLbl = NSTextField(labelWithString: "")
        statusLbl.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        statusLbl.textColor = .secondaryLabelColor
        statusLbl.isHidden = true

        let lines = raw.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for line in lines {
            let parts = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2 else { continue }
            let label = parts[0]
            let target = parts.dropFirst().joined(separator: "|")

            if target.lowercased().hasPrefix("cmd:") {
                let cmd = String(target.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                let btn = makeActionButton(label, symbol: "play.fill", controlSize: .small) { [weak self] in
                    self?.executePlanCommand(cmd, isTerminal: false) { status, color, output in
                        statusLbl.isHidden = false
                        statusLbl.textColor = color
                        if let out = output, !out.isEmpty {
                            let oneLine = out.components(separatedBy: "\n").first ?? out
                            statusLbl.stringValue = "\(status) - \(oneLine)"
                        } else {
                            statusLbl.stringValue = status
                        }
                    }
                }
                btn.isBordered = true
                btn.contentTintColor = ChartPalette.teal
                row.addArrangedSubview(btn)
            } else if target.lowercased().hasPrefix("term:") {
                let cmd = String(target.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                let btn = makeActionButton(label, symbol: "terminal", controlSize: .small) { [weak self] in
                    self?.executePlanCommand(cmd, isTerminal: true) { status, color, _ in
                        statusLbl.isHidden = false
                        statusLbl.textColor = color
                        statusLbl.stringValue = status
                    }
                }
                btn.isBordered = true
                row.addArrangedSubview(btn)
            } else if target.lowercased().hasPrefix("url:") {
                let urlStr = String(target.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                let btn = makeActionButton(label, symbol: "arrow.up.right.square", controlSize: .small) {
                    if let url = URL(string: urlStr) {
                        NSWorkspace.shared.open(url)
                    }
                }
                btn.isBordered = true
                row.addArrangedSubview(btn)
            } else if target.lowercased().hasPrefix("copy:") {
                let text = String(target.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                let btn = makeActionButton(label, symbol: "doc.on.doc", controlSize: .small) { [weak self] in
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(text, forType: .string)
                    pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
                    self?.menuController?.syncPasteboardSnapshot()
                    self?.menuController?.setRouterState(.copied, holdDuration: 1.0)
                    statusLbl.isHidden = false
                    statusLbl.textColor = .secondaryLabelColor
                    statusLbl.stringValue = L10n.t("Copied!", "Copié !")
                }
                btn.isBordered = true
                row.addArrangedSubview(btn)
            }
        }

        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(sp)
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        stack.addArrangedSubview(statusLbl)
        statusLbl.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        return makeGlassCardBox(highlighted: false, innerStack: stack)
    }

    private func makeDetailsCard(
        summary: String,
        body: String,
        onToggleCheckbox: @escaping (Int) -> Void
    ) -> NSBox {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)

        let bodyStack = buildMarkdownDocumentStack(markdown: body, placeholder: "", onToggleCheckbox: onToggleCheckbox)
        bodyStack.isHidden = true

        var isExpanded = false
        let toggleBtn = makeActionButton(summary, symbol: "chevron.right", controlSize: .small) {}
        toggleBtn.isBordered = false
        toggleBtn.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        toggleBtn.onAction = { [weak toggleBtn] in
            isExpanded.toggle()
            bodyStack.isHidden = !isExpanded
            toggleBtn?.image = makeSymbol(isExpanded ? "chevron.down" : "chevron.right", pointSize: 11, weight: .semibold)
        }
        toggleBtn.target = toggleBtn
        toggleBtn.action = #selector(ActionButton.triggerAction)

        stack.addArrangedSubview(toggleBtn)
        stack.addArrangedSubview(bodyStack)
        bodyStack.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        return makeGlassCardBox(highlighted: false, innerStack: stack)
    }

    private func makeMarkdownTableCard(headers: [String], rows: [[String]]) -> NSBox {
        let colCount = max(headers.count, rows.map { $0.count }.max() ?? 0)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 4, right: 0)

        func makeTableRow(_ cells: [String], isHeader: Bool, zebra: Bool = false) -> NSView {
            let r = NSStackView()
            r.orientation = .horizontal
            r.distribution = .fillEqually
            r.alignment = .top
            r.spacing = 8
            r.edgeInsets = NSEdgeInsets(top: 7, left: 14, bottom: 7, right: 14)
            for idx in 0..<colCount {
                let text = idx < cells.count ? cells[idx] : ""
                let lbl = NSTextField(wrappingLabelWithString: "")
                if isHeader {
                    lbl.attributedStringValue = NSAttributedString(
                        string: text,
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                            .foregroundColor: ChartPalette.indigo
                        ]
                    )
                } else {
                    lbl.attributedStringValue = renderAIMarkdown(text)
                }
                lbl.isSelectable = true
                lbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
                r.addArrangedSubview(lbl)
            }
            if isHeader || zebra {
                let bg = NSView()
                bg.wantsLayer = true
                bg.layer?.backgroundColor = isHeader
                    ? ChartPalette.indigo.withAlphaComponent(isLightThemeActive() ? 0.065 : 0.12).cgColor
                    : NSColor.labelColor.withAlphaComponent(0.022).cgColor
                r.translatesAutoresizingMaskIntoConstraints = false
                bg.addSubview(r)
                NSLayoutConstraint.activate([
                    r.topAnchor.constraint(equalTo: bg.topAnchor),
                    r.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
                    r.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
                    r.bottomAnchor.constraint(equalTo: bg.bottomAnchor)
                ])
                return bg
            }
            return r
        }

        let hdrRow = makeTableRow(headers, isHeader: true)
        stack.addArrangedSubview(hdrRow)
        hdrRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        for (idx, row) in rows.enumerated() {
            let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(sep)
            sep.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

            let rView = makeTableRow(row, isHeader: false, zebra: idx % 2 == 1)
            stack.addArrangedSubview(rView)
            rView.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        return makeGlassCardBox(highlighted: false, innerStack: stack)
    }

    private func makeVisualCard(
        badgeText: String,
        titleText: String,
        symbol: String,
        accent: NSColor,
        visualView: NSView,
        visualSize: NSSize,
        rawSource: String,
        copyFenceLang: String
    ) -> NSBox {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        stack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let hScroll = ResponsiveVisualScrollView()
        hScroll.translatesAutoresizingMaskIntoConstraints = false
        hScroll.hasHorizontalScroller = false
        hScroll.hasVerticalScroller = false
        hScroll.autohidesScrollers = true
        hScroll.drawsBackground = false
        hScroll.borderType = .noBorder
        hScroll.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        hScroll.documentView = visualView

        let sourceLbl = NSTextField(wrappingLabelWithString: rawSource)
        sourceLbl.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        sourceLbl.textColor = .labelColor
        sourceLbl.isSelectable = true
        sourceLbl.isHidden = true
        sourceLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let headerBg = NSView()
        headerBg.wantsLayer = true
        headerBg.layer?.backgroundColor = accent.withAlphaComponent(isLightThemeActive() ? 0.055 : 0.11).cgColor
        headerBg.translatesAutoresizingMaskIntoConstraints = false

        let top = NSStackView()
        top.translatesAutoresizingMaskIntoConstraints = false
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 8
        top.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 12)

        if let ico = makeSymbol(symbol, pointSize: 13, weight: .semibold, color: accent) {
            top.addArrangedSubview(NSImageView(image: ico))
        }
        let badge = NSTextField(labelWithString: badgeText)
        badge.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        badge.textColor = accent
        top.addArrangedSubview(badge)

        if !titleText.isEmpty {
            let tLbl = NSTextField(labelWithString: titleText)
            tLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            tLbl.textColor = .labelColor
            tLbl.lineBreakMode = .byTruncatingTail
            tLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            top.addArrangedSubview(tLbl)
        }

        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        top.addArrangedSubview(sp)

        var fitMode = true
        let nativeWidthConstraint = visualView.widthAnchor.constraint(equalToConstant: visualSize.width)
        nativeWidthConstraint.isActive = false
        let fitWidthConstraint = visualView.widthAnchor.constraint(equalTo: hScroll.contentView.widthAnchor)
        fitWidthConstraint.priority = .defaultHigh
        fitWidthConstraint.isActive = true

        let visualHeightConstraint = visualView.heightAnchor.constraint(equalToConstant: visualSize.height)
        visualHeightConstraint.isActive = true
        let scrollHeightConstraint = hScroll.heightAnchor.constraint(equalToConstant: max(96, visualSize.height + 6))
        scrollHeightConstraint.isActive = true

        let updateResponsiveHeight: (CGFloat) -> Void = { availW in
            guard availW > 40 else { return }
            let targetH: CGFloat
            if fitMode, let mermaid = visualView as? MermaidDiagramView {
                mermaid.fitToWidth = true
                targetH = mermaid.preferredHeight(forWidth: availW)
            } else if let mermaid = visualView as? MermaidDiagramView {
                mermaid.fitToWidth = false
                targetH = visualSize.height
            } else if let chart = visualView as? ChartBlockView {
                targetH = chart.preferredHeight(forWidth: availW)
            } else {
                targetH = visualSize.height
            }
            if abs(visualHeightConstraint.constant - targetH) > 0.5 {
                visualHeightConstraint.constant = targetH
                scrollHeightConstraint.constant = max(96, targetH + 6)
            }
            visualView.needsDisplay = true
        }
        hScroll.onWidthChanged = { w in
            updateResponsiveHeight(w)
        }

        let fitBtn = makeActionButton(L10n.t("100%", "100%"), symbol: "arrow.up.left.and.arrow.down.right", controlSize: .small) {}
        fitBtn.isBordered = false
        fitBtn.toolTip = L10n.t("Toggle Fit to Window / 100% Native Scale", "Basculer Ajuster / Échelle 100%")
        fitBtn.onAction = { [weak fitBtn] in
            fitMode.toggle()
            fitWidthConstraint.isActive = fitMode
            nativeWidthConstraint.isActive = !fitMode
            hScroll.hasHorizontalScroller = !fitMode
            fitBtn?.title = fitMode ? "100%" : L10n.t("Fit", "Ajuster")
            updateResponsiveHeight(hScroll.contentView.bounds.width)
        }
        fitBtn.target = fitBtn
        fitBtn.action = #selector(ActionButton.triggerAction)
        top.addArrangedSubview(fitBtn)

        let toggleBtn = makeActionButton(L10n.t("Source", "Code"), symbol: "chevron.left.forwardslash.chevron.right", controlSize: .small) {
            let showCode = !hScroll.isHidden
            hScroll.isHidden = showCode
            sourceLbl.isHidden = !showCode
        }
        toggleBtn.isBordered = false
        top.addArrangedSubview(toggleBtn)

        let copyBtn = makeActionButton(L10n.t("Copy", "Copier"), symbol: "doc.on.doc", controlSize: .small) { [weak self] in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString("```\(copyFenceLang)\n\(rawSource)\n```", forType: .string)
            pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            self?.menuController?.syncPasteboardSnapshot()
            self?.menuController?.setRouterState(.copied, holdDuration: 1.1)
        }
        copyBtn.isBordered = false
        top.addArrangedSubview(copyBtn)

        headerBg.addSubview(top)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: headerBg.topAnchor),
            top.leadingAnchor.constraint(equalTo: headerBg.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: headerBg.trailingAnchor),
            top.bottomAnchor.constraint(equalTo: headerBg.bottomAnchor)
        ])

        stack.addArrangedSubview(headerBg)
        headerBg.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(sep)
        sep.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        visualView.translatesAutoresizingMaskIntoConstraints = false
        visualView.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        visualView.frame = NSRect(origin: .zero, size: visualSize)

        let bodyWrap = NSStackView()
        bodyWrap.orientation = .vertical
        bodyWrap.alignment = .leading
        bodyWrap.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 4, right: 12)
        bodyWrap.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        bodyWrap.addArrangedSubview(hScroll)
        hScroll.widthAnchor.constraint(equalTo: bodyWrap.widthAnchor, constant: -24).isActive = true
        bodyWrap.addArrangedSubview(sourceLbl)
        sourceLbl.widthAnchor.constraint(equalTo: bodyWrap.widthAnchor, constant: -24).isActive = true

        stack.addArrangedSubview(bodyWrap)
        bodyWrap.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        return makeGlassCardBox(highlighted: false, innerStack: stack)
    }

    private func makeMermaidCard(source: String) -> NSBox {
        let diagramView = MermaidDiagramView(source: source)
        let dSize = diagramView.intrinsicContentSize
        return makeVisualCard(
            badgeText: diagramView.kindBadge,
            titleText: diagramView.diagramTitle,
            symbol: "point.3.connected.trianglepath.dotted",
            accent: ChartPalette.indigo,
            visualView: diagramView,
            visualSize: dSize,
            rawSource: source,
            copyFenceLang: "mermaid"
        )
    }

    private func makeChartCard(source: String) -> NSBox {
        let chartView = ChartBlockView(source: source)
        let cSize = chartView.intrinsicContentSize
        return makeVisualCard(
            badgeText: chartView.kindBadge,
            titleText: chartView.chartTitle,
            symbol: chartView.symbolName,
            accent: chartView.accentColor,
            visualView: chartView,
            visualSize: cSize,
            rawSource: source,
            copyFenceLang: "chart"
        )
    }

    private func buildMarkdownDocumentStack(
        markdown: String,
        placeholder: String,
        onToggleCheckbox: @escaping (Int) -> Void
    ) -> NSStackView {
        let doc = NSStackView()
        doc.orientation = .vertical
        doc.alignment = .leading
        doc.spacing = 10

        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let lbl = makeRenderedMarkdownView("", placeholder: placeholder)
            doc.addArrangedSubview(lbl)
            lbl.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true
            return doc
        }

        let blocks = parseMarkdownUIBlocks(markdown)
        for block in blocks {
            switch block {
            case .prose(let text):
                let lbl = makeRenderedMarkdownView(text, placeholder: "")
                doc.addArrangedSubview(lbl)
                lbl.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

            case .checkbox(let lineIndex, let done, let text):
                let row = NSStackView()
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 8

                let chk = ActionButton(checkboxWithTitle: "", target: nil, action: nil)
                chk.state = done ? .on : .off
                chk.onAction = {
                    onToggleCheckbox(lineIndex)
                }
                chk.target = chk
                chk.action = #selector(ActionButton.triggerAction)
                row.addArrangedSubview(chk)

                let lbl = NSTextField(wrappingLabelWithString: "")
                let attr = NSMutableAttributedString(attributedString: renderAIMarkdown(text))
                if done {
                    attr.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: 0, length: attr.length))
                }
                lbl.attributedStringValue = attr
                lbl.isEditable = false
                lbl.isSelectable = true
                lbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
                row.addArrangedSubview(lbl)

                doc.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

            case .mermaid(let source):
                let card = makeMermaidCard(source: source)
                doc.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

            case .chart(let source):
                let card = makeChartCard(source: source)
                doc.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

            case .code(let lang, let body):
                let card = makeCodeBlockCard(lang: lang, body: body)
                doc.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

            case .actions(let raw):
                let card = makeActionsCard(raw: raw)
                doc.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

            case .details(let summary, let body):
                let card = makeDetailsCard(summary: summary, body: body, onToggleCheckbox: onToggleCheckbox)
                doc.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

            case .divider:
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                doc.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

            case .callout(let kind, let body):
                let box = makeCalloutView(kind: kind, body: body)
                doc.addArrangedSubview(box)
                box.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true

            case .table(let headers, let rows):
                let card = makeMarkdownTableCard(headers: headers, rows: rows)
                doc.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: doc.widthAnchor).isActive = true
            }
        }
        return doc
    }

    private func buildInsertElementButton(for editor: AutoSizingMarkdownTextView) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: true)
        popup.controlSize = .small
        popup.addItem(withTitle: L10n.t("+ Insert UI", "+ Insérer UI"))

        let templates: [(String, String)] = [
            (L10n.t("KPI Metric Grid", "Cartes KPI"), "\n```chart\n{\"type\":\"kpi\",\"data\":[{\"label\":\"Tasks Done\",\"value\":\"84%\",\"delta\":\"+14%\",\"color\":\"green\"},{\"label\":\"Latency\",\"value\":\"42ms\",\"delta\":\"-35%\",\"color\":\"blue\"},{\"label\":\"Risk\",\"value\":\"Low\",\"delta\":\"Safe\",\"color\":\"teal\"}]}\n```\n"),
            (L10n.t("Bar Chart", "Graphique en barres"), "\n```chart\n{\"type\":\"bar\",\"title\":\"Effort by Module\",\"unit\":\"h\",\"data\":[{\"label\":\"API\",\"value\":12},{\"label\":\"UI\",\"value\":18},{\"label\":\"Tests\",\"value\":9},{\"label\":\"Docs\",\"value\":5}]}\n```\n"),
            (L10n.t("Line / Area Chart", "Courbe / Aire"), "\n```chart\n{\"type\":\"area\",\"title\":\"Velocity Over Sprints\",\"unit\":\" pts\",\"labels\":[\"S1\",\"S2\",\"S3\",\"S4\",\"S5\"],\"series\":[{\"name\":\"Planned\",\"values\":[18,22,25,28,30],\"color\":\"blue\"},{\"name\":\"Delivered\",\"values\":[15,21,24,29,34],\"color\":\"green\"}]}\n```\n"),
            (L10n.t("Donut Chart", "Graphique anneau"), "\n```chart\n{\"type\":\"donut\",\"title\":\"Scope Breakdown\",\"data\":[{\"label\":\"Core\",\"value\":45},{\"label\":\"UI\",\"value\":30},{\"label\":\"Tests\",\"value\":25}]}\n```\n"),
            (L10n.t("Progress Bars", "Barres de progression"), "\n```chart\n{\"type\":\"progress\",\"title\":\"Milestone Readiness\",\"data\":[{\"label\":\"Backend\",\"value\":90,\"max\":100,\"color\":\"green\"},{\"label\":\"Dashboard\",\"value\":70,\"max\":100,\"color\":\"blue\"},{\"label\":\"QA\",\"value\":40,\"max\":100,\"color\":\"orange\"}]}\n```\n"),
            (L10n.t("Radar Comparison", "Graphique radar"), "\n```chart\n{\"type\":\"radar\",\"title\":\"Architecture Trade-offs\",\"labels\":[\"Speed\",\"Safety\",\"UX\",\"Simplicity\",\"Scale\"],\"series\":[{\"name\":\"Current\",\"values\":[6,7,6,8,5],\"color\":\"orange\"},{\"name\":\"Proposed\",\"values\":[9,9,9,8,8],\"color\":\"blue\"}]}\n```\n"),
            (L10n.t("Mermaid Flowchart", "Graphe Mermaid"), "\n```mermaid\nflowchart TD\n    subgraph Client\n        A[User Copy] --> B{Has @@?}\n    end\n    subgraph Router\n        B -->|Yes| C[Run Action]\n        B -->|No| D[Ignore]\n    end\n```\n"),
            (L10n.t("Mermaid Gantt Roadmap", "Feuille de route Gantt"), "\n```mermaid\ngantt\n    title Delivery Timeline\n    section Foundation\n    Data Model :done, t1, 0, 2\n    Storage :active, t2, 2, 2\n    section UI\n    Charts :t3, 3, 3\n```\n"),
            (L10n.t("Mermaid Quadrant Matrix", "Matrice 2x2 Quadrant"), "\n```mermaid\nquadrantChart\n    title Impact vs Effort\n    x-axis Low Effort --> High Effort\n    y-axis Low Impact --> High Impact\n    quadrant-1 Strategic\n    quadrant-2 Quick Wins\n    quadrant-3 Fill-ins\n    quadrant-4 Defer\n    Charts: [0.35, 0.85]\n    Dark Mode: [0.20, 0.72]\n    Refactor: [0.78, 0.65]\n```\n"),
            (L10n.t("Mermaid Mindmap", "Carte mentale Mindmap"), "\n```mermaid\nmindmap\n  root((Plan))\n    Architecture\n      File Storage\n      Migrations\n    Visuals\n      Charts\n      Mermaid\n```\n"),
            (L10n.t("Sequence Diagram", "Diagramme de séquence"), "\n```mermaid\nsequenceDiagram\n    User->>AI: Share Plan\n    AI-->>ClipDump: @@plan-replace\n```\n"),
            (L10n.t("Checkbox Item", "Case à cocher"), "\n- [ ] Task item\n"),
            (L10n.t("Runnable Script (▶)", "Script exécutable (▶)"), "\n```zsh\necho \"Hello from Clip Dump\"\n```\n"),
            (L10n.t("Action Buttons Strip", "Barre de boutons"), "\n```actions\nRun Tests | cmd: swift test\nOpen Terminal | term: ls -la\nCopy Tag | copy: ## @@resume\n```\n"),
            (L10n.t("Collapsible Details", "Section repliable"), "\n<details>\n<summary>More details</summary>\n\nHidden notes or checklist here.\n</details>\n"),
            (L10n.t("Note / Tip Callout", "Encadré Note / Astuce"), "\n> [!TIP]\n> Key note or takeaway here.\n"),
            (L10n.t("Markdown Table", "Tableau Markdown"), "\n| Item | Status |\n| --- | --- |\n| Step 1 | Ready |\n")
        ]

        for (title, snippet) in templates {
            let item = NSMenuItem(title: title, action: #selector(onInsertUITemplate(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = (editor, snippet)
            popup.menu?.addItem(item)
        }
        return popup
    }

    @objc private func onInsertUITemplate(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (AutoSizingMarkdownTextView, String) else { return }
        let editor = pair.0
        let snippet = pair.1
        editor.window?.makeFirstResponder(editor)
        editor.insertText(snippet, replacementRange: editor.selectedRange())
    }

    private func buildPlansSection(root: URL, fullMode: Bool) {
        let allPlans = PlanStore.shared.plans(for: root.path)
        let selectedPlan = PlanStore.shared.activePlan(for: root.path)

        let hdrRow = NSStackView()
        hdrRow.orientation = .horizontal
        hdrRow.alignment = .centerY
        hdrRow.spacing = 8

        let hdrLbl = NSTextField(labelWithString: L10n.t("Plan", "Plan"))
        hdrLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        hdrLbl.textColor = .secondaryLabelColor
        hdrRow.addArrangedSubview(hdrLbl)

        if !allPlans.isEmpty {
            let planPopup = NSPopUpButton(frame: .zero, pullsDown: false)
            planPopup.controlSize = .small
            planPopup.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            for p in allPlans {
                let title = p.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Plan" : p.title
                let prog = p.tasks.isEmpty ? "" : " (\(p.doneCount)/\(p.tasks.count))"
                let item = NSMenuItem(title: "\(title)\(prog)", action: nil, keyEquivalent: "")
                item.representedObject = p.id
                planPopup.menu?.addItem(item)
            }
            if let sel = selectedPlan, let idx = allPlans.firstIndex(where: { $0.id == sel.id }) {
                planPopup.selectItem(at: idx)
            }
            planPopup.target = self
            planPopup.action = #selector(onSelectedPlanChanged(_:))
            hdrRow.addArrangedSubview(planPopup)
        }

        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        hdrRow.addArrangedSubview(sp)

        let plansLocBtn = makeActionButton(
            PlanStore.shared.displayLocation(for: root.path),
            symbol: "folder",
            controlSize: .small
        ) {
            let dir = PlanStore.shared.plansDirectory(for: root.path)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
        plansLocBtn.isBordered = false
        plansLocBtn.toolTip = L10n.t(
            "Open this project's Plans folder in Finder (configure in Settings)",
            "Ouvrir le dossier des Plans dans le Finder (configurable dans Réglages)"
        )
        hdrRow.addArrangedSubview(plansLocBtn)

        let newPlanBtn = makeActionButton(L10n.t("New Plan", "Nouveau"), symbol: "plus", controlSize: .small) { [weak self] in
            self?.promptNewPlan(root: root)
        }
        hdrRow.addArrangedSubview(newPlanBtn)
        stack.addArrangedSubview(hdrRow)
        hdrRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true

        guard let plan = selectedPlan else {
            let emptyCol = NSStackView()
            emptyCol.orientation = .vertical
            emptyCol.alignment = .leading
            emptyCol.spacing = 8
            emptyCol.edgeInsets = NSEdgeInsets(top: 10, left: 2, bottom: 10, right: 2)
            let msg = NSTextField(wrappingLabelWithString: L10n.t(
                "No plan yet. Ask an AI to share one using `## @@plan: <Title>`, or click New to start writing freely.",
                "Aucun plan pour l'instant. Demandez à une IA avec `## @@plan: <Titre>`, ou cliquez sur Nouveau pour écrire librement."
            ))
            msg.font = NSFont.systemFont(ofSize: 13)
            msg.textColor = .secondaryLabelColor
            msg.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            emptyCol.addArrangedSubview(msg)
            stack.addArrangedSubview(emptyCol)
            emptyCol.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
            return
        }

        let docStack = NSStackView()
        docStack.orientation = .vertical
        docStack.alignment = .leading
        docStack.spacing = 10
        docStack.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 8, right: 0)

        let pTop = NSStackView()
        pTop.orientation = .horizontal
        pTop.alignment = .centerY
        pTop.spacing = 8

        let isEditingProse = (editingPlanId == plan.id)
        let displayTitle = plan.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Plan" : plan.title
        let pTitle = EditableTitleField(labelWithString: displayTitle)
        pTitle.font = NSFont.systemFont(ofSize: 19, weight: .bold)
        pTitle.textColor = .labelColor
        pTitle.placeholderString = L10n.t("Plan title…", "Titre du plan…")
        pTitle.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        if isEditingProse {
            pTitle.enableLiveSave { newTitle in
                let latestContent = PlanStore.shared.allPlans.first(where: { $0.id == plan.id })?.content ?? plan.content
                PlanStore.shared.updateDocumentDirect(planId: plan.id, title: newTitle, content: latestContent)
            }
        } else {
            pTitle.isEditable = false
            pTitle.isSelectable = true
        }
        pTop.addArrangedSubview(pTitle)

        let pSp = NSView(); pSp.setContentHuggingPriority(.init(1), for: .horizontal)
        pTop.addArrangedSubview(pSp)

        let editToggleBtn = makeActionButton(
            isEditingProse ? L10n.t("Done", "Terminer") : L10n.t("Edit", "Modifier"),
            symbol: isEditingProse ? "checkmark" : "square.and.pencil",
            controlSize: .small
        ) { [weak self] in
            if self?.editingPlanId == plan.id {
                self?.editingPlanId = nil
            } else {
                self?.editingPlanId = plan.id
            }
            self?.reload()
        }
        editToggleBtn.isBordered = isEditingProse
        editToggleBtn.toolTip = isEditingProse
            ? L10n.t("Finish editing", "Terminer la modification")
            : L10n.t("Edit plan", "Modifier le plan")
        pTop.addArrangedSubview(editToggleBtn)

        let copyPlanBtn = makeActionButton(L10n.t("Copy for AI", "Copier pour IA"), symbol: "doc.on.clipboard", controlSize: .small) { [weak self] in
            let latest = PlanStore.shared.allPlans.first(where: { $0.id == plan.id }) ?? plan
            let payload = PlanStore.shared.exportPlanForAI(latest)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(payload, forType: .string)
            pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            self?.menuController?.syncPasteboardSnapshot()
            self?.menuController?.setRouterState(.copied, holdDuration: 1.2)
        }
        copyPlanBtn.isBordered = false
        pTop.addArrangedSubview(copyPlanBtn)

        let saveDocBtn = makeActionButton("", symbol: "doc.badge.plus", controlSize: .small) { [weak self] in
            let latest = PlanStore.shared.allPlans.first(where: { $0.id == plan.id }) ?? plan
            let docsFolder = sanitizeDocsFolder(WorkspaceStore.shared.effectiveSettings(for: root).docsFolderName)
            let slug = latest.title.lowercased()
                .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let rel = "\(docsFolder)/\(slug.isEmpty ? "plan" : slug).md"
            let target = root.appendingPathComponent(rel)
            _ = writeFile(target: target, rel: rel, content: PlanStore.shared.exportPlanForAI(latest) + "\n", info: "from-plan", dryRun: false)
            self?.menuController?.setRouterState(.success, holdDuration: 1.2)
        }
        saveDocBtn.isBordered = false
        saveDocBtn.toolTip = L10n.t("Save plan to docs/", "Enregistrer dans docs/")
        pTop.addArrangedSubview(saveDocBtn)

        let delPlanBtn = makeActionButton("", symbol: "trash", controlSize: .small) { [weak self] in
            self?.editingPlanId = nil
            PlanStore.shared.deletePlan(planId: plan.id)
        }
        delPlanBtn.isBordered = false
        delPlanBtn.toolTip = L10n.t("Delete plan", "Supprimer le plan")
        pTop.addArrangedSubview(delPlanBtn)

        docStack.addArrangedSubview(pTop)
        pTop.widthAnchor.constraint(equalTo: docStack.widthAnchor).isActive = true

        let tasksMeta = plan.tasks.isEmpty ? "" : " · \(plan.doneCount)/\(plan.tasks.count) \(L10n.t("done", "terminées"))"
        let metaStr = "\(plan.authorAI.isEmpty ? "AI" : plan.authorAI) · \(relativeTimeString(from: plan.updatedAt))\(tasksMeta)"
        let pMeta = NSTextField(labelWithString: metaStr)
        pMeta.font = NSFont.systemFont(ofSize: 11)
        pMeta.textColor = .tertiaryLabelColor
        docStack.addArrangedSubview(pMeta)

        if !plan.tasks.isEmpty {
            let pct = Double(plan.doneCount) / Double(max(1, plan.tasks.count))
            let barTrack = NSView()
            barTrack.wantsLayer = true
            barTrack.layer?.cornerRadius = 3
            barTrack.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            barTrack.translatesAutoresizingMaskIntoConstraints = false
            barTrack.heightAnchor.constraint(equalToConstant: 6).isActive = true

            let barFill = NSView()
            barFill.wantsLayer = true
            barFill.layer?.cornerRadius = 3
            barFill.layer?.backgroundColor = (pct >= 1.0 ? NSColor.systemGreen : NSColor.controlAccentColor).cgColor
            barFill.translatesAutoresizingMaskIntoConstraints = false
            barTrack.addSubview(barFill)

            NSLayoutConstraint.activate([
                barFill.leadingAnchor.constraint(equalTo: barTrack.leadingAnchor),
                barFill.topAnchor.constraint(equalTo: barTrack.topAnchor),
                barFill.bottomAnchor.constraint(equalTo: barTrack.bottomAnchor),
                barFill.widthAnchor.constraint(equalTo: barTrack.widthAnchor, multiplier: CGFloat(max(0.02, min(1.0, pct))))
            ])

            docStack.addArrangedSubview(barTrack)
            barTrack.widthAnchor.constraint(equalTo: docStack.widthAnchor).isActive = true
        }

        // Native Markdown UI blocks (Mermaid graphs, interactive checkboxes, callouts, tables, prose)
        if isEditingProse {
            let editor = AutoSizingMarkdownTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 80))
            editor.translatesAutoresizingMaskIntoConstraints = false
            editor.setMarkdownText(plan.content)
            editor.onDebouncedEdit = { updatedText in
                PlanStore.shared.updateDocumentDirect(planId: plan.id, title: nil, content: updatedText)
            }
            let insertRow = NSStackView()
            insertRow.orientation = .horizontal
            insertRow.alignment = .centerY
            insertRow.addArrangedSubview(buildInsertElementButton(for: editor))
            let iSp = NSView(); iSp.setContentHuggingPriority(.init(1), for: .horizontal)
            insertRow.addArrangedSubview(iSp)
            docStack.addArrangedSubview(insertRow)
            insertRow.widthAnchor.constraint(equalTo: docStack.widthAnchor).isActive = true

            docStack.addArrangedSubview(editor)
            editor.widthAnchor.constraint(equalTo: docStack.widthAnchor).isActive = true
            DispatchQueue.main.async {
                editor.window?.makeFirstResponder(editor)
            }
        } else {
            let renderedStack = buildMarkdownDocumentStack(
                markdown: plan.content,
                placeholder: L10n.t("Empty plan - click Edit to start writing.", "Plan vide - cliquez sur Modifier pour écrire.")
            ) { lineIndex in
                PlanStore.shared.toggleCheckboxLine(planId: plan.id, lineIndex: lineIndex)
            }
            docStack.addArrangedSubview(renderedStack)
            renderedStack.widthAnchor.constraint(equalTo: docStack.widthAnchor).isActive = true
        }

        stack.addArrangedSubview(docStack)
        docStack.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
    }

    private func reloadWorkspacePopup() {
        workspacePopup.removeAllItems()
        let workspaces = WorkspaceStore.shared.workspaces
        if workspaces.isEmpty {
            workspacePopup.addItem(withTitle: L10n.t("No Workspace", "Aucun espace"))
            workspacePopup.isEnabled = false
            return
        }
        workspacePopup.isEnabled = true
        for ws in workspaces {
            let item = NSMenuItem(title: ws.name, action: nil, keyEquivalent: "")
            item.representedObject = ws.id
            workspacePopup.menu?.addItem(item)
        }
        if let activeId = WorkspaceStore.shared.activeWorkspaceId,
           let idx = workspaces.firstIndex(where: { $0.id == activeId }) {
            workspacePopup.selectItem(at: idx)
        }
    }

    private func promptNewPlan(root: URL) {
        let alert = NSAlert()
        alert.messageText = L10n.t("Create New Plan", "Créer un nouveau plan")
        alert.informativeText = L10n.t("Enter a plan title and tasks (one per line).", "Entrez un titre et les tâches (une par ligne).")

        let acc = NSStackView(frame: NSRect(x: 0, y: 0, width: 340, height: 150))
        acc.orientation = .vertical
        acc.spacing = 8
        let titleF = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        titleF.placeholderString = L10n.t("Plan title…", "Titre du plan…")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 340, height: 110))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 336, height: 106))
        tv.isRichText = false
        tv.font = NSFont.systemFont(ofSize: 12)
        scroll.documentView = tv
        acc.addArrangedSubview(titleF)
        acc.addArrangedSubview(scroll)
        alert.accessoryView = acc
        alert.addButton(withTitle: L10n.t("Create Plan", "Créer"))
        alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))

        if alert.runModal() == .alertFirstButtonReturn {
            let items = tv.string.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { ($0, false) }
            _ = PlanStore.shared.upsertPlan(
                projectPath: root.path,
                title: titleF.stringValue,
                goal: "",
                items: items,
                authorAI: "You",
                append: false
            )
        }
    }

    @objc private func onProjectChanged(_ sender: NSPopUpButton) {
        guard let id = sender.selectedItem?.representedObject as? String else { return }
        editingPlanId = nil
        menuController?.switchWorkspace(id: id)
    }

    @objc private func onSelectedPlanChanged(_ sender: NSPopUpButton) {
        guard let id = sender.selectedItem?.representedObject as? String,
              let root = menuController?.root else { return }
        editingPlanId = nil
        PlanStore.shared.selectPlan(id: id, for: root.path)
    }
}

enum ChartPalette {
    static let indigo = NSColor(srgbRed: 0.25, green: 0.52, blue: 0.98, alpha: 1.0)
    static let emerald = NSColor(srgbRed: 0.16, green: 0.78, blue: 0.52, alpha: 1.0)
    static let violet = NSColor(srgbRed: 0.56, green: 0.36, blue: 0.96, alpha: 1.0)
    static let amber = NSColor(srgbRed: 0.96, green: 0.56, blue: 0.18, alpha: 1.0)
    static let teal = NSColor(srgbRed: 0.12, green: 0.74, blue: 0.82, alpha: 1.0)
    static let rose = NSColor(srgbRed: 0.94, green: 0.32, blue: 0.52, alpha: 1.0)
    static let sage = NSColor(srgbRed: 0.44, green: 0.76, blue: 0.26, alpha: 1.0)
    static let gold = NSColor(srgbRed: 0.88, green: 0.70, blue: 0.16, alpha: 1.0)

    static let series: [NSColor] = [indigo, emerald, violet, amber, teal, rose, sage, gold]

    static func color(named raw: String?, fallbackIndex: Int) -> NSColor {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty else {
            return series[abs(fallbackIndex) % series.count]
        }
        switch name {
        case "blue", "indigo":     return indigo
        case "green", "emerald":   return emerald
        case "purple", "violet":   return violet
        case "orange", "amber":    return amber
        case "teal", "cyan":       return teal
        case "red", "rose", "pink": return rose
        case "lime", "sage":       return sage
        case "yellow", "gold":     return gold
        default:                   return series[abs(fallbackIndex) % series.count]
        }
    }

    static func drawVerticalGradient(_ path: NSBezierPath, top: NSColor, bottom: NSColor, in rect: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else {
            top.setFill()
            path.fill()
            return
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        ctx.saveGState()
        path.addClip()
        if let grad = CGGradient(colorsSpace: cs, colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    static func drawHorizontalGradient(_ path: NSBezierPath, left: NSColor, right: NSColor, in rect: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else {
            right.setFill()
            path.fill()
            return
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        ctx.saveGState()
        path.addClip()
        if let grad = CGGradient(colorsSpace: cs, colors: [left.cgColor, right.cgColor] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.minX, y: rect.midY),
                end: CGPoint(x: rect.maxX, y: rect.midY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    static func formatNumber(_ v: Double) -> String {
        if abs(v - round(v)) < 0.001 {
            return "\(Int(round(v)))"
        }
        return String(format: "%.1f", v)
    }
}

final class ChartBlockView: NSView {
    override var isFlipped: Bool { true }

    private struct Datum {
        let label: String
        let value: Double
        let maxValue: Double
        let valueText: String
        let delta: String
        let color: NSColor
    }

    private struct Series {
        let name: String
        let values: [Double]
        let color: NSColor
    }

    private enum ChartKind {
        case bar(horizontal: Bool, unit: String, labels: [String], series: [Series])
        case line(filled: Bool, unit: String, labels: [String], series: [Series])
        case pie(donut: Bool, unit: String, centerLabel: String, items: [Datum])
        case progress(unit: String, items: [Datum])
        case kpi(items: [Datum])
        case radar(labels: [String], maxValue: Double, series: [Series])
        case fallback(String)
    }

    private let source: String
    private var chart: ChartKind = .fallback("")
    private var computedSize = NSSize(width: 480, height: 200)

    private(set) var chartTitle: String = ""
    private(set) var kindBadge: String = "CHART"
    private(set) var symbolName: String = "chart.bar.xaxis"
    private(set) var accentColor: NSColor = ChartPalette.indigo

    init(source: String) {
        self.source = source
        super.init(frame: NSRect(x: 0, y: 0, width: 480, height: 200))
        parseAndLayout()
    }

    required init?(coder: NSCoder) {
        self.source = ""
        super.init(coder: coder)
    }

    override var intrinsicContentSize: NSSize {
        return computedSize
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        switch chart {
        case .pie:
            return width < 400 ? max(computedSize.height, 260) : computedSize.height
        default:
            return computedSize.height
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    private func parseJSONObject(_ raw: String) -> [String: Any]? {
        let cleaned = raw.replacingOccurrences(of: #",\s*([}\]])"#, with: "$1", options: .regularExpression)
        if let data = cleaned.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
            return obj
        }
        return nil
    }

    private func asDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String {
            let trimmed = s.trimmingCharacters(in: CharacterSet(charactersIn: "%$€ms "))
            return Double(trimmed)
        }
        return nil
    }

    private func parseAndLayout() {
        guard let obj = parseJSONObject(source) else {
            chart = .fallback(source)
            computedSize = NSSize(width: 460, height: max(90, CGFloat(source.components(separatedBy: "\n").count) * 18 + 26))
            return
        }

        let rawType = (obj["type"] as? String ?? "bar").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.chartTitle = (obj["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let unit = obj["unit"] as? String ?? ""
        let horizontalFlag = (obj["horizontal"] as? Bool) ?? false

        var parsedItems: [Datum] = []
        if let arr = obj["data"] as? [[String: Any]] ?? obj["items"] as? [[String: Any]] {
            for (idx, item) in arr.enumerated() {
                let lbl = (item["label"] as? String ?? item["name"] as? String ?? "Item \(idx + 1)")
                let rawVal = item["value"]
                let numVal = asDouble(rawVal) ?? 0
                let valStr = (rawVal as? String) ?? "\(ChartPalette.formatNumber(numVal))\(unit)"
                let maxVal = asDouble(item["max"]) ?? 100.0
                let delta = item["delta"] as? String ?? item["status"] as? String ?? ""
                let col = ChartPalette.color(named: item["color"] as? String, fallbackIndex: idx)
                parsedItems.append(Datum(label: lbl, value: numVal, maxValue: max(1, maxVal), valueText: valStr, delta: delta, color: col))
            }
        }

        var labels = (obj["labels"] as? [Any])?.map { "\($0)" } ?? []
        var seriesList: [Series] = []
        if let sArr = obj["series"] as? [[String: Any]] {
            for (idx, sObj) in sArr.enumerated() {
                let sName = sObj["name"] as? String ?? "Series \(idx + 1)"
                let vals = (sObj["values"] as? [Any] ?? sObj["data"] as? [Any] ?? []).compactMap { asDouble($0) }
                let col = ChartPalette.color(named: sObj["color"] as? String, fallbackIndex: idx)
                if !vals.isEmpty {
                    seriesList.append(Series(name: sName, values: vals, color: col))
                }
            }
        }

        if seriesList.isEmpty && !parsedItems.isEmpty {
            labels = parsedItems.map { $0.label }
            seriesList = [Series(name: chartTitle.isEmpty ? "Value" : chartTitle, values: parsedItems.map { $0.value }, color: ChartPalette.indigo)]
        }

        switch rawType {
        case "kpi", "metrics", "stats":
            guard !parsedItems.isEmpty else { break }
            kindBadge = "KPI"
            symbolName = "gauge.with.dots.needle.67percent"
            accentColor = ChartPalette.emerald
            chart = .kpi(items: parsedItems)
            let cols = min(4, max(2, parsedItems.count))
            let rows = Int(ceil(Double(parsedItems.count) / Double(cols)))
            computedSize = NSSize(width: max(520, CGFloat(cols) * 155), height: CGFloat(rows) * 96 + 20)
            return

        case "progress", "bars", "readiness":
            guard !parsedItems.isEmpty else { break }
            kindBadge = "PROGRESS"
            symbolName = "chart.bar.fill"
            accentColor = ChartPalette.emerald
            chart = .progress(unit: unit, items: parsedItems)
            computedSize = NSSize(width: 520, height: CGFloat(parsedItems.count) * 48 + 24)
            return

        case "pie", "donut", "ring":
            guard !parsedItems.isEmpty else { break }
            let isDonut = (rawType != "pie")
            kindBadge = isDonut ? "DONUT" : "PIE"
            symbolName = "chart.pie.fill"
            accentColor = ChartPalette.violet
            let centerLbl = obj["center"] as? String ?? obj["centerLabel"] as? String ?? ""
            chart = .pie(donut: isDonut, unit: unit, centerLabel: centerLbl, items: parsedItems)
            computedSize = NSSize(width: 520, height: max(215, CGFloat(parsedItems.count) * 28 + 54))
            return

        case "line", "area", "trend":
            guard !seriesList.isEmpty, !labels.isEmpty else { break }
            let filled = (rawType == "area") || ((obj["fill"] as? Bool) ?? (rawType == "line"))
            kindBadge = rawType == "area" ? "AREA" : "LINE"
            symbolName = "chart.xyaxis.line"
            accentColor = ChartPalette.teal
            chart = .line(filled: filled, unit: unit, labels: labels, series: seriesList)
            let w = max(520, CGFloat(labels.count) * 86 + 96)
            computedSize = NSSize(width: w, height: seriesList.count > 1 ? 285 : 255)
            return

        case "radar", "spider":
            guard !seriesList.isEmpty, labels.count >= 3 else { break }
            kindBadge = "RADAR"
            symbolName = "hexagon.fill"
            accentColor = ChartPalette.violet
            let maxV = asDouble(obj["max"]) ?? max(1.0, seriesList.flatMap { $0.values }.max() ?? 10.0)
            chart = .radar(labels: labels, maxValue: maxV, series: seriesList)
            computedSize = NSSize(width: 520, height: 315)
            return

        case "bar", "hbar", "column":
            let isHoriz = horizontalFlag || (rawType == "hbar")
            guard !seriesList.isEmpty, !labels.isEmpty else { break }
            kindBadge = isHoriz ? "H-BAR" : "BAR"
            symbolName = "chart.bar.xaxis"
            accentColor = ChartPalette.indigo
            chart = .bar(horizontal: isHoriz, unit: unit, labels: labels, series: seriesList)
            if isHoriz {
                let rowH: CGFloat = 38
                computedSize = NSSize(width: 520, height: max(140, CGFloat(labels.count) * rowH + 30))
            } else {
                let groupCount = labels.count
                let w = max(520, CGFloat(groupCount) * CGFloat(max(96, seriesList.count * 34 + 36)) + 96)
                computedSize = NSSize(width: w, height: seriesList.count > 1 ? 285 : 255)
            }
            return

        default:
            break
        }

        chart = .fallback(source)
        computedSize = NSSize(width: 460, height: 110)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let light = isLightThemeActive()
        let gridCol = NSColor.labelColor.withAlphaComponent(light ? 0.09 : 0.14)
        let labelFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        let valFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)

        switch chart {
        case .kpi(let items):
            let cols = min(4, max(2, items.count))
            let gap: CGFloat = 14
            let pad: CGFloat = 10
            let cardW = (bounds.width - pad * 2 - CGFloat(cols - 1) * gap) / CGFloat(cols)
            let cardH: CGFloat = 82

            for (idx, item) in items.enumerated() {
                let c = idx % cols
                let r = idx / cols
                let rect = CGRect(
                    x: pad + CGFloat(c) * (cardW + gap),
                    y: pad + CGFloat(r) * (cardH + gap),
                    width: cardW,
                    height: cardH
                )
                let boxPath = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
                (light ? NSColor.white.withAlphaComponent(0.92) : NSColor.labelColor.withAlphaComponent(0.055)).setFill()
                boxPath.fill()
                item.color.withAlphaComponent(0.30).setStroke()
                boxPath.lineWidth = 1.0
                boxPath.stroke()

                // Left accent pill
                let barRect = CGRect(x: rect.minX + 10, y: rect.minY + 14, width: 4, height: rect.height - 28)
                item.color.setFill()
                NSBezierPath(roundedRect: barRect, xRadius: 2, yRadius: 2).fill()

                let lblAttr = NSAttributedString(string: item.label, attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor
                ])
                lblAttr.draw(at: CGPoint(x: rect.minX + 22, y: rect.minY + 13))

                let valAttr = NSAttributedString(string: item.valueText, attributes: [
                    .font: NSFont.systemFont(ofSize: 22, weight: .bold),
                    .foregroundColor: NSColor.labelColor
                ])
                valAttr.draw(at: CGPoint(x: rect.minX + 22, y: rect.minY + 36))

                if !item.delta.isEmpty {
                    let dAttr = NSAttributedString(string: item.delta, attributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
                        .foregroundColor: item.color
                    ])
                    let dSz = dAttr.size()
                    let pillRect = CGRect(
                        x: rect.maxX - dSz.width - 24,
                        y: rect.minY + 41,
                        width: dSz.width + 12,
                        height: dSz.height + 5
                    )
                    item.color.withAlphaComponent(0.15).setFill()
                    NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6).fill()
                    dAttr.draw(at: CGPoint(x: pillRect.minX + 6, y: pillRect.minY + 2.5))
                }
            }

        case .progress(let unit, let items):
            let padX: CGFloat = 10
            let rowH: CGFloat = 42
            for (idx, item) in items.enumerated() {
                let y = 10 + CGFloat(idx) * rowH
                let pctRatio = max(0.0, min(1.0, item.value / item.maxValue))
                let lAttr = NSAttributedString(string: item.label, attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: NSColor.labelColor
                ])
                lAttr.draw(at: CGPoint(x: padX, y: y))

                let rightStr = item.delta.isEmpty
                    ? "\(ChartPalette.formatNumber(item.value))\(unit) / \(ChartPalette.formatNumber(item.maxValue))\(unit)"
                    : "\(ChartPalette.formatNumber(item.value))\(unit) · \(item.delta)"
                let rAttr = NSAttributedString(string: rightStr, attributes: [
                    .font: valFont,
                    .foregroundColor: item.color
                ])
                let rSz = rAttr.size()
                rAttr.draw(at: CGPoint(x: bounds.width - padX - rSz.width, y: y + 1))

                let trackRect = CGRect(x: padX, y: y + 20, width: bounds.width - padX * 2, height: 10)
                NSColor.labelColor.withAlphaComponent(light ? 0.07 : 0.12).setFill()
                NSBezierPath(roundedRect: trackRect, xRadius: 5, yRadius: 5).fill()

                let fillW = max(8, trackRect.width * CGFloat(pctRatio))
                let fillRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: fillW, height: trackRect.height)
                let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: 5, yRadius: 5)
                ChartPalette.drawHorizontalGradient(
                    fillPath,
                    left: item.color.withAlphaComponent(0.75),
                    right: item.color,
                    in: fillRect
                )
            }

        case .bar(let horizontal, let unit, let labels, let series):
            if horizontal {
                let values = series.first?.values ?? []
                let maxVal = max(1.0, values.max() ?? 1.0)
                let labelW: CGFloat = 120
                let rightPad: CGFloat = 58
                let trackW = max(100, bounds.width - labelW - rightPad - 18)
                let rowH: CGFloat = 32

                for (idx, lbl) in labels.enumerated() {
                    let val = idx < values.count ? values[idx] : 0
                    let col = series.count == 1 ? ChartPalette.series[idx % ChartPalette.series.count] : series[0].color
                    let y = 12 + CGFloat(idx) * rowH

                    let lAttr = NSAttributedString(string: lbl, attributes: [.font: labelFont, .foregroundColor: NSColor.labelColor])
                    lAttr.draw(in: CGRect(x: 10, y: y + 4, width: labelW - 8, height: 18))

                    let trackRect = CGRect(x: labelW, y: y + 5, width: trackW, height: 16)
                    NSColor.labelColor.withAlphaComponent(light ? 0.055 : 0.11).setFill()
                    NSBezierPath(roundedRect: trackRect, xRadius: 5, yRadius: 5).fill()

                    let bw = max(4, trackW * CGFloat(max(0, val) / maxVal))
                    let barRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: bw, height: trackRect.height)
                    let barPath = NSBezierPath(roundedRect: barRect, xRadius: 5, yRadius: 5)
                    ChartPalette.drawHorizontalGradient(barPath, left: col.withAlphaComponent(0.75), right: col, in: barRect)

                    let vAttr = NSAttributedString(string: "\(ChartPalette.formatNumber(val))\(unit)", attributes: [
                        .font: valFont,
                        .foregroundColor: NSColor.secondaryLabelColor
                    ])
                    vAttr.draw(at: CGPoint(x: trackRect.maxX + 8, y: y + 5))
                }
            } else {
                let topPad: CGFloat = series.count > 1 ? 34 : 18
                let leftPad: CGFloat = 46
                let rightPad: CGFloat = 18
                let botPad: CGFloat = 34
                let plotRect = CGRect(x: leftPad, y: topPad, width: max(100, bounds.width - leftPad - rightPad), height: max(80, bounds.height - topPad - botPad))

                if series.count > 1 {
                    drawSeriesLegend(series, y: 8)
                }

                let maxVal = max(1.0, series.flatMap { $0.values }.max() ?? 1.0)
                drawYGrid(in: plotRect, maxVal: maxVal, unit: unit, gridCol: gridCol)

                let groupCount = max(1, labels.count)
                let groupW = plotRect.width / CGFloat(groupCount)
                let sCount = max(1, series.count)
                let innerGap: CGFloat = 6
                let barW = min(56, max(14, (groupW * 0.56 - CGFloat(sCount - 1) * innerGap) / CGFloat(sCount)))

                for g in 0..<groupCount {
                    let totalGroupBarsW = CGFloat(sCount) * barW + CGFloat(sCount - 1) * innerGap
                    let groupStartX = plotRect.minX + CGFloat(g) * groupW + (groupW - totalGroupBarsW) / 2

                    for (sIdx, ser) in series.enumerated() {
                        let v = g < ser.values.count ? max(0, ser.values[g]) : 0
                        let bh = max(2, plotRect.height * CGFloat(v / maxVal))
                        let bx = groupStartX + CGFloat(sIdx) * (barW + innerGap)
                        let by = plotRect.maxY - bh
                        let bRect = CGRect(x: bx, y: by, width: barW, height: bh)
                        let col = series.count == 1 ? ChartPalette.series[g % ChartPalette.series.count] : ser.color

                        let path = NSBezierPath(roundedRect: bRect, xRadius: 6, yRadius: 6)
                        ChartPalette.drawVerticalGradient(path, top: col, bottom: col.withAlphaComponent(0.72), in: bRect)

                        if series.count == 1 || barW >= 18 {
                            let vAttr = NSAttributedString(string: "\(ChartPalette.formatNumber(v))\(unit)", attributes: [
                                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
                                .foregroundColor: NSColor.secondaryLabelColor
                            ])
                            let vSz = vAttr.size()
                            vAttr.draw(at: CGPoint(x: bRect.midX - vSz.width / 2, y: max(topPad - 14, by - vSz.height - 3)))
                        }
                    }

                    let xStyle = NSMutableParagraphStyle()
                    xStyle.alignment = .center
                    xStyle.lineBreakMode = .byTruncatingTail
                    let lAttr = NSAttributedString(string: labels[g], attributes: [
                        .font: labelFont,
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: xStyle
                    ])
                    let lRect = CGRect(
                        x: plotRect.minX + CGFloat(g) * groupW + 4,
                        y: plotRect.maxY + 8,
                        width: max(20, groupW - 8),
                        height: 18
                    )
                    lAttr.draw(in: lRect)
                }
            }

        case .line(let filled, let unit, let labels, let series):
            let topPad: CGFloat = series.count > 1 ? 34 : 18
            let leftPad: CGFloat = 46
            let rightPad: CGFloat = 22
            let botPad: CGFloat = 34
            let plotRect = CGRect(x: leftPad, y: topPad, width: max(100, bounds.width - leftPad - rightPad), height: max(80, bounds.height - topPad - botPad))

            if series.count > 1 {
                drawSeriesLegend(series, y: 8)
            }

            let allVals = series.flatMap { $0.values }
            let maxVal = max(1.0, allVals.max() ?? 1.0)
            drawYGrid(in: plotRect, maxVal: maxVal, unit: unit, gridCol: gridCol)

            let n = max(1, labels.count)
            let stepX = n > 1 ? plotRect.width / CGFloat(n - 1) : plotRect.width / 2

            for (idx, lbl) in labels.enumerated() {
                let x = n > 1 ? (plotRect.minX + CGFloat(idx) * stepX) : plotRect.midX
                let lAttr = NSAttributedString(string: lbl, attributes: [.font: labelFont, .foregroundColor: NSColor.secondaryLabelColor])
                let lSz = lAttr.size()
                lAttr.draw(at: CGPoint(x: x - lSz.width / 2, y: plotRect.maxY + 8))
            }

            for ser in series {
                var pts: [CGPoint] = []
                for idx in 0..<n {
                    let v = idx < ser.values.count ? max(0, ser.values[idx]) : 0
                    let x = n > 1 ? (plotRect.minX + CGFloat(idx) * stepX) : plotRect.midX
                    let y = plotRect.maxY - plotRect.height * CGFloat(v / maxVal)
                    pts.append(CGPoint(x: x, y: y))
                }
                guard !pts.isEmpty else { continue }

                let linePath = NSBezierPath()
                linePath.move(to: pts[0])
                for i in 1..<pts.count {
                    let midX = (pts[i - 1].x + pts[i].x) / 2
                    linePath.curve(
                        to: pts[i],
                        controlPoint1: CGPoint(x: midX, y: pts[i - 1].y),
                        controlPoint2: CGPoint(x: midX, y: pts[i].y)
                    )
                }

                if filled && pts.count >= 2 {
                    let areaPath = linePath.copy() as! NSBezierPath
                    areaPath.line(to: CGPoint(x: pts.last!.x, y: plotRect.maxY))
                    areaPath.line(to: CGPoint(x: pts.first!.x, y: plotRect.maxY))
                    areaPath.close()
                    ChartPalette.drawVerticalGradient(
                        areaPath,
                        top: ser.color.withAlphaComponent(light ? 0.24 : 0.30),
                        bottom: ser.color.withAlphaComponent(0.01),
                        in: plotRect
                    )
                }

                ser.color.setStroke()
                linePath.lineWidth = 2.4
                linePath.lineJoinStyle = .round
                linePath.stroke()

                for (idx, pt) in pts.enumerated() {
                    let outer = NSBezierPath(ovalIn: CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9))
                    (light ? NSColor.white : NSColor.windowBackgroundColor).setFill()
                    outer.fill()
                    ser.color.setStroke()
                    outer.lineWidth = 2.2
                    outer.stroke()

                    if series.count == 1 && idx < ser.values.count {
                        let vAttr = NSAttributedString(string: "\(ChartPalette.formatNumber(ser.values[idx]))\(unit)", attributes: [
                            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold),
                            .foregroundColor: NSColor.secondaryLabelColor
                        ])
                        let vSz = vAttr.size()
                        vAttr.draw(at: CGPoint(x: pt.x - vSz.width / 2, y: max(topPad - 12, pt.y - vSz.height - 6)))
                    }
                }
            }

        case .pie(let donut, let unit, let centerLabel, let items):
            let total = items.reduce(0.0) { $0 + max(0, $1.value) }
            guard total > 0 else { return }
            let stacked = bounds.width < 400
            let groupW = min(bounds.width - 24, 620)
            let groupX = (bounds.width - groupW) / 2
            let radius: CGFloat = stacked
                ? min(64, max(38, (bounds.width - 60) / 3.4))
                : min(82, max(44, (bounds.height - 30) / 2))
            let center = stacked
                ? CGPoint(x: bounds.width / 2, y: radius + 16)
                : CGPoint(x: groupX + radius + 12, y: bounds.height / 2)
            var startAngle: CGFloat = -90

            for item in items {
                let val = max(0, item.value)
                let sweep = CGFloat(val / total) * 360.0
                let wedge = NSBezierPath()
                wedge.move(to: center)
                wedge.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: startAngle + sweep, clockwise: false)
                wedge.close()
                item.color.setFill()
                wedge.fill()
                (light ? NSColor.white : NSColor.windowBackgroundColor).setStroke()
                wedge.lineWidth = 1.8
                wedge.stroke()
                startAngle += sweep
            }

            if donut {
                let innerR = radius * 0.58
                let hole = NSBezierPath(ovalIn: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))
                (light ? NSColor.white.withAlphaComponent(0.95) : NSColor.controlBackgroundColor).setFill()
                hole.fill()

                let cText = centerLabel.isEmpty ? "\(ChartPalette.formatNumber(total))\(unit)" : centerLabel
                let cAttr = NSAttributedString(string: cText, attributes: [
                    .font: NSFont.systemFont(ofSize: radius < 56 ? 12.5 : 15, weight: .bold),
                    .foregroundColor: NSColor.labelColor
                ])
                let cSz = cAttr.size()
                cAttr.draw(at: CGPoint(x: center.x - cSz.width / 2, y: center.y - cSz.height / 2))
            }

            let legendX = stacked ? max(16, groupX + 8) : (center.x + radius + 28)
            let legendRight = groupX + groupW - 8
            let rowStep: CGFloat = stacked ? 22 : 26
            let startY = stacked
                ? (center.y + radius + 18)
                : max(14, (bounds.height - CGFloat(items.count) * rowStep) / 2)
            for (idx, item) in items.enumerated() {
                let ly = startY + CGFloat(idx) * rowStep
                if ly + 18 > bounds.height { break }
                item.color.setFill()
                NSBezierPath(roundedRect: CGRect(x: legendX, y: ly + 3, width: 11, height: 11), xRadius: 3.5, yRadius: 3.5).fill()

                let pct = Int(round((max(0, item.value) / total) * 100))
                let valStr = "\(ChartPalette.formatNumber(item.value))\(unit) (\(pct)%)"
                let vAttr = NSAttributedString(string: valStr, attributes: [
                    .font: valFont,
                    .foregroundColor: NSColor.secondaryLabelColor
                ])
                let vSz = vAttr.size()
                vAttr.draw(at: CGPoint(x: max(legendX + 100, legendRight - vSz.width), y: ly + 1))

                let maxLblW = max(50, (max(legendX + 100, legendRight - vSz.width)) - (legendX + 24))
                let lblStyle = NSMutableParagraphStyle()
                lblStyle.lineBreakMode = .byTruncatingTail
                let lblAttr = NSAttributedString(string: item.label, attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: lblStyle
                ])
                lblAttr.draw(in: CGRect(x: legendX + 20, y: ly, width: maxLblW, height: 18))
            }

        case .radar(let labels, let maxValue, let series):
            let topPad: CGFloat = series.count > 1 ? 32 : 14
            if series.count > 1 {
                drawSeriesLegend(series, y: 8)
            }
            let n = labels.count
            let radius = min(104, (bounds.height - topPad - 38) / 2)
            let center = CGPoint(x: bounds.width / 2, y: topPad + (bounds.height - topPad) / 2 + 4)

            // Concentric webs (4 rings)
            for ring in 1...4 {
                let rr = radius * CGFloat(ring) / 4.0
                let poly = NSBezierPath()
                for i in 0..<n {
                    let ang = -CGFloat.pi / 2 + (2 * .pi * CGFloat(i)) / CGFloat(n)
                    let pt = CGPoint(x: center.x + cos(ang) * rr, y: center.y + sin(ang) * rr)
                    if i == 0 { poly.move(to: pt) } else { poly.line(to: pt) }
                }
                poly.close()
                gridCol.setStroke()
                poly.lineWidth = 1.0
                poly.stroke()
            }

            // Axis spokes + labels
            for i in 0..<n {
                let ang = -CGFloat.pi / 2 + (2 * .pi * CGFloat(i)) / CGFloat(n)
                let edgePt = CGPoint(x: center.x + cos(ang) * radius, y: center.y + sin(ang) * radius)
                let spoke = NSBezierPath()
                spoke.move(to: center)
                spoke.line(to: edgePt)
                gridCol.setStroke()
                spoke.lineWidth = 1.0
                spoke.stroke()

                let lblPt = CGPoint(x: center.x + cos(ang) * (radius + 18), y: center.y + sin(ang) * (radius + 16))
                let attr = NSAttributedString(string: labels[i], attributes: [.font: labelFont, .foregroundColor: NSColor.labelColor])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: lblPt.x - sz.width / 2, y: lblPt.y - sz.height / 2))
            }

            // Series polygons
            for ser in series {
                let poly = NSBezierPath()
                var pts: [CGPoint] = []
                for i in 0..<n {
                    let v = i < ser.values.count ? max(0, min(maxValue, ser.values[i])) : 0
                    let r = radius * CGFloat(v / maxValue)
                    let ang = -CGFloat.pi / 2 + (2 * .pi * CGFloat(i)) / CGFloat(n)
                    let pt = CGPoint(x: center.x + cos(ang) * r, y: center.y + sin(ang) * r)
                    pts.append(pt)
                    if i == 0 { poly.move(to: pt) } else { poly.line(to: pt) }
                }
                poly.close()
                ser.color.withAlphaComponent(0.18).setFill()
                poly.fill()
                ser.color.setStroke()
                poly.lineWidth = 2.0
                poly.stroke()

                for pt in pts {
                    ser.color.setFill()
                    NSBezierPath(ovalIn: CGRect(x: pt.x - 3.2, y: pt.y - 3.2, width: 6.4, height: 6.4)).fill()
                }
            }

        case .fallback(let raw):
            let attr = NSAttributedString(string: raw, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ])
            attr.draw(in: bounds.insetBy(dx: 12, dy: 10))
        }
    }

    private func drawSeriesLegend(_ series: [Series], y: CGFloat) {
        var x: CGFloat = 14
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        for ser in series {
            ser.color.setFill()
            NSBezierPath(roundedRect: CGRect(x: x, y: y + 3, width: 9, height: 9), xRadius: 3, yRadius: 3).fill()
            let attr = NSAttributedString(string: ser.name, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
            attr.draw(at: CGPoint(x: x + 14, y: y))
            x += 14 + attr.size().width + 14
        }
    }

    private func drawYGrid(in plotRect: CGRect, maxVal: Double, unit: String, gridCol: NSColor) {
        let tickFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let steps = 4
        for s in 0...steps {
            let frac = CGFloat(s) / CGFloat(steps)
            let y = plotRect.maxY - plotRect.height * frac
            let line = NSBezierPath()
            line.move(to: CGPoint(x: plotRect.minX, y: y))
            line.line(to: CGPoint(x: plotRect.maxX, y: y))
            if s > 0 { line.setLineDash([3, 3], count: 2, phase: 0) }
            gridCol.setStroke()
            line.lineWidth = s == 0 ? 1.2 : 0.8
            line.stroke()

            let val = maxVal * Double(frac)
            let attr = NSAttributedString(string: "\(ChartPalette.formatNumber(val))\(unit)", attributes: [
                .font: tickFont,
                .foregroundColor: NSColor.tertiaryLabelColor
            ])
            let sz = attr.size()
            attr.draw(at: CGPoint(x: plotRect.minX - sz.width - 6, y: y - sz.height / 2))
        }
    }
}

final class MermaidDiagramView: NSView {
    override var isFlipped: Bool { true }

    private enum DiagramKind {
        case flowchart(horizontal: Bool, nodes: [FlowNode], edges: [FlowEdge], subgraphs: [FlowSubgraph])
        case sequence(participants: [SeqParticipant], messages: [SeqMessage])
        case pie(title: String, slices: [(label: String, value: Double)])
        case xychart(title: String, xLabels: [String], bars: [Double], line: [Double])
        case gantt(title: String, tasks: [GanttTask])
        case quadrant(title: String, xLeft: String, xRight: String, yBottom: String, yTop: String, qLabels: [String], points: [QuadPoint])
        case mindmap(root: MindNode)
        case fallback(String)
    }

    private enum NodeShape { case rect, rounded, pill, diamond, circle, cylinder }
    private struct FlowNode {
        let id: String
        var label: String
        var shape: NodeShape
        var subgraphId: String? = nil
        var layer: Int = 0
        var frame: CGRect = .zero
    }
    private struct FlowSubgraph {
        let id: String
        let title: String
        var frame: CGRect = .zero
    }
    private enum EdgeStyle { case solid, dashed, thick }
    private struct FlowEdge {
        let from: String
        let to: String
        let label: String
        let style: EdgeStyle
    }
    private struct SeqParticipant {
        let id: String
        var label: String
        var x: CGFloat = 0
        var width: CGFloat = 100
    }
    private struct SeqMessage {
        let from: String
        let to: String
        let text: String
        let dashed: Bool
    }
    private struct GanttTask {
        let section: String
        let label: String
        let status: String
        let start: Double
        let duration: Double
    }
    private struct QuadPoint {
        let label: String
        let x: Double
        let y: Double
    }
    private final class MindNode {
        let label: String
        let indent: Int
        var children: [MindNode] = []
        var pos: CGPoint = .zero
        var size: CGSize = .zero
        init(label: String, indent: Int) {
            self.label = label
            self.indent = indent
        }
    }

    private let source: String
    private var diagram: DiagramKind = .fallback("")
    private var computedSize = NSSize(width: 460, height: 150)

    private(set) var kindBadge: String = "MERMAID"
    private(set) var diagramTitle: String = ""
    var fitToWidth: Bool = true {
        didSet { needsDisplay = true }
    }

    init(source: String) {
        self.source = source
        super.init(frame: NSRect(x: 0, y: 0, width: 460, height: 150))
        parseAndLayout()
    }

    required init?(coder: NSCoder) {
        self.source = ""
        super.init(coder: coder)
    }

    override var intrinsicContentSize: NSSize {
        return computedSize
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        guard fitToWidth, computedSize.width > 0, width > 40 else { return computedSize.height }
        let scale = min(1.0, width / computedSize.width)
        return max(92, ceil(computedSize.height * scale))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    private func parseAndLayout() {
        let rawLinesPreserveIndent = source.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { line -> String in
                if let r = line.range(of: "%%") { return String(line[..<r.lowerBound]) }
                return line
            }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        let rawLines = rawLinesPreserveIndent.map { $0.trimmingCharacters(in: .whitespaces) }

        guard let first = rawLines.first else {
            diagram = .fallback("(empty mermaid diagram)")
            computedSize = NSSize(width: 340, height: 80)
            return
        }

        let lowFirst = first.lowercased()
        if lowFirst.hasPrefix("sequencediagram") {
            kindBadge = "SEQUENCE"
            parseSequence(Array(rawLines.dropFirst()))
        } else if lowFirst.hasPrefix("pie") {
            kindBadge = "PIE"
            parsePie(rawLines)
        } else if lowFirst.hasPrefix("xychart") {
            kindBadge = "XY CHART"
            parseXYChart(Array(rawLines.dropFirst()))
        } else if lowFirst.hasPrefix("gantt") {
            kindBadge = "GANTT"
            parseGantt(Array(rawLines.dropFirst()))
        } else if lowFirst.hasPrefix("quadrantchart") {
            kindBadge = "QUADRANT"
            parseQuadrant(Array(rawLines.dropFirst()))
        } else if lowFirst.hasPrefix("mindmap") {
            kindBadge = "MINDMAP"
            parseMindmap(Array(rawLinesPreserveIndent.dropFirst()))
        } else if lowFirst.hasPrefix("graph") || lowFirst.hasPrefix("flowchart") {
            kindBadge = "FLOWCHART"
            let horizontal = lowFirst.contains(" lr") || lowFirst.contains(" rl")
            parseFlowchart(Array(rawLines.dropFirst()), horizontal: horizontal)
        } else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 460, height: max(90, CGFloat(rawLines.count) * 18 + 30))
        }
    }

    private func parseNodeToken(_ raw: String) -> (id: String, label: String?, shape: NodeShape) {
        let s = raw.trimmingCharacters(in: .whitespaces)
        let patterns: [(String, NodeShape)] = [
            (#"^([A-Za-z0-9_.-]+)\[\((.+)\)\]$"#, .cylinder),
            (#"^([A-Za-z0-9_.-]+)\(\((.+)\)\)$"#, .circle),
            (#"^([A-Za-z0-9_.-]+)\(\[(.+)\]\)$"#, .pill),
            (#"^([A-Za-z0-9_.-]+)\{(.+)\}$"#, .diamond),
            (#"^([A-Za-z0-9_.-]+)\((.+)\)$"#, .rounded),
            (#"^([A-Za-z0-9_.-]+)\[(.+)\]$"#, .rect)
        ]
        let ns = s as NSString
        for (pat, shape) in patterns {
            if let rx = try? NSRegularExpression(pattern: pat),
               let m = rx.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                let id = ns.substring(with: m.range(at: 1))
                let lbl = ns.substring(with: m.range(at: 2))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    .replacingOccurrences(of: "<br/>", with: "\n")
                    .replacingOccurrences(of: "<br>", with: "\n")
                return (id, lbl.isEmpty ? id : lbl, shape)
            }
        }
        return (s, nil, .rect)
    }

    private func parseFlowchart(_ lines: [String], horizontal: Bool) {
        var nodeOrder: [String] = []
        var nodeMap: [String: FlowNode] = [:]
        var edges: [FlowEdge] = []
        var subgraphs: [FlowSubgraph] = []
        var subgraphStack: [String] = []

        func ensureNode(_ rawTok: String) -> String {
            let parsed = parseNodeToken(rawTok)
            guard !parsed.id.isEmpty else { return "" }
            if var existing = nodeMap[parsed.id] {
                if let newLbl = parsed.label {
                    existing.label = newLbl
                    existing.shape = parsed.shape
                }
                if existing.subgraphId == nil, let sg = subgraphStack.last {
                    existing.subgraphId = sg
                }
                nodeMap[parsed.id] = existing
            } else {
                nodeOrder.append(parsed.id)
                nodeMap[parsed.id] = FlowNode(
                    id: parsed.id,
                    label: parsed.label ?? parsed.id,
                    shape: parsed.shape,
                    subgraphId: subgraphStack.last
                )
            }
            return parsed.id
        }

        let inlineSolidRx = try! NSRegularExpression(pattern: #"\s+--\s+([^->]+?)\s+-->\s+"#)
        let inlineDashRx = try! NSRegularExpression(pattern: #"\s+-\.\s+([^->]+?)\s+\.->\s+"#)
        let inlineThickRx = try! NSRegularExpression(pattern: #"\s+==\s+([^=>]+?)\s+==>\s+"#)
        let edgeSplitterRx = try! NSRegularExpression(pattern: #"\s*(-\.->|-->|==>|---|->)(?:\|([^|]+)\|)?\s*"#)

        for rawLine in lines {
            let low = rawLine.lowercased()
            if low.hasPrefix("subgraph ") {
                let rest = String(rawLine.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                let sgTitle: String
                let sgId: String
                if let brOpen = rest.firstIndex(of: "["), let brClose = rest.lastIndex(of: "]"), brOpen < brClose {
                    sgId = String(rest[..<brOpen]).trimmingCharacters(in: .whitespaces)
                    sgTitle = String(rest[rest.index(after: brOpen)..<brClose]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                } else {
                    sgId = rest
                    sgTitle = rest
                }
                if !sgId.isEmpty {
                    subgraphStack.append(sgId)
                    if !subgraphs.contains(where: { $0.id == sgId }) {
                        subgraphs.append(FlowSubgraph(id: sgId, title: sgTitle))
                    }
                }
                continue
            }
            if low == "end" {
                if !subgraphStack.isEmpty { subgraphStack.removeLast() }
                continue
            }
            if low.hasPrefix("classdef") || low.hasPrefix("class ") || low.hasPrefix("style ") || low.hasPrefix("linkstyle") || low.hasPrefix("direction ") {
                continue
            }

            var line = rawLine
            for (rx, repl) in [
                (inlineSolidRx, " -->|$1| "),
                (inlineDashRx, " -.->|$1| "),
                (inlineThickRx, " ==>|$1| ")
            ] {
                line = rx.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: (line as NSString).length), withTemplate: repl)
            }

            let ns = line as NSString
            let matches = edgeSplitterRx.matches(in: line, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty {
                for part in line.components(separatedBy: ";") where !part.trimmingCharacters(in: .whitespaces).isEmpty {
                    _ = ensureNode(part)
                }
                continue
            }

            var cursor = 0
            var prevToken: String? = nil
            for m in matches {
                let leftRaw = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                let leftId = leftRaw.trimmingCharacters(in: .whitespaces).isEmpty ? (prevToken ?? "") : ensureNode(leftRaw)
                let arrow = ns.substring(with: m.range(at: 1))
                let label = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces) : ""
                let style: EdgeStyle = arrow.contains(".") ? .dashed : (arrow.contains("=") ? .thick : .solid)

                cursor = NSMaxRange(m.range)
                let nextLoc = (matches.first(where: { $0.range.location > m.range.location })?.range.location) ?? ns.length
                let rightRaw = ns.substring(with: NSRange(location: cursor, length: nextLoc - cursor))
                let rightTargets = rightRaw.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                for rTok in rightTargets {
                    let rId = ensureNode(rTok)
                    if !leftId.isEmpty && !rId.isEmpty {
                        edges.append(FlowEdge(from: leftId, to: rId, label: label, style: style))
                        prevToken = rId
                    }
                }
            }
        }

        var nodes = nodeOrder.compactMap { nodeMap[$0] }
        guard !nodes.isEmpty else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 360, height: 100)
            return
        }

        var layerOf: [String: Int] = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, 0) })
        let maxIter = max(1, nodes.count)
        for _ in 0..<maxIter {
            var changed = false
            for e in edges {
                let u = layerOf[e.from] ?? 0
                let v = layerOf[e.to] ?? 0
                if u + 1 > v && u + 1 < nodes.count {
                    layerOf[e.to] = u + 1
                    changed = true
                }
            }
            if !changed { break }
        }

        for i in nodes.indices {
            nodes[i].layer = layerOf[nodes[i].id] ?? 0
        }

        let maxLayer = nodes.map { $0.layer }.max() ?? 0
        let labelFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        var nodeSizes: [String: CGSize] = [:]
        for n in nodes {
            let txtSize = (n.label as NSString).size(withAttributes: [.font: labelFont])
            var w = max(84, ceil(txtSize.width + 28))
            var h = max(38, ceil(txtSize.height + 18))
            if n.shape == .diamond {
                w = max(98, ceil(txtSize.width + 48))
                h = max(50, ceil(txtSize.height + 28))
            } else if n.shape == .circle {
                let side = max(w, h, 54)
                w = side; h = side
            }
            nodeSizes[n.id] = CGSize(width: w, height: h)
        }

        let pad: CGFloat = subgraphs.isEmpty ? 24 : 36
        let gapMain: CGFloat = 54
        let gapCross: CGFloat = 28

        var layerBuckets: [[Int]] = Array(repeating: [], count: maxLayer + 1)
        for i in nodes.indices {
            layerBuckets[nodes[i].layer].append(i)
        }

        if horizontal {
            var xCursor = pad
            var maxTotalH: CGFloat = 0
            for l in 0...maxLayer {
                let indices = layerBuckets[l]
                let colW = indices.map { nodeSizes[nodes[$0].id]?.width ?? 90 }.max() ?? 90
                let colH = indices.reduce(0) { $0 + (nodeSizes[nodes[$1].id]?.height ?? 40) } + CGFloat(max(0, indices.count - 1)) * gapCross
                maxTotalH = max(maxTotalH, colH + pad * 2)
                var yCursor = pad
                for idx in indices {
                    let sz = nodeSizes[nodes[idx].id] ?? CGSize(width: 90, height: 40)
                    nodes[idx].frame = CGRect(x: xCursor + (colW - sz.width) / 2, y: yCursor, width: sz.width, height: sz.height)
                    yCursor += sz.height + gapCross
                }
                xCursor += colW + gapMain
            }
            let totalW = max(340, xCursor - gapMain + pad)
            let totalH = max(130, maxTotalH)
            for l in 0...maxLayer {
                let indices = layerBuckets[l]
                let colH = indices.reduce(0) { $0 + nodes[$1].frame.height } + CGFloat(max(0, indices.count - 1)) * gapCross
                let offset = (totalH - colH) / 2 - pad
                for idx in indices { nodes[idx].frame.origin.y += offset }
            }
            computedSize = NSSize(width: totalW, height: totalH)
        } else {
            var yCursor = pad
            var maxTotalW: CGFloat = 0
            for l in 0...maxLayer {
                let indices = layerBuckets[l]
                let rowH = indices.map { nodeSizes[nodes[$0].id]?.height ?? 40 }.max() ?? 40
                let rowW = indices.reduce(0) { $0 + (nodeSizes[nodes[$1].id]?.width ?? 90) } + CGFloat(max(0, indices.count - 1)) * gapCross
                maxTotalW = max(maxTotalW, rowW + pad * 2)
                var xCursor = pad
                for idx in indices {
                    let sz = nodeSizes[nodes[idx].id] ?? CGSize(width: 90, height: 40)
                    nodes[idx].frame = CGRect(x: xCursor, y: yCursor + (rowH - sz.height) / 2, width: sz.width, height: sz.height)
                    xCursor += sz.width + gapCross
                }
                yCursor += rowH + gapMain
            }
            let totalW = max(360, maxTotalW)
            let totalH = max(130, yCursor - gapMain + pad)
            for l in 0...maxLayer {
                let indices = layerBuckets[l]
                let rowW = indices.reduce(0) { $0 + nodes[$1].frame.width } + CGFloat(max(0, indices.count - 1)) * gapCross
                let offset = (totalW - rowW) / 2 - pad
                for idx in indices { nodes[idx].frame.origin.x += offset }
            }
            computedSize = NSSize(width: totalW, height: totalH)
        }

        for i in subgraphs.indices {
            let members = nodes.filter { $0.subgraphId == subgraphs[i].id }
            guard !members.isEmpty else { continue }
            var unionRect = members[0].frame
            for m in members.dropFirst() {
                unionRect = unionRect.union(m.frame)
            }
            subgraphs[i].frame = CGRect(
                x: unionRect.minX - 14,
                y: unionRect.minY - 26,
                width: unionRect.width + 28,
                height: unionRect.height + 38
            )
        }

        diagram = .flowchart(horizontal: horizontal, nodes: nodes, edges: edges, subgraphs: subgraphs)
    }

    private func parseSequence(_ lines: [String]) {
        var partOrder: [String] = []
        var partMap: [String: SeqParticipant] = [:]
        var msgs: [SeqMessage] = []

        func ensurePart(_ id: String, label: String? = nil) {
            let clean = id.trimmingCharacters(in: .whitespaces)
            guard !clean.isEmpty else { return }
            if var ex = partMap[clean] {
                if let l = label { ex.label = l; partMap[clean] = ex }
            } else {
                partOrder.append(clean)
                partMap[clean] = SeqParticipant(id: clean, label: label ?? clean)
            }
        }

        let partRx = try! NSRegularExpression(pattern: #"^(?:participant|actor)\s+([A-Za-z0-9_.-]+)(?:\s+as\s+(.+))?$"#, options: .caseInsensitive)
        let msgRx = try! NSRegularExpression(pattern: #"^([A-Za-z0-9_.-]+)\s*(-->>|->>|-->|->)\s*([A-Za-z0-9_.-]+)\s*:\s*(.*)$"#)

        for line in lines {
            let ns = line as NSString
            if let m = partRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let id = ns.substring(with: m.range(at: 1))
                let lbl = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces) : id
                ensurePart(id, label: lbl)
            } else if let m = msgRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let from = ns.substring(with: m.range(at: 1))
                let arrow = ns.substring(with: m.range(at: 2))
                let to = ns.substring(with: m.range(at: 3))
                let text = ns.substring(with: m.range(at: 4)).trimmingCharacters(in: .whitespaces)
                ensurePart(from)
                ensurePart(to)
                msgs.append(SeqMessage(from: from, to: to, text: text, dashed: arrow.contains("--")))
            }
        }

        var parts = partOrder.compactMap { partMap[$0] }
        guard !parts.isEmpty else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 360, height: 100)
            return
        }

        let colGap: CGFloat = 148
        let pad: CGFloat = 24
        let headerFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        var xCursor = pad
        for i in parts.indices {
            let w = max(94, (parts[i].label as NSString).size(withAttributes: [.font: headerFont]).width + 26)
            parts[i].width = w
            parts[i].x = xCursor + w / 2
            xCursor += max(colGap, w + 38)
        }
        let totalW = max(360, xCursor - 18)
        let totalH = max(150, 74 + CGFloat(msgs.count) * 42 + 44)
        diagram = .sequence(participants: parts, messages: msgs)
        computedSize = NSSize(width: totalW, height: totalH)
    }

    private func parsePie(_ lines: [String]) {
        var title = ""
        var slices: [(String, Double)] = []
        let sliceRx = try! NSRegularExpression(pattern: #"^"([^"]+)"\s*:\s*([0-9]+(?:\.[0-9]+)?)"#)

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("pie") {
                if let r = low.range(of: "title ") {
                    title = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            if low.hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                continue
            }
            let ns = line as NSString
            if let m = sliceRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
               let val = Double(ns.substring(with: m.range(at: 2))), val > 0 {
                slices.append((ns.substring(with: m.range(at: 1)), val))
            }
        }
        guard !slices.isEmpty else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 340, height: 100)
            return
        }
        diagramTitle = title
        diagram = .pie(title: title, slices: slices)
        computedSize = NSSize(width: 440, height: max(165, CGFloat(slices.count) * 24 + 44))
    }

    private func parseBracketList(_ raw: String) -> [String] {
        guard let open = raw.firstIndex(of: "["), let close = raw.lastIndex(of: "]"), open < close else {
            return []
        }
        let inner = String(raw[raw.index(after: open)..<close])
        return inner.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) }
            .filter { !$0.isEmpty }
    }

    private func parseXYChart(_ lines: [String]) {
        var title = ""
        var xLabels: [String] = []
        var bars: [Double] = []
        var lineVals: [Double] = []

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            } else if low.hasPrefix("x-axis") {
                xLabels = parseBracketList(line)
            } else if low.hasPrefix("bar") {
                bars = parseBracketList(line).compactMap { Double($0) }
            } else if low.hasPrefix("line") {
                lineVals = parseBracketList(line).compactMap { Double($0) }
            }
        }

        let count = max(xLabels.count, max(bars.count, lineVals.count))
        guard count > 0, (!bars.isEmpty || !lineVals.isEmpty) else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 440, height: 110)
            return
        }
        if xLabels.isEmpty {
            xLabels = (1...count).map { "\($0)" }
        }
        diagramTitle = title
        diagram = .xychart(title: title, xLabels: xLabels, bars: bars, line: lineVals)
        computedSize = NSSize(width: max(520, CGFloat(count) * 78 + 90), height: 265)
    }

    private func parseGantt(_ lines: [String]) {
        var title = ""
        var currentSection = "Phase"
        var tasks: [GanttTask] = []
        var cursorStart: Double = 0

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if low.hasPrefix("section ") {
                currentSection = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if low.hasPrefix("dateformat") || low.hasPrefix("axisformat") || low.hasPrefix("excludes") {
                continue
            }
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let taskName = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let metaParts = String(line[line.index(after: colonIdx)...])
                .components(separatedBy: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }

            var status = "normal"
            var nums: [Double] = []
            for p in metaParts {
                let lp = p.lowercased()
                if ["done", "active", "crit", "milestone"].contains(lp) {
                    status = lp
                } else {
                    let stripped = lp.replacingOccurrences(of: #"[^0-9.]"#, with: "", options: .regularExpression)
                    if let d = Double(stripped) { nums.append(d) }
                }
            }

            let start: Double
            let dur: Double
            if nums.count >= 2 {
                start = max(0, nums[nums.count - 2])
                dur = max(0.5, nums[nums.count - 1])
            } else if nums.count == 1 {
                start = cursorStart
                dur = max(0.5, nums[0])
            } else {
                start = cursorStart
                dur = 2.0
            }
            cursorStart = start + dur
            tasks.append(GanttTask(section: currentSection, label: taskName, status: status, start: start, duration: dur))
        }

        guard !tasks.isEmpty else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 440, height: 110)
            return
        }
        diagramTitle = title
        diagram = .gantt(title: title, tasks: tasks)
        computedSize = NSSize(width: 560, height: max(145, CGFloat(tasks.count) * 38 + 44))
    }

    private func parseQuadrant(_ lines: [String]) {
        var title = ""
        var xLeft = "Low"
        var xRight = "High"
        var yBottom = "Low"
        var yTop = "High"
        var qLabels = ["Q1", "Q2", "Q3", "Q4"]
        var points: [QuadPoint] = []
        let ptRx = try! NSRegularExpression(pattern: #"^(.+?)\s*:\s*\[\s*([0-9.]+)\s*,\s*([0-9.]+)\s*\]"#)

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if low.hasPrefix("x-axis ") {
                let parts = String(line.dropFirst(7)).components(separatedBy: "-->")
                if parts.count == 2 {
                    xLeft = parts[0].trimmingCharacters(in: .whitespaces)
                    xRight = parts[1].trimmingCharacters(in: .whitespaces)
                }
            } else if low.hasPrefix("y-axis ") {
                let parts = String(line.dropFirst(7)).components(separatedBy: "-->")
                if parts.count == 2 {
                    yBottom = parts[0].trimmingCharacters(in: .whitespaces)
                    yTop = parts[1].trimmingCharacters(in: .whitespaces)
                }
            } else if low.hasPrefix("quadrant-1 ") {
                qLabels[0] = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else if low.hasPrefix("quadrant-2 ") {
                qLabels[1] = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else if low.hasPrefix("quadrant-3 ") {
                qLabels[2] = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else if low.hasPrefix("quadrant-4 ") {
                qLabels[3] = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else {
                let ns = line as NSString
                if let m = ptRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                   let px = Double(ns.substring(with: m.range(at: 2))),
                   let py = Double(ns.substring(with: m.range(at: 3))) {
                    let lbl = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                    points.append(QuadPoint(label: lbl, x: max(0.03, min(0.97, px)), y: max(0.03, min(0.97, py))))
                }
            }
        }

        diagramTitle = title
        diagram = .quadrant(title: title, xLeft: xLeft, xRight: xRight, yBottom: yBottom, yTop: yTop, qLabels: qLabels, points: points)
        computedSize = NSSize(width: 560, height: 335)
    }

    private func parseMindmap(_ lines: [String]) {
        var stack: [MindNode] = []
        var root: MindNode?

        func cleanMindLabel(_ raw: String) -> String {
            var s = raw.trimmingCharacters(in: .whitespaces)
            for (open, close) in [("((", "))"), ("(", ")"), ("[", "]"), ("{{", "}}"), ("{", "}")] {
                if s.hasPrefix(open) && s.hasSuffix(close) && s.count > open.count + close.count {
                    s = String(s.dropFirst(open.count).dropLast(close.count))
                    break
                }
            }
            if s.hasPrefix("root") && s.count > 4 {
                let tail = String(s.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                return cleanMindLabel(tail)
            }
            return s.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        }

        for line in lines {
            let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            let label = cleanMindLabel(line)
            guard !label.isEmpty else { continue }
            let node = MindNode(label: label, indent: indent)
            if root == nil {
                root = node
                stack = [node]
            } else {
                while stack.count > 1 && stack.last!.indent >= indent {
                    stack.removeLast()
                }
                stack.last?.children.append(node)
                stack.append(node)
            }
        }

        guard let r = root else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 360, height: 100)
            return
        }

        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        func computeSizes(_ n: MindNode) {
            let sz = (n.label as NSString).size(withAttributes: [.font: font])
            n.size = CGSize(width: max(76, ceil(sz.width + 24)), height: 30)
            for c in n.children { computeSizes(c) }
        }
        computeSizes(r)

        let leafGapY: CGFloat = 14
        let colGapX: CGFloat = 42
        var leafY: CGFloat = 20
        var maxX: CGFloat = 0

        func layoutNode(_ n: MindNode, x: CGFloat) -> CGFloat {
            maxX = max(maxX, x + n.size.width)
            if n.children.isEmpty {
                let cy = leafY + n.size.height / 2
                n.pos = CGPoint(x: x, y: cy)
                leafY += n.size.height + leafGapY
                return cy
            }
            var childYs: [CGFloat] = []
            for c in n.children {
                childYs.append(layoutNode(c, x: x + n.size.width + colGapX))
            }
            let cy = (childYs.first! + childYs.last!) / 2
            n.pos = CGPoint(x: x, y: cy)
            return cy
        }

        _ = layoutNode(r, x: 20)
        diagram = .mindmap(root: r)
        computedSize = NSSize(width: max(420, maxX + 24), height: max(140, leafY + 8))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let light = isLightThemeActive()

        let shouldCenterHorizontally: Bool = {
            switch diagram {
            case .flowchart, .sequence, .pie, .mindmap: return true
            default: return false
            }
        }()
        let fitScale: CGFloat = (fitToWidth && computedSize.width > 0 && bounds.width > 0)
            ? min(1.0, bounds.width / computedSize.width)
            : 1.0
        let scaledCanvasW = bounds.width / max(0.01, fitScale)
        let centerDx = shouldCenterHorizontally ? max(0, (scaledCanvasW - computedSize.width) / 2) : 0
        let needsTransform = (fitScale < 0.999 || centerDx > 0.5)
        if needsTransform, let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            if fitScale < 0.999 {
                ctx.scaleBy(x: fitScale, y: fitScale)
            }
            if centerDx > 0.5 {
                ctx.translateBy(x: centerDx, y: 0)
            }
        }
        defer {
            if needsTransform, let ctx = NSGraphicsContext.current?.cgContext {
                ctx.restoreGState()
            }
        }

        switch diagram {
        case .flowchart(let horizontal, let nodes, let edges, let subgraphs):
            let byId = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
            let edgeColor = light ? NSColor.black.withAlphaComponent(0.42) : NSColor.white.withAlphaComponent(0.55)
            let edgeFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)

            // 1. Subgraph containers
            let sgFont = NSFont.systemFont(ofSize: 11, weight: .bold)
            for (idx, sg) in subgraphs.enumerated() where sg.frame.width > 0 {
                let sgCol = ChartPalette.series[idx % ChartPalette.series.count]
                let sgPath = NSBezierPath(roundedRect: sg.frame, xRadius: 12, yRadius: 12)
                sgCol.withAlphaComponent(light ? 0.055 : 0.10).setFill()
                sgPath.fill()
                sgCol.withAlphaComponent(0.35).setStroke()
                sgPath.lineWidth = 1.2
                sgPath.setLineDash([5, 3], count: 2, phase: 0)
                sgPath.stroke()

                let tAttr = NSAttributedString(string: sg.title, attributes: [.font: sgFont, .foregroundColor: sgCol])
                tAttr.draw(at: CGPoint(x: sg.frame.minX + 12, y: sg.frame.minY + 6))
            }

            // 2. Edges (including smooth loop/back-edge arcs)
            for e in edges {
                guard let u = byId[e.from], let v = byId[e.to] else { continue }
                let isBackEdge = u.layer >= v.layer && u.id != v.id
                let start: CGPoint
                let end: CGPoint
                let path = NSBezierPath()
                var labelMid = CGPoint.zero

                if isBackEdge {
                    if horizontal {
                        start = CGPoint(x: u.frame.midX, y: u.frame.maxY)
                        end = CGPoint(x: v.frame.midX, y: v.frame.maxY)
                        let loopY = max(start.y, end.y) + 34
                        path.move(to: start)
                        path.curve(to: end, controlPoint1: CGPoint(x: start.x, y: loopY), controlPoint2: CGPoint(x: end.x, y: loopY))
                        labelMid = CGPoint(x: (start.x + end.x) / 2, y: loopY - 8)
                    } else {
                        start = CGPoint(x: u.frame.maxX, y: u.frame.midY)
                        end = CGPoint(x: v.frame.maxX, y: v.frame.midY)
                        let loopX = max(start.x, end.x) + 36
                        path.move(to: start)
                        path.curve(to: end, controlPoint1: CGPoint(x: loopX, y: start.y), controlPoint2: CGPoint(x: loopX, y: end.y))
                        labelMid = CGPoint(x: loopX - 10, y: (start.y + end.y) / 2)
                    }
                } else if horizontal {
                    start = CGPoint(x: u.frame.maxX, y: u.frame.midY)
                    end = CGPoint(x: v.frame.minX, y: v.frame.midY)
                    let midX = (start.x + end.x) / 2
                    path.move(to: start)
                    path.curve(to: end, controlPoint1: CGPoint(x: midX, y: start.y), controlPoint2: CGPoint(x: midX, y: end.y))
                    labelMid = CGPoint(x: midX, y: (start.y + end.y) / 2)
                } else {
                    start = CGPoint(x: u.frame.midX, y: u.frame.maxY)
                    end = CGPoint(x: v.frame.midX, y: v.frame.minY)
                    let midY = (start.y + end.y) / 2
                    path.move(to: start)
                    path.curve(to: end, controlPoint1: CGPoint(x: start.x, y: midY), controlPoint2: CGPoint(x: end.x, y: midY))
                    labelMid = CGPoint(x: (start.x + end.x) / 2, y: midY)
                }

                path.lineWidth = e.style == .thick ? 2.6 : 1.7
                if e.style == .dashed {
                    path.setLineDash([5, 4], count: 2, phase: 0)
                }
                edgeColor.setStroke()
                path.stroke()

                let angle: CGFloat = isBackEdge
                    ? (horizontal ? -.pi / 2 : .pi)
                    : (horizontal ? (end.x >= start.x ? 0 : .pi) : (end.y >= start.y ? .pi / 2 : -.pi / 2))
                let arrLen: CGFloat = 7.5
                let arr = NSBezierPath()
                arr.move(to: end)
                arr.line(to: CGPoint(x: end.x - arrLen * cos(angle - 0.45), y: end.y - arrLen * sin(angle - 0.45)))
                arr.line(to: CGPoint(x: end.x - arrLen * cos(angle + 0.45), y: end.y - arrLen * sin(angle + 0.45)))
                arr.close()
                edgeColor.setFill()
                arr.fill()

                if !e.label.isEmpty {
                    let attr = NSAttributedString(string: e.label, attributes: [.font: edgeFont, .foregroundColor: NSColor.labelColor])
                    let sz = attr.size()
                    let pill = NSRect(x: labelMid.x - sz.width / 2 - 5, y: labelMid.y - sz.height / 2 - 2, width: sz.width + 10, height: sz.height + 4)
                    (light ? NSColor.white.withAlphaComponent(0.96) : NSColor.windowBackgroundColor.withAlphaComponent(0.96)).setFill()
                    NSBezierPath(roundedRect: pill, xRadius: 5, yRadius: 5).fill()
                    attr.draw(at: CGPoint(x: labelMid.x - sz.width / 2, y: labelMid.y - sz.height / 2))
                }
            }

            // 3. Nodes
            let lblFont = NSFont.systemFont(ofSize: 12, weight: .medium)
            for n in nodes {
                let accent: NSColor = n.shape == .diamond ? ChartPalette.amber : ChartPalette.series[n.layer % ChartPalette.series.count]
                let fillTop = accent.withAlphaComponent(light ? 0.15 : 0.25)
                let fillBot = accent.withAlphaComponent(light ? 0.08 : 0.16)
                let strokeCol = accent.withAlphaComponent(0.8)

                let path: NSBezierPath
                switch n.shape {
                case .rect, .cylinder:
                    path = NSBezierPath(roundedRect: n.frame, xRadius: 9, yRadius: 9)
                case .rounded, .pill:
                    path = NSBezierPath(roundedRect: n.frame, xRadius: n.frame.height / 2, yRadius: n.frame.height / 2)
                case .circle:
                    path = NSBezierPath(ovalIn: n.frame)
                case .diamond:
                    let d = NSBezierPath()
                    d.move(to: CGPoint(x: n.frame.midX, y: n.frame.minY))
                    d.line(to: CGPoint(x: n.frame.maxX, y: n.frame.midY))
                    d.line(to: CGPoint(x: n.frame.midX, y: n.frame.maxY))
                    d.line(to: CGPoint(x: n.frame.minX, y: n.frame.midY))
                    d.close()
                    path = d
                }

                ChartPalette.drawVerticalGradient(path, top: fillTop, bottom: fillBot, in: n.frame)
                strokeCol.setStroke()
                path.lineWidth = 1.4
                path.stroke()

                let pStyle = NSMutableParagraphStyle()
                pStyle.alignment = .center
                let attr = NSAttributedString(string: n.label, attributes: [
                    .font: lblFont,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: pStyle
                ])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: n.frame.midX - sz.width / 2, y: n.frame.midY - sz.height / 2))
            }

        case .sequence(let participants, let messages):
            let xById = Dictionary(uniqueKeysWithValues: participants.map { ($0.id, $0.x) })
            let hdrFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let msgFont = NSFont.systemFont(ofSize: 11, weight: .medium)
            let lineColor = NSColor.labelColor.withAlphaComponent(0.22)

            for (idx, p) in participants.enumerated() {
                let col = ChartPalette.series[idx % ChartPalette.series.count]
                let topBox = NSRect(x: p.x - p.width / 2, y: 14, width: p.width, height: 30)
                let boxPath = NSBezierPath(roundedRect: topBox, xRadius: 8, yRadius: 8)
                col.withAlphaComponent(light ? 0.13 : 0.23).setFill()
                boxPath.fill()
                col.withAlphaComponent(0.75).setStroke()
                boxPath.lineWidth = 1.3
                boxPath.stroke()

                let attr = NSAttributedString(string: p.label, attributes: [.font: hdrFont, .foregroundColor: NSColor.labelColor])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: topBox.midX - sz.width / 2, y: topBox.midY - sz.height / 2))

                let life = NSBezierPath()
                life.move(to: CGPoint(x: p.x, y: 44))
                life.line(to: CGPoint(x: p.x, y: bounds.height - 14))
                life.setLineDash([4, 4], count: 2, phase: 0)
                lineColor.setStroke()
                life.stroke()
            }

            let arrowColor = NSColor.labelColor.withAlphaComponent(0.75)
            for (idx, m) in messages.enumerated() {
                guard let x1 = xById[m.from], let x2 = xById[m.to] else { continue }
                let y = 76 + CGFloat(idx) * 42
                let line = NSBezierPath()
                line.move(to: CGPoint(x: x1, y: y))
                line.line(to: CGPoint(x: x2, y: y))
                line.lineWidth = 1.6
                if m.dashed { line.setLineDash([5, 3], count: 2, phase: 0) }
                arrowColor.setStroke()
                line.stroke()

                let dir: CGFloat = x2 >= x1 ? 1 : -1
                let arr = NSBezierPath()
                arr.move(to: CGPoint(x: x2, y: y))
                arr.line(to: CGPoint(x: x2 - 7.5 * dir, y: y - 4.2))
                arr.line(to: CGPoint(x: x2 - 7.5 * dir, y: y + 4.2))
                arr.close()
                arrowColor.setFill()
                arr.fill()

                let attr = NSAttributedString(string: m.text, attributes: [.font: msgFont, .foregroundColor: NSColor.labelColor])
                let sz = attr.size()
                let pill = NSRect(x: (x1 + x2) / 2 - sz.width / 2 - 5, y: y - sz.height - 7, width: sz.width + 10, height: sz.height + 3)
                (light ? NSColor.white.withAlphaComponent(0.92) : NSColor.windowBackgroundColor.withAlphaComponent(0.92)).setFill()
                NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
                attr.draw(at: CGPoint(x: (x1 + x2) / 2 - sz.width / 2, y: y - sz.height - 5))
            }

        case .pie(_, let slices):
            let total = slices.reduce(0) { $0 + $1.value }
            guard total > 0 else { return }
            let radius: CGFloat = min(68, (bounds.height - 28) / 2)
            let center = CGPoint(x: 42 + radius, y: bounds.height / 2)
            var startAngle: CGFloat = -90

            for (idx, s) in slices.enumerated() {
                let sweep = CGFloat(s.value / total) * 360.0
                let col = ChartPalette.series[idx % ChartPalette.series.count]
                let wedge = NSBezierPath()
                wedge.move(to: center)
                wedge.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: startAngle + sweep, clockwise: false)
                wedge.close()
                col.setFill()
                wedge.fill()
                (light ? NSColor.white : NSColor.windowBackgroundColor).setStroke()
                wedge.lineWidth = 1.6
                wedge.stroke()
                startAngle += sweep
            }

            let innerR = radius * 0.52
            let hole = NSBezierPath(ovalIn: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))
            (light ? NSColor.white.withAlphaComponent(0.95) : NSColor.controlBackgroundColor).setFill()
            hole.fill()

            let legendX = center.x + radius + 28
            let startY = max(14, (bounds.height - CGFloat(slices.count) * 24) / 2)
            for (idx, s) in slices.enumerated() {
                let ly = startY + CGFloat(idx) * 24
                let col = ChartPalette.series[idx % ChartPalette.series.count]
                col.setFill()
                NSBezierPath(roundedRect: CGRect(x: legendX, y: ly + 3, width: 10, height: 10), xRadius: 3, yRadius: 3).fill()
                let pct = Int(round((s.value / total) * 100))
                let lAttr = NSAttributedString(string: "\(s.label) (\(pct)%)", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor])
                lAttr.draw(at: CGPoint(x: legendX + 18, y: ly))
            }

        case .xychart(_, let xLabels, let bars, let lineVals):
            let leftPad: CGFloat = 46
            let topPad: CGFloat = 20
            let botPad: CGFloat = 34
            let rightPad: CGFloat = 20
            let plotRect = CGRect(x: leftPad, y: topPad, width: max(100, bounds.width - leftPad - rightPad), height: max(80, bounds.height - topPad - botPad))
            let maxVal = max(1.0, max(bars.max() ?? 1.0, lineVals.max() ?? 1.0))
            let gridCol = NSColor.labelColor.withAlphaComponent(light ? 0.09 : 0.14)
            let tickFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)

            for s in 0...4 {
                let frac = CGFloat(s) / 4.0
                let y = plotRect.maxY - plotRect.height * frac
                let line = NSBezierPath()
                line.move(to: CGPoint(x: plotRect.minX, y: y))
                line.line(to: CGPoint(x: plotRect.maxX, y: y))
                if s > 0 { line.setLineDash([3, 3], count: 2, phase: 0) }
                gridCol.setStroke()
                line.lineWidth = s == 0 ? 1.2 : 0.8
                line.stroke()

                let attr = NSAttributedString(string: ChartPalette.formatNumber(maxVal * Double(frac)), attributes: [.font: tickFont, .foregroundColor: NSColor.tertiaryLabelColor])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: plotRect.minX - sz.width - 6, y: y - sz.height / 2))
            }

            let n = max(1, xLabels.count)
            let groupW = plotRect.width / CGFloat(n)
            let barW = min(34, groupW * 0.56)

            for i in 0..<n {
                let cx = plotRect.minX + CGFloat(i) * groupW + groupW / 2
                if i < bars.count {
                    let bh = max(2, plotRect.height * CGFloat(max(0, bars[i]) / maxVal))
                    let bRect = CGRect(x: cx - barW / 2, y: plotRect.maxY - bh, width: barW, height: bh)
                    let bp = NSBezierPath(roundedRect: bRect, xRadius: 5, yRadius: 5)
                    ChartPalette.drawVerticalGradient(bp, top: ChartPalette.indigo, bottom: ChartPalette.indigo.withAlphaComponent(0.68), in: bRect)
                }
                let lAttr = NSAttributedString(string: xLabels[i], attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor])
                let lSz = lAttr.size()
                lAttr.draw(at: CGPoint(x: cx - lSz.width / 2, y: plotRect.maxY + 8))
            }

            if !lineVals.isEmpty {
                var pts: [CGPoint] = []
                for i in 0..<min(n, lineVals.count) {
                    let cx = plotRect.minX + CGFloat(i) * groupW + groupW / 2
                    let cy = plotRect.maxY - plotRect.height * CGFloat(max(0, lineVals[i]) / maxVal)
                    pts.append(CGPoint(x: cx, y: cy))
                }
                if !pts.isEmpty {
                    let lp = NSBezierPath()
                    lp.move(to: pts[0])
                    for i in 1..<pts.count {
                        let midX = (pts[i - 1].x + pts[i].x) / 2
                        lp.curve(to: pts[i], controlPoint1: CGPoint(x: midX, y: pts[i - 1].y), controlPoint2: CGPoint(x: midX, y: pts[i].y))
                    }
                    ChartPalette.emerald.setStroke()
                    lp.lineWidth = 2.4
                    lp.stroke()
                    for pt in pts {
                        let dot = NSBezierPath(ovalIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8))
                        (light ? NSColor.white : NSColor.windowBackgroundColor).setFill()
                        dot.fill()
                        ChartPalette.emerald.setStroke()
                        dot.lineWidth = 2
                        dot.stroke()
                    }
                }
            }

        case .gantt(_, let tasks):
            let labelW: CGFloat = min(230, max(165, bounds.width * 0.25))
            let rightPad: CGFloat = 22
            let trackW = max(140, bounds.width - labelW - rightPad)
            let maxEnd = max(1.0, tasks.map { $0.start + $0.duration }.max() ?? 1.0)
            let rowH: CGFloat = 36
            let gridCol = NSColor.labelColor.withAlphaComponent(light ? 0.08 : 0.13)

            // Vertical timeline gridlines
            for s in 0...4 {
                let x = labelW + trackW * CGFloat(s) / 4.0
                let gl = NSBezierPath()
                gl.move(to: CGPoint(x: x, y: 12))
                gl.line(to: CGPoint(x: x, y: bounds.height - 16))
                gl.setLineDash([3, 3], count: 2, phase: 0)
                gridCol.setStroke()
                gl.stroke()
            }

            for (idx, t) in tasks.enumerated() {
                let y = 16 + CGFloat(idx) * rowH
                let col: NSColor = {
                    switch t.status {
                    case "done":   return ChartPalette.emerald
                    case "active": return ChartPalette.indigo
                    case "crit":   return ChartPalette.rose
                    default:       return ChartPalette.violet
                    }
                }()

                let lAttr = NSAttributedString(string: t.label, attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.labelColor])
                lAttr.draw(in: CGRect(x: 12, y: y + 4, width: labelW - 18, height: 18))

                let bx = labelW + trackW * CGFloat(t.start / maxEnd)
                let bw = max(16, trackW * CGFloat(t.duration / maxEnd))
                let barRect = CGRect(x: bx, y: y + 3, width: bw, height: 20)
                let bp = NSBezierPath(roundedRect: barRect, xRadius: 6, yRadius: 6)
                ChartPalette.drawHorizontalGradient(bp, left: col.withAlphaComponent(0.75), right: col, in: barRect)

                let tagStr = t.status == "normal" ? t.section : t.status.uppercased()
                let tAttr = NSAttributedString(string: tagStr, attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .foregroundColor: NSColor.white])
                let tSz = tAttr.size()
                if bw >= tSz.width + 10 {
                    tAttr.draw(at: CGPoint(x: barRect.midX - tSz.width / 2, y: barRect.midY - tSz.height / 2))
                }
            }

        case .quadrant(_, let xLeft, let xRight, let yBottom, let yTop, let qLabels, let points):
            let padX: CGFloat = 46
            let padTop: CGFloat = 24
            let padBot: CGFloat = 28
            let box = CGRect(x: padX, y: padTop, width: bounds.width - padX * 2, height: bounds.height - padTop - padBot)
            let halfW = box.width / 2
            let halfH = box.height / 2

            // Q2 (top-left), Q1 (top-right), Q3 (bottom-left), Q4 (bottom-right)
            let qRects: [(CGRect, String, NSColor)] = [
                (CGRect(x: box.minX + halfW, y: box.minY, width: halfW, height: halfH), qLabels[0], ChartPalette.indigo),
                (CGRect(x: box.minX, y: box.minY, width: halfW, height: halfH), qLabels[1], ChartPalette.emerald),
                (CGRect(x: box.minX, y: box.minY + halfH, width: halfW, height: halfH), qLabels[2], ChartPalette.amber),
                (CGRect(x: box.minX + halfW, y: box.minY + halfH, width: halfW, height: halfH), qLabels[3], ChartPalette.rose)
            ]

            for (r, lbl, col) in qRects {
                col.withAlphaComponent(light ? 0.065 : 0.11).setFill()
                NSBezierPath(rect: r).fill()
                let qAttr = NSAttributedString(string: lbl, attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .bold), .foregroundColor: col.withAlphaComponent(0.85)])
                let qSz = qAttr.size()
                qAttr.draw(at: CGPoint(x: r.midX - qSz.width / 2, y: r.minY + 6))
            }

            let borderCol = NSColor.labelColor.withAlphaComponent(0.18)
            borderCol.setStroke()
            let outer = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
            outer.lineWidth = 1.2
            outer.stroke()

            let cross = NSBezierPath()
            cross.move(to: CGPoint(x: box.midX, y: box.minY))
            cross.line(to: CGPoint(x: box.midX, y: box.maxY))
            cross.move(to: CGPoint(x: box.minX, y: box.midY))
            cross.line(to: CGPoint(x: box.maxX, y: box.midY))
            cross.setLineDash([4, 3], count: 2, phase: 0)
            cross.stroke()

            let axisFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            let ytAttr = NSAttributedString(string: "↑ \(yTop)", attributes: [.font: axisFont, .foregroundColor: NSColor.secondaryLabelColor])
            ytAttr.draw(at: CGPoint(x: box.midX - ytAttr.size().width / 2, y: 4))
            let ybAttr = NSAttributedString(string: "↓ \(yBottom)", attributes: [.font: axisFont, .foregroundColor: NSColor.secondaryLabelColor])
            ybAttr.draw(at: CGPoint(x: box.midX - ybAttr.size().width / 2, y: box.maxY + 6))

            let xlAttr = NSAttributedString(string: xLeft, attributes: [.font: axisFont, .foregroundColor: NSColor.secondaryLabelColor])
            xlAttr.draw(at: CGPoint(x: box.minX, y: box.maxY + 6))
            let xrAttr = NSAttributedString(string: xRight, attributes: [.font: axisFont, .foregroundColor: NSColor.secondaryLabelColor])
            xrAttr.draw(at: CGPoint(x: box.maxX - xrAttr.size().width, y: box.maxY + 6))

            for (idx, pt) in points.enumerated() {
                let px = box.minX + box.width * CGFloat(pt.x)
                let py = box.maxY - box.height * CGFloat(pt.y)
                let col = ChartPalette.series[idx % ChartPalette.series.count]

                col.withAlphaComponent(0.22).setFill()
                NSBezierPath(ovalIn: CGRect(x: px - 9, y: py - 9, width: 18, height: 18)).fill()
                col.setFill()
                NSBezierPath(ovalIn: CGRect(x: px - 5, y: py - 5, width: 10, height: 10)).fill()

                let pAttr = NSAttributedString(string: pt.label, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.labelColor])
                let pSz = pAttr.size()
                pAttr.draw(at: CGPoint(x: px - pSz.width / 2, y: max(box.minY + 18, py - pSz.height - 7)))
            }

        case .mindmap(let root):
            func drawSubtree(_ n: MindNode, depth: Int, branchColor: NSColor) {
                for (idx, c) in n.children.enumerated() {
                    let col = depth == 0 ? ChartPalette.series[idx % ChartPalette.series.count] : branchColor
                    let start = CGPoint(x: n.pos.x + n.size.width, y: n.pos.y)
                    let end = CGPoint(x: c.pos.x, y: c.pos.y)
                    let midX = (start.x + end.x) / 2
                    let curve = NSBezierPath()
                    curve.move(to: start)
                    curve.curve(to: end, controlPoint1: CGPoint(x: midX, y: start.y), controlPoint2: CGPoint(x: midX, y: end.y))
                    col.withAlphaComponent(0.65).setStroke()
                    curve.lineWidth = max(1.3, 2.4 - CGFloat(depth) * 0.4)
                    curve.stroke()
                    drawSubtree(c, depth: depth + 1, branchColor: col)
                }

                let rect = CGRect(x: n.pos.x, y: n.pos.y - n.size.height / 2, width: n.size.width, height: n.size.height)
                let col = depth == 0 ? ChartPalette.indigo : branchColor
                let path = NSBezierPath(roundedRect: rect, xRadius: depth == 0 ? rect.height / 2 : 8, yRadius: depth == 0 ? rect.height / 2 : 8)
                col.withAlphaComponent(depth == 0 ? 0.9 : (light ? 0.12 : 0.22)).setFill()
                path.fill()
                if depth > 0 {
                    col.withAlphaComponent(0.7).setStroke()
                    path.lineWidth = 1.2
                    path.stroke()
                }
                let attr = NSAttributedString(string: n.label, attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: depth == 0 ? .bold : .medium),
                    .foregroundColor: depth == 0 ? NSColor.white : NSColor.labelColor
                ])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2))
            }
            drawSubtree(root, depth: 0, branchColor: ChartPalette.indigo)

        case .fallback(let raw):
            let attr = NSAttributedString(string: raw, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ])
            attr.draw(in: bounds.insetBy(dx: 12, dy: 10))
        }
    }
}

final class ResponsiveVisualScrollView: NSScrollView {
    var onWidthChanged: ((CGFloat) -> Void)?
    private var lastReportedWidth: CGFloat = 0

    override func layout() {
        super.layout()
        let w = contentView.bounds.width
        if abs(w - lastReportedWidth) > 1.0 && w > 40 {
            lastReportedWidth = w
            onWidthChanged?(w)
        }
    }
}

final class ClickableBrandView: NSView {
    var onClick: (() -> Void)?
    private var tracking: NSTrackingArea?
    private var isHovered = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.065).cgColor
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.backgroundColor = NSColor.clear.cgColor
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.11).cgColor
    }

    override func mouseUp(with event: NSEvent) {
        layer?.backgroundColor = isHovered ? NSColor.labelColor.withAlphaComponent(0.065).cgColor : NSColor.clear.cgColor
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick?()
        }
    }
}

final class SidebarToggleButton: NSView {
    var onToggle: (() -> Void)?
    private let iconView = NSImageView()
    private var tracking: NSTrackingArea?
    private var isHovered = false
    private var isCollapsed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.image = makeSymbol("sidebar.left", pointSize: 13.5, weight: .medium, color: .secondaryLabelColor)
        addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28),
            heightAnchor.constraint(equalToConstant: 24),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        refreshAppearance()
    }

    private func refreshAppearance() {
        let col: NSColor = isHovered ? .labelColor : (isCollapsed ? .controlAccentColor : .secondaryLabelColor)
        iconView.image = makeSymbol("sidebar.left", pointSize: 13.5, weight: .medium, color: col)
        layer?.backgroundColor = isHovered
            ? NSColor.labelColor.withAlphaComponent(0.08).cgColor
            : NSColor.clear.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
    }

    override func mouseUp(with event: NSEvent) {
        refreshAppearance()
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onToggle?()
        }
    }
}

final class AboutPageController: NSObject {
    let view = NSView()
    weak var menuController: MenuBarController?

    private var titleLbl: NSTextField!
    private var subLbl: NSTextField!
    private var segControl: NSSegmentedControl!
    private var scroll: NSScrollView!
    private var stack: NSStackView!

    init(menuController: MenuBarController?) {
        self.menuController = menuController
        super.init()
        setupUI()
    }

    private func setupUI() {
        let headerRow = NSStackView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 12
        headerRow.setContentHuggingPriority(.required, for: .vertical)
        headerRow.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        titleLbl = NSTextField(labelWithString: "About Clip Dump")
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        subLbl = NSTextField(labelWithString: "")
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        subLbl.lineBreakMode = .byTruncatingTail
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(sp)

        segControl = NSSegmentedControl(
            labels: ["Overview", "All @@ Commands", "Shortcuts & Visuals"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onSegChanged(_:))
        )
        segControl.controlSize = .regular
        segControl.selectedSegment = 0
        headerRow.addArrangedSubview(segControl)

        let pane = makeScrollableStackPane()
        scroll = pane.scroll
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack = pane.stack
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 28, bottom: 28, right: 28)
        stack.spacing = 14

        view.addSubview(headerRow)
        view.addSubview(scroll)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            scroll.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    func reload() {
        titleLbl.stringValue = L10n.t("About Clip Dump", "À propos de Clip Dump")
        subLbl.stringValue = L10n.t(
            "Native macOS AI Clipboard Bridge · Created by Saif Wahabi",
            "Pont Presse-papiers IA natif macOS · Créé par Saif Wahabi"
        )
        segControl.setLabel(L10n.t("Overview", "Aperçu"), forSegment: 0)
        segControl.setLabel(L10n.t("All @@ Commands", "Commandes @@"), forSegment: 1)
        segControl.setLabel(L10n.t("Shortcuts & Visuals", "Raccourcis & UI"), forSegment: 2)
        renderSegment(segControl.selectedSegment)
    }

    @objc private func onSegChanged(_ sender: NSSegmentedControl) {
        renderSegment(sender.selectedSegment)
    }

    private func renderSegment(_ idx: Int) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch idx {
        case 1: buildCommandsSection()
        case 2: buildShortcutsSection()
        default: buildOverviewSection()
        }
        scroll.documentView?.scroll(.zero)
    }

    private func makePill(_ text: String, tint: NSColor) -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 6
        box.borderWidth = 0
        box.contentViewMargins = .zero
        box.fillColor = tint.withAlphaComponent(0.13)
        let lbl = NSTextField(labelWithString: text)
        lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        lbl.textColor = tint
        let s = NSStackView()
        s.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        s.addArrangedSubview(lbl)
        s.translatesAutoresizingMaskIntoConstraints = false
        if let c = box.contentView {
            c.addSubview(s)
            NSLayoutConstraint.activate([
                s.topAnchor.constraint(equalTo: c.topAnchor),
                s.leadingAnchor.constraint(equalTo: c.leadingAnchor),
                s.trailingAnchor.constraint(equalTo: c.trailingAnchor),
                s.bottomAnchor.constraint(equalTo: c.bottomAnchor)
            ])
        }
        return box
    }

    private func addSectionLabel(_ text: String) {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        lbl.textColor = .secondaryLabelColor
        stack.addArrangedSubview(lbl)
    }

    private func addGroupedRowsCard(_ rows: [(label: String, value: String)]) {
        let cStack = NSStackView()
        cStack.orientation = .vertical
        cStack.alignment = .leading
        cStack.spacing = 0
        cStack.edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)

        for (i, item) in rows.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 12
            row.edgeInsets = NSEdgeInsets(top: 10, left: 2, bottom: 10, right: 2)

            let kLbl = NSTextField(labelWithString: item.label)
            kLbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            kLbl.textColor = .secondaryLabelColor
            kLbl.setContentHuggingPriority(.required, for: .horizontal)
            row.addArrangedSubview(kLbl)

            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)

            let vLbl = NSTextField(labelWithString: item.value)
            vLbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            vLbl.textColor = .labelColor
            vLbl.isSelectable = true
            vLbl.lineBreakMode = .byTruncatingTail
            vLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            row.addArrangedSubview(vLbl)

            cStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: cStack.widthAnchor, constant: -32).isActive = true

            if i < rows.count - 1 {
                let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
                cStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: cStack.widthAnchor, constant: -32).isActive = true
            }
        }

        let card = makeGlassCardBox(highlighted: false, innerStack: cStack)
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    }

    private func addInfoCard(title: String, body: String, badge: String? = nil, copySample: String? = nil) {
        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 6
        cardStack.edgeInsets = NSEdgeInsets(top: 13, left: 16, bottom: 13, right: 16)

        let top = NSStackView()
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 8

        let tLbl = NSTextField(labelWithString: title)
        tLbl.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        top.addArrangedSubview(tLbl)

        if let b = badge {
            top.addArrangedSubview(makePill(b, tint: .controlAccentColor))
        }

        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        top.addArrangedSubview(sp)

        if let sample = copySample {
            let btn = makeActionButton(L10n.t("Copy Example", "Copier l'exemple"), symbol: "doc.on.doc", controlSize: .small) { [weak self] in
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(sample, forType: .string)
                pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
                self?.menuController?.syncPasteboardSnapshot()
                self?.menuController?.setRouterState(.copied, holdDuration: 1.1)
            }
            btn.isBordered = false
            top.addArrangedSubview(btn)
        }

        cardStack.addArrangedSubview(top)
        top.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let bodyLbl = NSTextField(wrappingLabelWithString: body)
        bodyLbl.font = NSFont.systemFont(ofSize: 12.5)
        bodyLbl.textColor = .secondaryLabelColor
        bodyLbl.isSelectable = true
        bodyLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        cardStack.addArrangedSubview(bodyLbl)
        bodyLbl.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let card = makeGlassCardBox(highlighted: false, innerStack: cardStack)
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    }

    private func buildOverviewSection() {
        let hero = NSStackView()
        hero.orientation = .horizontal
        hero.alignment = .centerY
        hero.spacing = 16
        hero.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)

        let gem = TrayIconView(frame: NSRect(x: 0, y: 0, width: 54, height: 54))
        gem.translatesAutoresizingMaskIntoConstraints = false
        gem.widthAnchor.constraint(equalToConstant: 54).isActive = true
        gem.heightAnchor.constraint(equalToConstant: 54).isActive = true
        let entry = TrayIconCache.shared.entry(for: .normal, canvasEdge: 54)
        gem.setIcon(entry.image, cacheKey: entry.key, animated: false)
        hero.addArrangedSubview(gem)

        let txtCol = NSStackView()
        txtCol.orientation = .vertical
        txtCol.alignment = .leading
        txtCol.spacing = 6
        txtCol.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let nameLbl = NSTextField(labelWithString: "Clip Dump")
        nameLbl.font = NSFont.systemFont(ofSize: 24, weight: .bold)
        txtCol.addArrangedSubview(nameLbl)

        let sub = NSTextField(labelWithString: L10n.t(
            "Version 2.0 · Created by Saif Wahabi",
            "Version 2.0 · Créé par Saif Wahabi"
        ))
        sub.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        sub.textColor = .secondaryLabelColor
        txtCol.addArrangedSubview(sub)

        let pills = NSStackView()
        pills.orientation = .horizontal
        pills.spacing = 6
        pills.addArrangedSubview(makePill("Swift & AppKit", tint: ChartPalette.indigo))
        pills.addArrangedSubview(makePill(L10n.t("Zero-Idle", "Zéro ralenti"), tint: ChartPalette.emerald))
        pills.addArrangedSubview(makePill(L10n.t("Local-First", "Local-First"), tint: ChartPalette.teal))
        txtCol.addArrangedSubview(pills)
        hero.addArrangedSubview(txtCol)

        let hSp = NSView(); hSp.setContentHuggingPriority(.init(1), for: .horizontal)
        hero.addArrangedSubview(hSp)

        let btnCol = NSStackView()
        btnCol.orientation = .vertical
        btnCol.alignment = .trailing
        btnCol.spacing = 8
        let masterBtn = makeActionButton(L10n.t("Copy Master Prompt", "Copier Prompt Maître"), symbol: "doc.on.clipboard", accent: true) { [weak self] in
            self?.menuController?.onCopyManagerPrompt()
        }
        btnCol.addArrangedSubview(masterBtn)

        if let root = menuController?.root {
            let docBtn = makeActionButton(L10n.t("Open How-To Guide", "Ouvrir le Guide"), symbol: "book.closed", controlSize: .small) {
                let docURL = root.appendingPathComponent("docs/how-to-use.md")
                if FileManager.default.fileExists(atPath: docURL.path) {
                    NSWorkspace.shared.open(docURL)
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent("docs")])
                }
            }
            btnCol.addArrangedSubview(docBtn)
        }
        hero.addArrangedSubview(btnCol)

        let heroCard = makeGlassCardBox(highlighted: true, innerStack: hero)
        stack.addArrangedSubview(heroCard)
        heroCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        addSectionLabel(L10n.t("What Clip Dump Is", "Présentation"))
        addInfoCard(
            title: L10n.t("Your Clipboard as a Deterministic AI Control Plane", "Votre presse-papiers devient un centre de commande IA"),
            body: L10n.t(
                "Modern AI agents spend thousands of tokens running hidden loops, re-sending giant tool schemas, and executing commands behind your back. Clip Dump flips the model: copy from any AI (Gemini Helium, Claude, ChatGPT, Grok) once and let Clip Dump route exact code edits, interactive visual plans, terminal scripts, Apple Calendar, Reminders, Focus Timers, Mail, Messages, Contacts, and Maps directly on your Mac.\n\nEverything stays 100% local, zero-idle (0 background servers or Electron bloat), and human-in-the-loop—you always see what the AI proposes before it runs.",
                "Les agents IA classiques gaspillent des milliers de tokens en boucles cachées et lancent parfois des actions non souhaitées. Clip Dump inverse l'approche : copiez depuis n'importe quelle IA (Gemini Helium, Claude, ChatGPT, Grok) et laissez Clip Dump exécuter éditions de code, plans visuels, scripts, Calendrier, Rappels, Minuteurs, Mail, Messages, Contacts et Plans directement sur votre Mac.\n\nTout reste 100 % local, sans aucune tâche inutile en arrière-plan, et sous votre contrôle visuel permanent."
            )
        )

        addSectionLabel(L10n.t("Credits & Engine", "Crédits & Architecture"))
        addGroupedRowsCard([
            (L10n.t("Developer", "Développeur"), "Saif Wahabi"),
            (L10n.t("Architecture", "Architecture"), "Native macOS Swift · AppKit · EventKit · Contacts · QuartzCore"),
            (L10n.t("Performance Model", "Performances"), L10n.t("O(1) cached icons · GPU Core Animation · On-demand zero-idle", "Icônes en cache O(1) · Animations GPU · Zéro attente")),
            (L10n.t("Safety Model", "Sécurité"), L10n.t("Scrollable command preview · Atomic undo snapshots · Git checkpoints", "Aperçu défilable · Instantanés atomiques · Checkpoints Git"))
        ])
    }

    private func buildCommandsSection() {
        let groups: [(String, String, String)] = [
            (
                L10n.t("Code & Files (Read / Write / Patch / Undo)", "Code & Fichiers (Lire / Écrire / Patcher / Annuler)"),
                L10n.t("`@@filetree`, `@@read` (file, `::outline`, `::Symbol`, `:L1-L2`, `::ocr`, PDF pages), `@@grep`, `@@full`, `@@replace` (4-tier fuzzy + auto indent), `@@insert`, `@@move`, `@@delete` (Trash), `@@restore`, `@@docs`.", "`@@filetree`, `@@read`, `@@grep`, `@@full`, `@@replace`, `@@insert`, `@@move`, `@@delete`, `@@restore`, `@@docs`."),
                "## @@read: scripts/router.swift::outline"
            ),
            (
                L10n.t("Interactive Plans & Visual UI", "Plans Interactifs & Blocs Visuels"),
                L10n.t("`@@ai`, `@@plan`, `@@plan-replace`, `@@plan-insert`, `@@plan-read`, `@@plan-tree`, `@@plan-search`, `@@plan-move`, `@@plan-delete` — renders `chart`, `mermaid`, checkboxes, `actions` buttons, `<details>`, and runnable `▶` scripts.", "`@@ai`, `@@plan`, `@@plan-replace`, `@@plan-insert`, `@@plan-read`, `@@plan-tree`, `@@plan-search`, `@@plan-move`, `@@plan-delete`."),
                "## @@plan: Study Week"
            ),
            (
                L10n.t("Shell, Terminal & Git", "Commandes, Terminal & Git"),
                L10n.t("`@@command` (`#copy`), `@@terminal`, and `@@git` (`status`, `diff`, `log`, `branch`, `add`, `commit`, `checkpoint`). All commands pass through Settings security policy.", "`@@command` (`#copy`), `@@terminal`, `@@git` (`status`, `diff`, `log`, `checkpoint`)."),
                "## @@command: git status -s #copy"
            ),
            (
                L10n.t("Calendar & Focus Timers", "Calendrier & Minuteurs"),
                L10n.t("`@@calendar-list`, `@@calendar-read`, `@@calendar-find`, `@@calendar-free` (exact Swift free gaps!), `@@calendar-add`, `@@calendar-edit`, `@@calendar-move`, `@@calendar-delete`, plus `@@timer-start`, `@@timer-list`, `@@timer-pause`, `@@timer-resume`, `@@timer-edit`, `@@timer-stop`.", "`@@calendar-list/read/find/free/add/edit/move/delete` et `@@timer-start/list/pause/resume/edit/stop`."),
                "## @@calendar-free: tomorrow | 30 | 07:00-22:00"
            ),
            (
                L10n.t("Reminders", "Rappels"),
                L10n.t("`@@reminders-lists`, `@@reminders-read` (`all|today|tomorrow|overdue|completed|<list>`), `@@reminders-find`, `@@reminders-add`, `@@reminders-edit`, `@@reminders-move`, `@@reminders-done`, `@@reminders-undo`, `@@reminders-delete`.", "`@@reminders-lists/read/find/add/edit/move/done/undo/delete`."),
                "## @@reminders-read: today"
            ),
            (
                L10n.t("Mail, Contacts & Messages", "Mail, Contacts & Messages"),
                L10n.t("`@@mail-read`, `@@mail-find`, `@@mail-open`, `@@mail-draft`, `@@mail-reply`, `@@mail-send` (always confirms), `@@mail-mark`, `@@mail-move`, `@@mail-delete`, `@@contacts-find` (`<name|all>`), `@@contacts-add`, `@@contacts-edit`, `@@contacts-delete`, `@@messages-draft`, `@@messages-send`, `@@messages-read`, `@@messages-find`.", "`@@mail-*`, `@@contacts-find/add/edit/delete`, `@@messages-draft/send/read/find`."),
                "## @@contacts-find: Mom"
            ),
            (
                L10n.t("Links, Maps, Web Search & Apple Shortcuts", "Liens, Plans, Recherche Web & Raccourcis"),
                L10n.t("`@@open`, `@@reveal`, `@@app-open`, `@@maps`, `@@maps-route` (`transit|walk|drive`, Google default or `#apple`), `@@web-search` (`#google|#youtube|#maps|#github|#perplexity`), `@@shortcut`.", "`@@open`, `@@reveal`, `@@app-open`, `@@maps`, `@@maps-route`, `@@web-search`, `@@shortcut`."),
                "## @@maps-route: Ariana -> Tunis Marine | transit"
            ),
            (
                L10n.t("Skills Library", "Bibliothèque de Compétences"),
                L10n.t("`@@skill-tree`, `@@skill-read`, `@@skill-search`, `@@skill-create`, `@@skill-edit`, `@@skill-insert`, `@@skill-move`, `@@skill-delete`, `@@skill-enable`, `@@skill-disable`.", "`@@skill-tree/read/search/create/edit/insert/move/delete/enable/disable`."),
                "## @@skill-tree"
            )
        ]
        for (title, body, sample) in groups {
            addInfoCard(title: title, body: body, copySample: sample)
        }
    }

    private func buildShortcutsSection() {
        addSectionLabel(L10n.t("Keyboard Shortcuts", "Raccourcis clavier"))
        addGroupedRowsCard([
            ("⌘⇧D", L10n.t("Open File & Image OCR Picker (dump-src)", "Ouvrir le sélecteur de fichiers & OCR")),
            ("⌘⇧S", L10n.t("Open Skills Picker / Copy Manager Prompt", "Ouvrir les compétences / Prompt Maître")),
            ("⌘⇧P", L10n.t("Open Project Plans Picker", "Ouvrir le sélecteur de Plans"))
        ])

        addSectionLabel(L10n.t("Icon & Dome Color States", "Couleurs d'état"))
        addGroupedRowsCard([
            (L10n.t("Electric Blue", "Bleu électrique"), L10n.t("Listening to clipboard", "À l'écoute du presse-papiers")),
            (L10n.t("Greenish-Blue Pulse", "Clignotement bleu-vert"), L10n.t("Thinking / reading / running commands", "Traitement / lecture / exécution en cours")),
            (L10n.t("Radiant Purple", "Violet rayonnant"), L10n.t("Context bundle copied for AI", "Contexte copié pour l'IA")),
            (L10n.t("Emerald Green", "Vert émeraude"), L10n.t("Saved or completed cleanly", "Enregistré / terminé avec succès")),
            (L10n.t("Ruby Red", "Rouge rubis"), L10n.t("Action failed (diagnostics copied)", "Erreur (détails copiés)")),
            (L10n.t("Amber Yellow", "Jaune ambré"), L10n.t("Normal copy ignored (no @@ frames)", "Copie normale ignorée"))
        ])

        addSectionLabel(L10n.t("Rich Plan Blocks", "Blocs visuels dans les Plans"))
        addInfoCard(
            title: L10n.t("Embed Charts, Mermaid, Runnable Scripts & Buttons", "Graphiques, Mermaid, Scripts exécutables & Boutons"),
            body: L10n.t(
                "• ```chart JSON charts (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`)\n• ```mermaid diagrams (`flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`)\n• ```zsh / ```python / ```node / ```swift runnable script cards with ▶ Run & collapsible output\n• ```actions button strips (`Label | cmd:...`, `term:...`, `url:...`, `copy:...`)\n• <details><summary>Title</summary>...</details> collapsible blocks & `---` dividers",
                "• ```chart graphiques JSON (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`)\n• ```mermaid diagrammes (`flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`)\n• ```zsh / ```python / ```node / ```swift scripts avec bouton ▶ et console intégrée\n• ```actions barres de boutons (`Label | cmd:...`, `term:...`, `url:...`, `copy:...`)\n• <details><summary>Titre</summary>...</details> sections repliables"
            )
        )
    }
}
final class MainWindowRootView: NSView {
    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if local.y >= bounds.height - 40 {
            if event.clickCount == 2 {
                window?.performZoom(nil)
                return
            } else if event.clickCount == 1 {
                window?.performDrag(with: event)
                return
            }
        }
        super.mouseDown(with: event)
    }
}

final class ActionSegmentedControl: NSSegmentedControl {
    var onSegmentChanged: ((Int) -> Void)?
    @objc func triggerSegment() { onSegmentChanged?(selectedSegment) }
}

final class MainAppWindowController: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    enum NavTab: Int {
        case dashboard = 0
        case projects = 1
        case activity = 2
        case git = 3
        case skills = 4
        case sources = 5
        case permissions = 6
        case settings = 7
        case about = 8
    }

    weak var controller: MenuBarController?
    var window: NSWindow!
    private var activeTab: NavTab = .dashboard

    private var navButtons: [NavTab: SidebarNavButton] = [:]
    private var statusDot: NSView!
    private var statusTextLabel: NSTextField!
    private var sidebarGemView: TrayIconView!
    private var sidebarGlass: NSVisualEffectView!
    private var sidebarDivider: NSBox!
    private var sidebarWidthConstraint: NSLayoutConstraint!
    private var contentHostTopConstraint: NSLayoutConstraint!
    private var sidebarToggleBtn: SidebarToggleButton!
    private var isSidebarCollapsed: Bool = false
    private var aboutPageController: AboutPageController!

    private var contentHost: NSView!
    private var appTitleLabel: NSTextField!

    private var projectsScroll: NSScrollView!
    private var projectsStack: NSStackView!
    private var lastProjectsTwoColState: Bool = true

    private var activityRootView: NSView!
    private var activityTitleLabel: NSTextField!
    private var activitySubLabel: NSTextField!
    private var activityClearBtn: ActionButton!
    private var activityScopeSegmented: NSSegmentedControl!
    private var activityProjectPopup: NSPopUpButton!
    private var activitySearchField: NSSearchField!
    private var activityScroll: NSScrollView!
    private var activityStack: NSStackView!
    private var expandedActionKeys = Set<String>()
    private var rawExpandedEventIds = Set<String>()
    private var filteredEvents: [RouterEvent] = []
    private var activityVisibleLimit = 25
    private var dirtyTabs: Set<NavTab> = [.dashboard, .projects, .activity, .git, .skills, .sources, .permissions, .settings, .about]

    private static let clockTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private var dashboardPageController: DashboardPageController!
    private var gitPageController: GitGraphPageController!
    private var skillsPageController: SkillsPageController!

    private var sourcesScroll: NSScrollView!
    private var sourcesStack: NSStackView!

    private var permissionsScroll: NSScrollView!
    private var permissionsStack: NSStackView!

    private var settingsScroll: NSScrollView!
    private var settingsStack: NSStackView!
    private var settingsTargetWorkspaceId: String?
    private var docsFolderFieldRef: NSTextField?
    private var apiSecretNameFieldRef: NSTextField?
    private var apiSecretValueFieldRef: NSSecureTextField?
    private var plansFolderFieldRef: NSTextField?
    private var prefixFieldRef: NSTextField?
    private var localMouseMonitor: Any?

    init(controller: MenuBarController) {
        self.controller = controller
        super.init()
        setupWindow()
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self = self, event.window == self.window else { return event }
            if event.clickCount == 2,
               let cv = self.window.contentView,
               event.locationInWindow.y >= cv.bounds.height - 38 {
                let hit = cv.hitTest(event.locationInWindow)
                if !(hit is NSControl) {
                    self.window.performZoom(nil)
                    return nil
                }
            }
            return event
        }
        NotificationCenter.default.addObserver(self, selector: #selector(onEventsChanged), name: .routerEventsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onWorkspacesChanged), name: .routerWorkspacesDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onStateChanged(_:)), name: .routerStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onSettingsChanged), name: .routerSettingsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onSkillsChanged), name: .routerSkillsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onDashboardDataChanged), name: .routerPlansDidChange, object: nil)
        refreshAll()
    }

    deinit {
        if let m = localMouseMonitor {
            NSEvent.removeMonitor(m)
        }
        NotificationCenter.default.removeObserver(self)
    }

    private func setupWindow() {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultW = min(980, max(640, visible.width - 80))
        let defaultH = min(680, max(480, visible.height - 80))

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: defaultW, height: defaultH),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "Clip Dump"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = false
        w.collectionBehavior = [.fullScreenPrimary]
        w.minSize = NSSize(width: 520, height: 400)
        w.maxSize = NSSize(width: 10000, height: 10000)
        w.isReleasedWhenClosed = false

        let rootView = MainWindowRootView(frame: w.contentView!.bounds)
        rootView.autoresizingMask = [.width, .height]

        // 1. Translucent Apple Glass Sidebar
        sidebarGlass = NSVisualEffectView()
        sidebarGlass.translatesAutoresizingMaskIntoConstraints = false
        sidebarGlass.material = .sidebar
        sidebarGlass.blendingMode = .behindWindow
        sidebarGlass.state = .active

        // Clickable Brand Header (opens About & Router Docs)
        let brandClick = ClickableBrandView(frame: .zero)
        brandClick.translatesAutoresizingMaskIntoConstraints = false
        brandClick.toolTip = L10n.t("Open About Clip Dump & Command Docs", "Ouvrir À propos & Docs")
        brandClick.onClick = { [weak self] in
            self?.switchTab(.about)
        }

        let brandRow = NSStackView()
        brandRow.translatesAutoresizingMaskIntoConstraints = false
        brandRow.orientation = .horizontal
        brandRow.spacing = 10
        brandRow.alignment = .centerY
        brandRow.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)

        sidebarGemView = TrayIconView(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        sidebarGemView.translatesAutoresizingMaskIntoConstraints = false
        sidebarGemView.widthAnchor.constraint(equalToConstant: 24).isActive = true
        sidebarGemView.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let initialGem = TrayIconCache.shared.entry(for: .normal, canvasEdge: 24)
        sidebarGemView.setIcon(initialGem.image, cacheKey: initialGem.key, animated: false)
        brandRow.addArrangedSubview(sidebarGemView)

        let brandTextStack = NSStackView()
        brandTextStack.orientation = .vertical
        brandTextStack.alignment = .leading
        brandTextStack.spacing = 1

        appTitleLabel = NSTextField(labelWithString: "Clip Dump")
        appTitleLabel.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        brandTextStack.addArrangedSubview(appTitleLabel)

        let statusRow = NSStackView()
        statusRow.orientation = .horizontal
        statusRow.spacing = 5
        statusRow.alignment = .centerY

        statusDot = NSView()
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        statusDot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        statusRow.addArrangedSubview(statusDot)

        statusTextLabel = NSTextField(labelWithString: "Listening")
        statusTextLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        statusTextLabel.textColor = .secondaryLabelColor
        statusRow.addArrangedSubview(statusTextLabel)

        brandTextStack.addArrangedSubview(statusRow)
        brandRow.addArrangedSubview(brandTextStack)

        // Navigation Column
        let navCol = NSStackView()
        navCol.translatesAutoresizingMaskIntoConstraints = false
        navCol.orientation = .vertical
        navCol.alignment = .leading
        navCol.spacing = 4

        let topNavSpecs: [(NavTab, String, String)] = [
            (.dashboard, L10n.t("Dashboard", "Tableau de bord"), "square.grid.2x2.fill"),
            (.projects, L10n.t("Projects", "Projets"), "folder.fill"),
            (.activity, L10n.t("Activity", "Activité"), "clock.fill"),
            (.git, "Git", "arrow.triangle.branch"),
            (.skills, L10n.t("Skills", "Compétences"), "sparkles"),
            (.sources, L10n.t("Trusted Apps", "Apps autorisées"), "app.badge.checkmark")
        ]
        for (tab, title, symbol) in topNavSpecs {
            let btn = SidebarNavButton(title: title, symbol: symbol)
            btn.onSelect = { [weak self] in
                self?.switchTab(tab)
            }
            navCol.addArrangedSubview(btn)
            btn.widthAnchor.constraint(equalTo: navCol.widthAnchor).isActive = true
            navButtons[tab] = btn
        }

        let bottomDivider = NSBox()
        bottomDivider.boxType = .separator
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false

        let bottomNavCol = NSStackView()
        bottomNavCol.translatesAutoresizingMaskIntoConstraints = false
        bottomNavCol.orientation = .vertical
        bottomNavCol.alignment = .leading
        bottomNavCol.spacing = 4

        let bottomNavSpecs: [(NavTab, String, String)] = [
            (.permissions, L10n.t("Permissions", "Permissions"), "lock.shield.fill"),
            (.settings, L10n.t("Settings", "Réglages"), "gearshape.fill"),
            (.about, L10n.t("About", "À propos"), "info.circle.fill")
        ]
        for (tab, title, symbol) in bottomNavSpecs {
            let btn = SidebarNavButton(title: title, symbol: symbol)
            btn.onSelect = { [weak self] in
                self?.switchTab(tab)
            }
            bottomNavCol.addArrangedSubview(btn)
            btn.widthAnchor.constraint(equalTo: bottomNavCol.widthAnchor).isActive = true
            navButtons[tab] = btn
        }

        brandClick.addSubview(brandRow)
        NSLayoutConstraint.activate([
            brandRow.topAnchor.constraint(equalTo: brandClick.topAnchor),
            brandRow.leadingAnchor.constraint(equalTo: brandClick.leadingAnchor),
            brandRow.trailingAnchor.constraint(equalTo: brandClick.trailingAnchor),
            brandRow.bottomAnchor.constraint(equalTo: brandClick.bottomAnchor)
        ])

        sidebarGlass.addSubview(brandClick)
        sidebarGlass.addSubview(navCol)
        sidebarGlass.addSubview(bottomDivider)
        sidebarGlass.addSubview(bottomNavCol)

        NSLayoutConstraint.activate([
            brandClick.topAnchor.constraint(equalTo: sidebarGlass.topAnchor, constant: 44),
            brandClick.leadingAnchor.constraint(equalTo: sidebarGlass.leadingAnchor, constant: 10),
            brandClick.trailingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor, constant: -10),

            navCol.topAnchor.constraint(equalTo: brandClick.bottomAnchor, constant: 16),
            navCol.leadingAnchor.constraint(equalTo: sidebarGlass.leadingAnchor, constant: 12),
            navCol.trailingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor, constant: -12),

            bottomDivider.leadingAnchor.constraint(equalTo: sidebarGlass.leadingAnchor, constant: 14),
            bottomDivider.trailingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor, constant: -14),
            bottomDivider.bottomAnchor.constraint(equalTo: bottomNavCol.topAnchor, constant: -8),
            bottomDivider.topAnchor.constraint(greaterThanOrEqualTo: navCol.bottomAnchor, constant: 12),

            bottomNavCol.leadingAnchor.constraint(equalTo: sidebarGlass.leadingAnchor, constant: 12),
            bottomNavCol.trailingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor, constant: -12),
            bottomNavCol.bottomAnchor.constraint(equalTo: sidebarGlass.bottomAnchor, constant: -14)
        ])

        // 2. Vertical Divider
        let vDivider = NSBox()
        vDivider.boxType = .separator
        vDivider.translatesAutoresizingMaskIntoConstraints = false

        // 3. Main Content Host (Crisp Native Window Surface)
        contentHost = NSView()
        contentHost.translatesAutoresizingMaskIntoConstraints = false
        contentHost.wantsLayer = true
        applyContentHostBackground()

        setupDashboardView()
        setupProjectsView()
        setupActivityView()
        setupGitView()
        setupSkillsView()
        setupSourcesView()
        setupPermissionsView()
        setupSettingsView()
        setupAboutView()

        sidebarDivider = vDivider

        sidebarToggleBtn = SidebarToggleButton(frame: .zero)
        sidebarToggleBtn.translatesAutoresizingMaskIntoConstraints = false
        sidebarToggleBtn.toolTip = L10n.t("Hide Sidebar", "Masquer la barre latérale")
        sidebarToggleBtn.onToggle = { [weak self] in
            self?.toggleSidebar()
        }

        rootView.addSubview(sidebarGlass)
        rootView.addSubview(vDivider)
        rootView.addSubview(contentHost)
        rootView.addSubview(sidebarToggleBtn)

        sidebarWidthConstraint = sidebarGlass.widthAnchor.constraint(equalToConstant: 204)
        contentHostTopConstraint = contentHost.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 0)

        w.contentView = rootView
        var toggleLeading: CGFloat = 80
        var toggleTop: CGFloat = 8
        if let zoomBtn = w.standardWindowButton(.zoomButton) {
            let rectInRoot = zoomBtn.convert(zoomBtn.bounds, to: rootView)
            if rectInRoot.maxX > 40 {
                toggleLeading = rectInRoot.maxX + 10
                // rootView is non-flipped (origin bottom-left), compute distance from top edge
                toggleTop = max(4, (rootView.bounds.height - rectInRoot.midY) - 12)
            }
        }

        NSLayoutConstraint.activate([
            sidebarGlass.topAnchor.constraint(equalTo: rootView.topAnchor),
            sidebarGlass.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            sidebarGlass.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            sidebarWidthConstraint,

            vDivider.topAnchor.constraint(equalTo: rootView.topAnchor),
            vDivider.leadingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor),
            vDivider.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            vDivider.widthAnchor.constraint(equalToConstant: 1),

            contentHostTopConstraint,
            contentHost.leadingAnchor.constraint(equalTo: vDivider.trailingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            contentHost.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            sidebarToggleBtn.topAnchor.constraint(equalTo: rootView.topAnchor, constant: toggleTop),
            sidebarToggleBtn.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: toggleLeading)
        ])

        self.window = w
        w.delegate = self
        if !w.setFrameAutosaveName("ClipDumpMainWindow") {
            w.center()
        }
        switchTab(.dashboard)
    }

    private func toggleSidebar() {
        isSidebarCollapsed.toggle()
        let target: CGFloat = isSidebarCollapsed ? 0 : (window.frame.width < 700 ? 168 : 204)
        let targetTop: CGFloat = isSidebarCollapsed ? 28 : 0
        sidebarGlass.isHidden = isSidebarCollapsed
        sidebarDivider.isHidden = isSidebarCollapsed
        sidebarToggleBtn.setCollapsed(isSidebarCollapsed)
        sidebarToggleBtn.toolTip = isSidebarCollapsed
            ? L10n.t("Show Sidebar", "Afficher la barre latérale")
            : L10n.t("Hide Sidebar", "Masquer la barre latérale")
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            sidebarWidthConstraint.animator().constant = target
            contentHostTopConstraint.animator().constant = targetTop
        }
    }

    private func setupAboutView() {
        aboutPageController = AboutPageController(menuController: controller)
        embedInContentHost(aboutPageController.view)
    }

    private func embedInContentHost(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isHidden = true
        contentHost.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: contentHost.topAnchor, constant: 14),
            view.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)
        ])
    }

    private func applyContentHostBackground() {
        if isLightThemeActive() {
            contentHost?.layer?.backgroundColor = NSColor(srgbRed: 0.955, green: 0.965, blue: 0.982, alpha: 1.0).cgColor
        } else {
            contentHost?.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    private func setupDashboardView() {
        dashboardPageController = DashboardPageController(menuController: controller)
        dashboardPageController.onOpenActivity = { [weak self] in
            self?.switchTab(.activity)
        }
        dashboardPageController.onOpenProjects = { [weak self] in
            self?.switchTab(.projects)
        }
        embedInContentHost(dashboardPageController.view)
    }

    private func setupProjectsView() {
        let pane = makeScrollableStackPane()
        projectsScroll = pane.scroll
        projectsStack = pane.stack
        embedInContentHost(projectsScroll)
    }

    private func setupActivityView() {
        activityRootView = NSView()

        let headerRow = NSStackView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.setContentHuggingPriority(.required, for: .vertical)
        headerRow.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 4

        activityTitleLabel = NSTextField(labelWithString: L10n.t("Recent Activity", "Activité récente"))
        activityTitleLabel.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        activitySubLabel = NSTextField(labelWithString: L10n.t(
            "Files saved, shared with AI, and recent actions.",
            "Fichiers enregistrés, partagés avec l'IA et actions récentes."
        ))
        activitySubLabel.font = NSFont.systemFont(ofSize: 13)
        activitySubLabel.textColor = .secondaryLabelColor
        titleStack.addArrangedSubview(activityTitleLabel)
        titleStack.addArrangedSubview(activitySubLabel)
        headerRow.addArrangedSubview(titleStack)

        let hSpacer = NSView()
        hSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(hSpacer)

        activityClearBtn = makeActionButton(L10n.t("Clear", "Effacer"), symbol: "trash", controlSize: .small) {
            EventHistoryStore.shared.clear()
        }
        headerRow.addArrangedSubview(activityClearBtn)

        let filterBar = NSStackView()
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.orientation = .horizontal
        filterBar.spacing = 10
        filterBar.alignment = .centerY
        filterBar.setContentHuggingPriority(.required, for: .vertical)
        filterBar.setContentCompressionResistancePriority(.required, for: .vertical)

        activityScopeSegmented = NSSegmentedControl(
            labels: [
                L10n.t("Actions", "Actions"),
                L10n.t("Updated", "Enregistrés"),
                L10n.t("Shared", "Partagés"),
                L10n.t("Issues", "Problèmes"),
                L10n.t("All", "Tout")
            ],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onActivityFilterChanged)
        )
        activityScopeSegmented.controlSize = .small
        activityScopeSegmented.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        activityScopeSegmented.selectedSegment = 0
        filterBar.addArrangedSubview(activityScopeSegmented)

        activityProjectPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        activityProjectPopup.controlSize = .small
        activityProjectPopup.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        activityProjectPopup.target = self
        activityProjectPopup.action = #selector(onActivityFilterChanged)
        filterBar.addArrangedSubview(activityProjectPopup)

        activitySearchField = NSSearchField()
        activitySearchField.controlSize = .small
        activitySearchField.placeholderString = L10n.t("Search…", "Rechercher…")
        activitySearchField.delegate = self
        activitySearchField.setContentHuggingPriority(.init(1), for: .horizontal)
        activitySearchField.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        filterBar.addArrangedSubview(activitySearchField)

        let pane = makeScrollableStackPane()
        activityScroll = pane.scroll
        activityScroll.translatesAutoresizingMaskIntoConstraints = false
        activityStack = pane.stack
        activityStack.edgeInsets = NSEdgeInsets(top: 6, left: 28, bottom: 28, right: 28)
        activityStack.spacing = 10

        activityRootView.addSubview(headerRow)
        activityRootView.addSubview(filterBar)
        activityRootView.addSubview(activityScroll)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: activityRootView.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: activityRootView.leadingAnchor, constant: 28),
            headerRow.trailingAnchor.constraint(equalTo: activityRootView.trailingAnchor, constant: -28),

            filterBar.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            filterBar.leadingAnchor.constraint(equalTo: activityRootView.leadingAnchor, constant: 28),
            filterBar.trailingAnchor.constraint(equalTo: activityRootView.trailingAnchor, constant: -28),

            activityScroll.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 12),
            activityScroll.leadingAnchor.constraint(equalTo: activityRootView.leadingAnchor),
            activityScroll.trailingAnchor.constraint(equalTo: activityRootView.trailingAnchor),
            activityScroll.bottomAnchor.constraint(equalTo: activityRootView.bottomAnchor)
        ])

        embedInContentHost(activityRootView)
    }

    private func setupGitView() {
        gitPageController = GitGraphPageController(menuController: controller)
        embedInContentHost(gitPageController.view)
    }

    private func setupSkillsView() {
        skillsPageController = SkillsPageController(menuController: controller)
        embedInContentHost(skillsPageController.view)
    }

    private func setupSourcesView() {
        let pane = makeScrollableStackPane()
        sourcesScroll = pane.scroll
        sourcesStack = pane.stack
        embedInContentHost(sourcesScroll)
    }

    private func setupPermissionsView() {
        let pane = makeScrollableStackPane()
        permissionsScroll = pane.scroll
        permissionsStack = pane.stack
        embedInContentHost(permissionsScroll)
    }

    private func setupSettingsView() {
        let pane = makeScrollableStackPane()
        settingsScroll = pane.scroll
        settingsStack = pane.stack
        embedInContentHost(settingsScroll)
    }

    func switchTab(_ tab: NavTab) {
        activeTab = tab
        for (t, btn) in navButtons {
            btn.isSelected = (t == tab)
        }
        dashboardPageController.view.isHidden = (tab != .dashboard)
        projectsScroll.isHidden = (tab != .projects)
        activityRootView.isHidden = (tab != .activity)
        gitPageController.view.isHidden = (tab != .git)
        skillsPageController.view.isHidden = (tab != .skills)
        sourcesScroll.isHidden = (tab != .sources)
        permissionsScroll.isHidden = (tab != .permissions)
        settingsScroll.isHidden = (tab != .settings)
        aboutPageController.view.isHidden = (tab != .about)
        if dirtyTabs.contains(tab) {
            refreshCurrentTab()
        }
    }

    func show(tab: NavTab? = nil) {
        if let t = tab {
            switchTab(t)
        } else if dirtyTabs.contains(activeTab) {
            refreshCurrentTab()
        } else {
            syncSidebarHeader()
        }
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if CommandLine.arguments.contains("--cli") || !Bundle.main.bundlePath.hasSuffix(".app") {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func windowDidResize(_ notification: Notification) {
        guard let w = window, let swc = sidebarWidthConstraint else { return }
        if !isSidebarCollapsed {
            let desired: CGFloat = w.frame.width < 700 ? 168 : 204
            if abs(swc.constant - desired) > 1 {
                swc.constant = desired
            }
        }
        if activeTab == .projects,
           let host = contentHost,
           CommandSettingsStore.shared.settings.projectsGalleryMode {
            let shouldBeTwoCol = host.bounds.width >= 520
            if shouldBeTwoCol != lastProjectsTwoColState {
                reloadProjectsView()
            }
        }
    }

    func invalidateTabs(_ tabs: Set<NavTab>) {
        dirtyTabs.formUnion(tabs)
        syncSidebarHeader()
        if window.isVisible && tabs.contains(activeTab) {
            refreshCurrentTab()
        }
    }

    func refreshAll() {
        invalidateTabs([.dashboard, .projects, .activity, .git, .skills, .sources, .permissions, .settings, .about])
    }

    private func refreshCurrentTab() {
        syncSidebarHeader()
        reloadLocalizedChrome()
        dirtyTabs.remove(activeTab)
        switch activeTab {
        case .dashboard:   dashboardPageController?.reload()
        case .projects:    reloadProjectsView()
        case .activity:
            reloadActivityProjectFilter()
            applyActivityFilter()
        case .git:         gitPageController?.reload()
        case .skills:      skillsPageController?.reload()
        case .sources:     reloadSourcesView()
        case .permissions: reloadPermissionsView()
        case .settings:    reloadSettingsView()
        case .about:       aboutPageController?.reload()
        }
    }

    private func reloadLocalizedChrome() {
        navButtons[.dashboard]?.setTitle(L10n.t("Dashboard", "Tableau de bord"))
        navButtons[.projects]?.setTitle(L10n.t("Projects", "Projets"))
        navButtons[.activity]?.setTitle(L10n.t("Activity", "Activité"))
        navButtons[.skills]?.setTitle(L10n.t("Skills", "Compétences"))
        navButtons[.sources]?.setTitle(L10n.t("Trusted Apps", "Apps autorisées"))
        navButtons[.permissions]?.setTitle(L10n.t("Permissions", "Permissions"))
        navButtons[.settings]?.setTitle(L10n.t("Settings", "Réglages"))
        activityTitleLabel?.stringValue = L10n.t("Recent Activity", "Activité récente")
        activitySubLabel?.stringValue = L10n.t(
            "Files saved, shared with AI, and recent actions.",
            "Fichiers enregistrés, partagés avec l'IA et actions récentes."
        )
        activityClearBtn?.title = L10n.t("Clear", "Effacer")
        activitySearchField?.placeholderString = L10n.t("Search…", "Rechercher…")
        activityScopeSegmented?.setLabel(L10n.t("Actions", "Actions"), forSegment: 0)
        activityScopeSegmented?.setLabel(L10n.t("Updated", "Enregistrés"), forSegment: 1)
        activityScopeSegmented?.setLabel(L10n.t("Shared", "Partagés"), forSegment: 2)
        activityScopeSegmented?.setLabel(L10n.t("Issues", "Problèmes"), forSegment: 3)
        activityScopeSegmented?.setLabel(L10n.t("All", "Tout"), forSegment: 4)
            navButtons[.about]?.setTitle(L10n.t("About", "À propos"))
    }

    private func syncSidebarHeader() {
        guard let ctrl = controller else { return }
        let state = ctrl.currentState
        let color = colorForState(state)
        let fadeDuration: TimeInterval = (state == .normal || state == .paused) ? 0.45 : 0.26
        if state == .running {
            if let dotLayer = statusDot.layer {
                startLayerThinkingPulse(dotLayer)
            }
            sidebarGemView.setThinkingPulse(canvasEdge: 24)
        } else {
            if let dotLayer = statusDot.layer {
                animateLayerBackground(dotLayer, to: color, duration: fadeDuration)
            }
            let gemEntry = TrayIconCache.shared.entry(for: state, canvasEdge: 24)
            sidebarGemView.setIcon(gemEntry.image, cacheKey: gemEntry.key, animated: true, duration: fadeDuration)
        }

        switch state {
        case .normal:  statusTextLabel.stringValue = L10n.t("Listening", "Écoute active")
        case .paused:  statusTextLabel.stringValue = L10n.t("Paused", "En pause")
        case .running: statusTextLabel.stringValue = L10n.t("Running…", "Exécution…")
        case .success: statusTextLabel.stringValue = L10n.t("Updated", "Enregistré")
        case .copied:  statusTextLabel.stringValue = L10n.t("Copied for AI", "Copié pour l'IA")
        case .error:   statusTextLabel.stringValue = L10n.t("Action Failed", "À vérifier")
        case .ignored: statusTextLabel.stringValue = L10n.t("Ignored Copy", "Copie ignorée")
        }

        if let rootPath = controller?.root?.path, let plan = PlanStore.shared.activePlan(for: rootPath), !plan.tasks.isEmpty {
            let remaining = plan.tasks.count - plan.doneCount
            navButtons[.dashboard]?.setBadge(remaining > 0 ? "\(remaining)" : "✓")
        } else {
            navButtons[.dashboard]?.setBadge(nil)
        }
        let wsCount = WorkspaceStore.shared.workspaces.count
        navButtons[.projects]?.setBadge(wsCount > 0 ? "\(wsCount)" : nil)
        let activeSkillCount = SkillStore.shared.activeSkills.count
        navButtons[.skills]?.setBadge(activeSkillCount > 0 ? "\(activeSkillCount)" : nil)
    }

    // MARK: Tab 1 - Projects (Gallery & List Cards + Onboarding)

    private func makeActiveBadgePill() -> NSBox {
        let bStack = NSStackView()
        bStack.orientation = .horizontal
        bStack.alignment = .centerY
        bStack.edgeInsets = NSEdgeInsets(top: 0, left: 9, bottom: 0, right: 9)
        bStack.setContentHuggingPriority(.required, for: .horizontal)
        bStack.setContentHuggingPriority(.required, for: .vertical)

        let badgeLbl = NSTextField(labelWithString: L10n.t("● Active", "● Actif"))
        badgeLbl.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        badgeLbl.textColor = .systemGreen
        badgeLbl.setContentHuggingPriority(.required, for: .horizontal)
        badgeLbl.setContentHuggingPriority(.required, for: .vertical)
        badgeLbl.setContentCompressionResistancePriority(.required, for: .horizontal)
        bStack.addArrangedSubview(badgeLbl)

        let badgeBox = NSBox()
        badgeBox.boxType = .custom
        badgeBox.cornerRadius = 6
        badgeBox.borderWidth = 0
        badgeBox.contentViewMargins = .zero
        badgeBox.fillColor = NSColor.systemGreen.withAlphaComponent(0.15)
        badgeBox.setContentHuggingPriority(.required, for: .horizontal)
        badgeBox.setContentHuggingPriority(.required, for: .vertical)
        badgeBox.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeBox.heightAnchor.constraint(equalToConstant: 22).isActive = true
        bStack.translatesAutoresizingMaskIntoConstraints = false
        if let bc = badgeBox.contentView {
            bc.addSubview(bStack)
            NSLayoutConstraint.activate([
                bStack.topAnchor.constraint(equalTo: bc.topAnchor),
                bStack.leadingAnchor.constraint(equalTo: bc.leadingAnchor),
                bStack.trailingAnchor.constraint(equalTo: bc.trailingAnchor),
                bStack.bottomAnchor.constraint(equalTo: bc.bottomAnchor)
            ])
        }
        return badgeBox
    }

    private func makeProjectCard(ws: ProjectWorkspace, isActive: Bool, gallery: Bool) -> NSBox {
        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = gallery ? 12 : 11
        cardStack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.spacing = 12
        topRow.alignment = .centerY

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        let iconSize: CGFloat = gallery ? 40 : 34
        iconView.widthAnchor.constraint(equalToConstant: iconSize).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: iconSize).isActive = true
        iconView.image = cachedFileIcon(forPath: ws.path)
        topRow.addArrangedSubview(iconView)

        let infoStack = NSStackView()
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 3

        let nameLbl = NSTextField(labelWithString: ws.name)
        nameLbl.font = NSFont.systemFont(ofSize: gallery ? 15.5 : 16, weight: .semibold)
        nameLbl.lineBreakMode = .byTruncatingTail
        infoStack.addArrangedSubview(nameLbl)

        let pathLbl = NSTextField(labelWithString: abbreviateHomePath(ws.path))
        pathLbl.font = NSFont.systemFont(ofSize: 11.5)
        pathLbl.textColor = .secondaryLabelColor
        pathLbl.lineBreakMode = .byTruncatingMiddle
        infoStack.addArrangedSubview(pathLbl)

        topRow.addArrangedSubview(infoStack)

        let tSpacer = NSView()
        tSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(tSpacer)

        if isActive {
            topRow.addArrangedSubview(makeActiveBadgePill())
        } else {
            let useBtn = makeActionButton(
                gallery ? L10n.t("Use", "Activer") : L10n.t("Use This Folder", "Utiliser ce dossier"),
                symbol: "checkmark.circle",
                controlSize: gallery ? .small : .regular
            ) { [weak self] in
                DispatchQueue.main.async {
                    self?.controller?.switchWorkspace(id: ws.id)
                }
            }
            topRow.addArrangedSubview(useBtn)
        }

        cardStack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        cardStack.addArrangedSubview(sep)
        sep.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 8
        bottomRow.alignment = .centerY

        let shareFilesBtn = makeActionButton(
            gallery ? L10n.t("Share", "Partager") : L10n.t("Share Files", "Partager"),
            symbol: "doc.on.clipboard",
            controlSize: .small
        ) { [weak self] in
            self?.controller?.switchWorkspace(id: ws.id)
            self?.controller?.onDumpSrc()
        }
        bottomRow.addArrangedSubview(shareFilesBtn)

        let finderBtn = makeActionButton(
            gallery ? "Finder" : L10n.t("Open in Finder", "Ouvrir dans le Finder"),
            symbol: "folder",
            controlSize: .small
        ) {
            NSWorkspace.shared.activateFileViewerSelecting([ws.url])
        }
        bottomRow.addArrangedSubview(finderBtn)

        if FileManager.default.fileExists(atPath: ws.url.appendingPathComponent(".git").path) {
            let gitBtn = makeActionButton("Git", symbol: "arrow.triangle.branch", controlSize: .small) { [weak self] in
                self?.controller?.switchWorkspace(id: ws.id)
                self?.switchTab(.git)
            }
            bottomRow.addArrangedSubview(gitBtn)
        }

        let safeToggle = ActionButton(
            checkboxWithTitle: gallery ? L10n.t("Preview", "Aperçu") : L10n.t("Safe Preview", "Mode aperçu"),
            target: nil,
            action: nil
        )
        safeToggle.controlSize = .small
        safeToggle.font = NSFont.systemFont(ofSize: 11.5)
        safeToggle.toolTip = L10n.t("Preview changes without touching files on disk", "Tester sans modifier vos fichiers")
        safeToggle.state = ws.dryRun ? .on : .off
        safeToggle.onAction = { [weak self] in
            let nextDry = (safeToggle.state == .on)
            WorkspaceStore.shared.setDryRun(for: ws.id, nextDry)
            if ws.id == WorkspaceStore.shared.activeWorkspaceId {
                self?.controller?.syncWithActiveWorkspace()
            }
        }
        safeToggle.target = safeToggle
        safeToggle.action = #selector(ActionButton.triggerAction)
        bottomRow.addArrangedSubview(safeToggle)

        let bSpacer = NSView()
        bSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        bottomRow.addArrangedSubview(bSpacer)

        let removeBtn = makeActionButton(
            gallery ? "" : L10n.t("Remove", "Retirer"),
            symbol: "xmark.circle",
            controlSize: .small
        ) { [weak self] in
            DispatchQueue.main.async {
                WorkspaceStore.shared.remove(id: ws.id)
                self?.controller?.syncWithActiveWorkspace()
            }
        }
        removeBtn.toolTip = L10n.t("Remove from list (files stay on disk)", "Retirer de la liste (fichiers conservés)")
        bottomRow.addArrangedSubview(removeBtn)

        cardStack.addArrangedSubview(bottomRow)
        bottomRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        return makeGlassCardBox(highlighted: isActive, innerStack: cardStack)
    }

    private func reloadProjectsView() {
        let stack = projectsStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let galleryMode = CommandSettingsStore.shared.settings.projectsGalleryMode

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 10

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 4

        let titleLbl = NSTextField(labelWithString: L10n.t("Your Workspaces", "Vos espaces de travail"))
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        let subLbl = NSTextField(labelWithString: L10n.t(
            "Choose the folder or Obsidian vault where your files live.",
            "Choisissez le dossier ou le coffre Obsidian où vivent vos fichiers."
        ))
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(spacer)

        let layoutSeg = NSSegmentedControl(labels: ["", ""], trackingMode: .selectOne, target: self, action: #selector(onProjectsLayoutChanged(_:)))
        if let gImg = makeSymbol("square.grid.2x2", pointSize: 12, weight: .medium) {
            layoutSeg.setImage(gImg, forSegment: 0)
        } else {
            layoutSeg.setLabel(L10n.t("Gallery", "Galerie"), forSegment: 0)
        }
        if let lImg = makeSymbol("list.bullet", pointSize: 12, weight: .medium) {
            layoutSeg.setImage(lImg, forSegment: 1)
        } else {
            layoutSeg.setLabel(L10n.t("List", "Liste"), forSegment: 1)
        }
        layoutSeg.setToolTip(L10n.t("Gallery View", "Vue Galerie"), forSegment: 0)
        layoutSeg.setToolTip(L10n.t("List View", "Vue Liste"), forSegment: 1)
        layoutSeg.selectedSegment = galleryMode ? 0 : 1
        headerRow.addArrangedSubview(layoutSeg)

        let addBtn = makeActionButton(L10n.t("Add Folder…", "Ajouter un dossier…"), symbol: "folder.badge.plus", accent: true) { [weak self] in
            self?.controller?.promptAddProject()
        }
        headerRow.addArrangedSubview(addBtn)

        stack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        let workspaces = WorkspaceStore.shared.workspaces
        if workspaces.isEmpty {
            let wStack = NSStackView()
            wStack.orientation = .vertical
            wStack.alignment = .centerX
            wStack.spacing = 14
            wStack.edgeInsets = NSEdgeInsets(top: 34, left: 30, bottom: 34, right: 30)

            if let heroIcon = makeSymbol("folder.badge.plus", pointSize: 42, weight: .regular, color: .controlAccentColor) {
                wStack.addArrangedSubview(NSImageView(image: heroIcon))
            }

            let wTitle = NSTextField(labelWithString: L10n.t(
                "Welcome! Connect your first folder or Obsidian vault",
                "Bienvenue ! Connectez votre premier dossier ou coffre Obsidian"
            ))
            wTitle.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
            wStack.addArrangedSubview(wTitle)

            let steps = NSTextField(labelWithString: L10n.t(
                "1. Pick a folder below   →   2. Copy text from any AI   →   3. Files update automatically",
                "1. Choisissez un dossier   →   2. Copiez depuis n'importe quelle IA   →   3. Vos fichiers se mettent à jour"
            ))
            steps.font = NSFont.systemFont(ofSize: 13)
            steps.textColor = .secondaryLabelColor
            wStack.addArrangedSubview(steps)

            let pickBtn = makeActionButton(L10n.t("Choose a Folder…", "Choisir un dossier…"), symbol: "plus", accent: true) { [weak self] in
                self?.controller?.promptAddProject()
            }
            wStack.addArrangedSubview(pickBtn)

            let welcomeCard = makeGlassCardBox(highlighted: true, innerStack: wStack)
            stack.addArrangedSubview(welcomeCard)
            welcomeCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        let activeId = WorkspaceStore.shared.activeWorkspaceId
        let useTwoColumns = galleryMode && (contentHost.bounds.width == 0 || contentHost.bounds.width >= 520)
        lastProjectsTwoColState = useTwoColumns
        if useTwoColumns {
            var idx = 0
            while idx < workspaces.count {
                let rowStack = NSStackView()
                rowStack.orientation = .horizontal
                rowStack.distribution = .fillEqually
                rowStack.spacing = 14
                rowStack.alignment = .top

                let ws1 = workspaces[idx]
                rowStack.addArrangedSubview(makeProjectCard(ws: ws1, isActive: ws1.id == activeId, gallery: true))

                if idx + 1 < workspaces.count {
                    let ws2 = workspaces[idx + 1]
                    rowStack.addArrangedSubview(makeProjectCard(ws: ws2, isActive: ws2.id == activeId, gallery: true))
                } else {
                    let placeholder = NSView()
                    placeholder.translatesAutoresizingMaskIntoConstraints = false
                    rowStack.addArrangedSubview(placeholder)
                }

                stack.addArrangedSubview(rowStack)
                rowStack.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
                idx += 2
            }
        } else {
            for ws in workspaces {
                let card = makeProjectCard(ws: ws, isActive: ws.id == activeId, gallery: false)
                stack.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            }
        }
    }

    // MARK: Tab 2 - Activity

    private func reloadActivityProjectFilter() {
        let previousObj = activityProjectPopup.selectedItem?.representedObject as? String
        activityProjectPopup.removeAllItems()
        activityProjectPopup.addItem(withTitle: L10n.t("All Workspaces", "Tous les espaces"))
        for ws in WorkspaceStore.shared.workspaces {
            let item = NSMenuItem(title: ws.name, action: nil, keyEquivalent: "")
            item.representedObject = ws.path
            activityProjectPopup.menu?.addItem(item)
        }
        if let prev = previousObj,
           let idx = (0..<activityProjectPopup.numberOfItems).first(where: { (activityProjectPopup.item(at: $0)?.representedObject as? String) == prev }) {
            activityProjectPopup.selectItem(at: idx)
        } else {
            activityProjectPopup.selectItem(at: 0)
        }
    }

    private func daySectionTitle(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return L10n.t("Today", "Aujourd'hui") }
        if cal.isDateInYesterday(date) { return L10n.t("Yesterday", "Hier") }
        let f = DateFormatter()
        f.locale = Locale(identifier: L10n.isFrench ? "fr" : "en")
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: date)
    }

    private func makeCircularStatusBadge(symbol: String, color: NSColor) -> NSBox {
        let badge = NSBox()
        badge.boxType = .custom
        badge.cornerRadius = 17
        badge.borderWidth = 0
        badge.contentViewMargins = .zero
        badge.fillColor = color.withAlphaComponent(0.14)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.widthAnchor.constraint(equalToConstant: 34).isActive = true
        badge.heightAnchor.constraint(equalToConstant: 34).isActive = true

        if let sym = makeSymbol(symbol, pointSize: 15, weight: .semibold, color: color), let bc = badge.contentView {
            let iv = NSImageView(image: sym)
            iv.translatesAutoresizingMaskIntoConstraints = false
            bc.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.centerXAnchor.constraint(equalTo: bc.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: bc.centerYAnchor)
            ])
        }
        return badge
    }

    private func applyActivityFilter() {
        let all = EventHistoryStore.shared.events
        let seg = activityScopeSegmented.selectedSegment
        let selectedProjPath = activityProjectPopup.selectedItem?.representedObject as? String
        let query = activitySearchField.stringValue.trimmingCharacters(in: CharacterSet.whitespaces).lowercased()

        filteredEvents = all.filter { ev in
            if let projPath = selectedProjPath, ev.projectPath != projPath {
                return false
            }
            switch seg {
            case 0: if ev.status == "ignored" { return false }
            case 1: if ev.status != "written" && ev.status != "dry-run" { return false }
            case 2: if ev.status != "copied" { return false }
            case 3: if ev.status != "error" && ev.status != "ignored" { return false }
            default: break
            }
            if !query.isEmpty {
                let hay = "\(ev.projectName) \(ev.sourceApp) \(ev.summary) \(ev.rawPreview)".lowercased()
                if !hay.contains(query) { return false }
            }
            return true
        }

        reloadActivityCards()
    }

    private func reloadActivityCards() {
        let stack = activityStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let visible = Array(filteredEvents.prefix(activityVisibleLimit))
        if visible.isEmpty {
            let emptyStack = NSStackView()
            emptyStack.orientation = .vertical
            emptyStack.alignment = .centerX
            emptyStack.spacing = 10
            emptyStack.edgeInsets = NSEdgeInsets(top: 34, left: 28, bottom: 34, right: 28)

            if let ico = makeSymbol("clock.arrow.circlepath", pointSize: 34, weight: .regular, color: .secondaryLabelColor) {
                emptyStack.addArrangedSubview(NSImageView(image: ico))
            }
            let eTitle = NSTextField(labelWithString: L10n.t("No activity to show", "Aucune activité à afficher"))
            eTitle.font = NSFont.systemFont(ofSize: 15.5, weight: .semibold)
            let eSub = NSTextField(labelWithString: L10n.t(
                "Actions appear here automatically when you copy from an AI or share files.",
                "Les actions apparaissent ici dès que vous copiez depuis une IA ou partagez des fichiers."
            ))
            eSub.font = NSFont.systemFont(ofSize: 12.5)
            eSub.textColor = .secondaryLabelColor
            emptyStack.addArrangedSubview(eTitle)
            emptyStack.addArrangedSubview(eSub)

            let card = makeGlassCardBox(highlighted: false, innerStack: emptyStack)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        var lastSection = ""
        for ev in visible {
            let dayTitle = daySectionTitle(for: ev.timestamp)
            if dayTitle != lastSection {
                lastSection = dayTitle
                let dayLbl = NSTextField(labelWithString: dayTitle)
                dayLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
                dayLbl.textColor = .secondaryLabelColor
                stack.addArrangedSubview(dayLbl)
            }

            let card = makeActivityTimelineCard(for: ev)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
        }

        if filteredEvents.count > visible.count {
            let remaining = filteredEvents.count - visible.count
            let moreBtn = makeActionButton(
                L10n.t("Show More (\(remaining) older)", "Afficher plus (\(remaining) restants)"),
                symbol: "arrow.down.circle"
            ) { [weak self] in
                self?.activityVisibleLimit += 30
                self?.reloadActivityCards()
            }
            stack.addArrangedSubview(moreBtn)
        }
    }

    private func makeDiffBlockBox(title: String, body: String, tint: NSColor) -> NSBox {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)

        let hdr = NSTextField(labelWithString: title)
        hdr.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        hdr.textColor = tint
        stack.addArrangedSubview(hdr)

        let lineCount = body.components(separatedBy: "\n").count
        if lineCount > 12 || body.count > 650 {
            let scroll = NSScrollView()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            scroll.borderType = .noBorder

            let tv = NSTextView()
            tv.isEditable = false
            tv.isSelectable = true
            tv.drawsBackground = false
            tv.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            tv.textColor = .labelColor
            tv.string = body
            tv.isVerticallyResizable = true
            tv.isHorizontallyResizable = false
            tv.autoresizingMask = [.width]
            tv.textContainer?.widthTracksTextView = true
            scroll.documentView = tv

            stack.addArrangedSubview(scroll)
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
            scroll.heightAnchor.constraint(equalToConstant: 170).isActive = true
        } else {
            let codeLbl = NSTextField(wrappingLabelWithString: body)
            codeLbl.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            codeLbl.textColor = .labelColor
            codeLbl.isSelectable = true
            codeLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            stack.addArrangedSubview(codeLbl)
        }

        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.contentViewMargins = .zero
        box.fillColor = tint.withAlphaComponent(0.08)
        box.borderColor = tint.withAlphaComponent(0.24)
        box.borderWidth = 0.75
        box.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let content = box.contentView {
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: content.topAnchor),
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                stack.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }
        return box
    }

    private func makeClickableActionRow(
        action: RouterEventAction,
        isExpanded: Bool,
        hasDetails: Bool,
        onTap: @escaping () -> Void
    ) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY

        let iconName = action.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        let iconColor: NSColor = action.ok
            ? (["READ", "TREE", "GREP", "DUMP"].contains(action.badge) ? .systemPurple : .systemGreen)
            : .systemRed
        let icoView = NSImageView()
        icoView.translatesAutoresizingMaskIntoConstraints = false
        icoView.widthAnchor.constraint(equalToConstant: 15).isActive = true
        icoView.heightAnchor.constraint(equalToConstant: 15).isActive = true
        icoView.image = makeSymbol(iconName, pointSize: 13, weight: .semibold, color: iconColor)
        row.addArrangedSubview(icoView)

        let cleanTitle = friendlyActionDescription(action)
            .replacingOccurrences(of: "^[✓✖•]\\s*", with: "", options: .regularExpression)
        let titleLbl = NSTextField(labelWithString: cleanTitle)
        titleLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        titleLbl.textColor = action.ok ? .labelColor : .systemRed
        titleLbl.lineBreakMode = .byTruncatingMiddle
        titleLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        row.addArrangedSubview(titleLbl)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)

        if hasDetails {
            let countText: String = {
                if action.changes.count > 1 {
                    return L10n.t("\(action.changes.count) changes", "\(action.changes.count) modifs")
                }
                return isExpanded ? L10n.t("Hide", "Masquer") : L10n.t("Inspect", "Voir")
            }()
            let countLbl = NSTextField(labelWithString: countText)
            countLbl.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            countLbl.textColor = .secondaryLabelColor
            row.addArrangedSubview(countLbl)

            let chev = NSImageView()
            chev.translatesAutoresizingMaskIntoConstraints = false
            chev.widthAnchor.constraint(equalToConstant: 12).isActive = true
            chev.heightAnchor.constraint(equalToConstant: 12).isActive = true
            chev.image = makeSymbol(
                isExpanded ? "chevron.down" : "chevron.right",
                pointSize: 10.5,
                weight: .semibold,
                color: .secondaryLabelColor
            )
            row.addArrangedSubview(chev)
        }

        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 0
        box.contentViewMargins = .zero
        box.fillColor = isExpanded
            ? NSColor.controlAccentColor.withAlphaComponent(0.09)
            : NSColor.labelColor.withAlphaComponent(0.03)
        box.translatesAutoresizingMaskIntoConstraints = false
        row.translatesAutoresizingMaskIntoConstraints = false
        if let content = box.contentView {
            content.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: content.topAnchor, constant: 7),
                row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
                row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
                row.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -7)
            ])
        }

        let holder = ActionButton(title: "", target: nil, action: nil)
        holder.isBordered = false
        holder.isTransparent = false
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.onAction = onTap
        holder.target = holder
        holder.action = #selector(ActionButton.triggerAction)

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(box)
        container.addSubview(holder)
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: container.topAnchor),
            box.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            box.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            box.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            holder.topAnchor.constraint(equalTo: container.topAnchor),
            holder.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            holder.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            holder.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    private func makeActivityTimelineCard(for ev: RouterEvent) -> NSBox {
        let meta = friendlyStatusMeta(for: ev.status)
        let showRaw = rawExpandedEventIds.contains(ev.id)

        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 8
        cardStack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)

        // 1. Time-Log Header Row (Exact Time + Status + Workspace + Source)
        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.spacing = 10
        topRow.alignment = .centerY

        let timePillStack = NSStackView()
        timePillStack.orientation = .horizontal
        timePillStack.spacing = 6
        timePillStack.alignment = .centerY
        timePillStack.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = meta.color.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        timePillStack.addArrangedSubview(dot)

        let clockLbl = NSTextField(labelWithString: Self.clockTimeFormatter.string(from: ev.timestamp))
        clockLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        clockLbl.textColor = .labelColor
        timePillStack.addArrangedSubview(clockLbl)

        let timeBox = NSBox()
        timeBox.boxType = .custom
        timeBox.cornerRadius = 7
        timeBox.borderWidth = 0
        timeBox.contentViewMargins = .zero
        timeBox.fillColor = meta.color.withAlphaComponent(0.12)
        timePillStack.translatesAutoresizingMaskIntoConstraints = false
        if let tc = timeBox.contentView {
            tc.addSubview(timePillStack)
            NSLayoutConstraint.activate([
                timePillStack.topAnchor.constraint(equalTo: tc.topAnchor),
                timePillStack.leadingAnchor.constraint(equalTo: tc.leadingAnchor),
                timePillStack.trailingAnchor.constraint(equalTo: tc.trailingAnchor),
                timePillStack.bottomAnchor.constraint(equalTo: tc.bottomAnchor)
            ])
        }
        topRow.addArrangedSubview(timeBox)

        let statusLbl = NSTextField(labelWithString: meta.title)
        statusLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        statusLbl.textColor = meta.color
        topRow.addArrangedSubview(statusLbl)

        let fromWord = L10n.t("from", "depuis")
        let metaLbl = NSTextField(labelWithString: "· \(ev.projectName) · \(fromWord) \(ev.sourceApp)")
        metaLbl.font = NSFont.systemFont(ofSize: 12)
        metaLbl.textColor = .secondaryLabelColor
        metaLbl.lineBreakMode = .byTruncatingTail
        metaLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(metaLbl)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(spacer)

        let isRestorable = ev.actions.contains { ["NEW", "UPDATE", "DELETE", "MOVE"].contains($0.badge) }
        if isRestorable {
            let restoreBtn = makeActionButton(
                L10n.t("Restore", "Restaurer"),
                symbol: "arrow.uturn.backward",
                controlSize: .small
            ) { [weak self] in
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.t("Restore this entire batch?", "Restaurer tout ce lot ?")
                alert.informativeText = L10n.t(
                    "This will restore all files modified in this event to their previous state.",
                    "Tous les fichiers modifiés dans cet événement seront rétablis à leur état précédent."
                )
                alert.addButton(withTitle: L10n.t("Restore All", "Tout restaurer"))
                alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))

                if alert.runModal() == .alertFirstButtonReturn {
                    let res = revertEventBatch(event: ev)
                    self?.controller?.syncWithActiveWorkspace()
                    self?.controller?.setRouterState(res.ok ? .success : .error, holdDuration: 1.4)
                    self?.reloadActivityCards()
                }
            }
            restoreBtn.toolTip = L10n.t("Restore all files modified in this event", "Restaurer tous les fichiers modifiés dans cet événement")
            topRow.addArrangedSubview(restoreBtn)
        }

        let expandableActionIndices = ev.actions.enumerated().compactMap { idx, a in
            (!a.changes.isEmpty || !a.detail.isEmpty) ? idx : nil
        }
        if !expandableActionIndices.isEmpty {
            let allExpanded = expandableActionIndices.allSatisfy { expandedActionKeys.contains("\(ev.id)::\($0)") }
            let expAllBtn = makeActionButton(
                allExpanded ? L10n.t("Collapse", "Réduire") : L10n.t("Expand All", "Tout voir"),
                controlSize: .small
            ) { [weak self] in
                guard let self = self else { return }
                if allExpanded {
                    for idx in expandableActionIndices { self.expandedActionKeys.remove("\(ev.id)::\(idx)") }
                } else {
                    for idx in expandableActionIndices { self.expandedActionKeys.insert("\(ev.id)::\(idx)") }
                }
                self.reloadActivityCards()
            }
            topRow.addArrangedSubview(expAllBtn)
        }

        if !ev.rawPreview.isEmpty {
            let rawBtn = makeActionButton(
                showRaw ? L10n.t("Hide AI Log", "Masquer log") : L10n.t("Full AI Log", "Log IA"),
                controlSize: .small
            ) { [weak self] in
                guard let self = self else { return }
                if self.rawExpandedEventIds.contains(ev.id) {
                    self.rawExpandedEventIds.remove(ev.id)
                } else {
                    self.rawExpandedEventIds.insert(ev.id)
                }
                self.reloadActivityCards()
            }
            topRow.addArrangedSubview(rawBtn)
        }

        let folderBtn = makeActionButton("", symbol: "folder", controlSize: .small) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: ev.projectPath)])
        }
        folderBtn.toolTip = L10n.t("Open Workspace in Finder", "Ouvrir le dossier dans le Finder")
        topRow.addArrangedSubview(folderBtn)

        let copyBtn = makeActionButton("", symbol: "doc.on.doc", controlSize: .small) { [weak self] in
            self?.copyEventDetails(ev)
        }
        copyBtn.toolTip = L10n.t("Copy Details", "Copier les détails")
        topRow.addArrangedSubview(copyBtn)

        cardStack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        // 2. List of Actions Under the Time Header (Click any action to inspect exact block changes)
        if ev.actions.isEmpty {
            let msgLbl = NSTextField(wrappingLabelWithString: friendlyEventHeadline(ev))
            msgLbl.font = NSFont.systemFont(ofSize: 12.5)
            msgLbl.textColor = .secondaryLabelColor
            cardStack.addArrangedSubview(msgLbl)
        } else {
            for (idx, action) in ev.actions.enumerated() {
                let actionKey = "\(ev.id)::\(idx)"
                let hasDetails = !action.changes.isEmpty || !action.detail.isEmpty
                let isExpanded = expandedActionKeys.contains(actionKey)

                let actionRow = makeClickableActionRow(
                    action: action,
                    isExpanded: isExpanded,
                    hasDetails: hasDetails
                ) { [weak self] in
                    guard let self = self, hasDetails else { return }
                    if self.expandedActionKeys.contains(actionKey) {
                        self.expandedActionKeys.remove(actionKey)
                    } else {
                        self.expandedActionKeys.insert(actionKey)
                    }
                    self.reloadActivityCards()
                }
                cardStack.addArrangedSubview(actionRow)
                actionRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

                if isExpanded {
                    let detailStack = NSStackView()
                    detailStack.orientation = .vertical
                    detailStack.alignment = .leading
                    detailStack.spacing = 8
                    detailStack.edgeInsets = NSEdgeInsets(top: 4, left: 20, bottom: 4, right: 0)

                    if ["NEW", "UPDATE", "DELETE", "MOVE"].contains(action.badge) {
                        let actRestoreBtn = makeActionButton(
                            L10n.t("Restore File", "Restaurer ce fichier"),
                            symbol: "arrow.uturn.backward",
                            controlSize: .small
                        ) { [weak self] in
                            let res = revertActivityAction(event: ev, action: action)
                            self?.controller?.syncWithActiveWorkspace()
                            self?.controller?.setRouterState(res.ok ? .success : .error, holdDuration: 1.4)
                            self?.reloadActivityCards()
                        }
                        detailStack.addArrangedSubview(actRestoreBtn)
                    }

                    if action.changes.isEmpty {
                        let detLbl = NSTextField(wrappingLabelWithString: action.detail)
                        detLbl.font = NSFont.systemFont(ofSize: 12)
                        detLbl.textColor = .secondaryLabelColor
                        detailStack.addArrangedSubview(detLbl)
                    } else {
                        for (cIdx, ch) in action.changes.enumerated() {
                            if action.changes.count > 1 {
                                let chTitle = NSTextField(labelWithString: L10n.t(
                                    "Change \(ch.label)",
                                    "Modification \(ch.label)"
                                ))
                                chTitle.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                                chTitle.textColor = .secondaryLabelColor
                                detailStack.addArrangedSubview(chTitle)
                            }
                            _ = cIdx

                            if !ch.before.isEmpty {
                                let beforeLabel: String = {
                                    switch action.badge {
                                    case "CMD":    return L10n.t("Command", "Commande")
                                    case "MOVE":   return L10n.t("From", "De")
                                    case "DELETE": return L10n.t("Moved to Trash", "Mis à la corbeille")
                                    case "GREP":   return L10n.t("Search Query", "Recherche")
                                    default:
                                        if action.kind == "insert" {
                                            return L10n.t("Anchor (\(ch.label))", "Repère (\(ch.label))")
                                        }
                                        return L10n.t("Changed this block", "Bloc d'origine")
                                    }
                                }()
                                let bBox = makeDiffBlockBox(title: beforeLabel, body: ch.before, tint: .systemRed)
                                detailStack.addArrangedSubview(bBox)
                                bBox.widthAnchor.constraint(equalTo: detailStack.widthAnchor, constant: -20).isActive = true
                            }

                            if !ch.after.isEmpty {
                                let afterLabel: String = {
                                    switch action.badge {
                                    case "CMD":  return L10n.t("Output (\(ch.label))", "Sortie (\(ch.label))")
                                    case "MOVE": return L10n.t("To", "Vers")
                                    case "NEW", "UPDATE":
                                        return action.kind == "replace"
                                            ? L10n.t("To this block", "Nouveau bloc")
                                            : L10n.t("Written content", "Contenu écrit")
                                    case "READ", "TREE", "GREP":
                                        return L10n.t("Shared with AI", "Partagé avec l'IA")
                                    default:
                                        return L10n.t("To this block", "Nouveau bloc")
                                    }
                                }()
                                let aBox = makeDiffBlockBox(title: afterLabel, body: ch.after, tint: .systemGreen)
                                detailStack.addArrangedSubview(aBox)
                                aBox.widthAnchor.constraint(equalTo: detailStack.widthAnchor, constant: -20).isActive = true
                            }
                        }
                    }

                    cardStack.addArrangedSubview(detailStack)
                    detailStack.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true
                }
            }
        }

        if showRaw && !ev.rawPreview.isEmpty {
            let rawStack = NSStackView()
            rawStack.orientation = .vertical
            rawStack.alignment = .leading
            rawStack.spacing = 6
            rawStack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)

            let rawTitle = NSTextField(labelWithString: L10n.t("Full AI Clipboard Log", "Log complet envoyé par l'IA"))
            rawTitle.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            rawTitle.textColor = .secondaryLabelColor
            rawStack.addArrangedSubview(rawTitle)

            let rScroll = NSScrollView()
            rScroll.translatesAutoresizingMaskIntoConstraints = false
            rScroll.hasVerticalScroller = true
            rScroll.drawsBackground = false
            rScroll.borderType = .noBorder

            let rTv = NSTextView()
            rTv.isEditable = false
            rTv.isSelectable = true
            rTv.drawsBackground = false
            rTv.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            rTv.textColor = .labelColor
            rTv.string = ev.rawPreview
            rTv.isVerticallyResizable = true
            rTv.isHorizontallyResizable = false
            rTv.autoresizingMask = [.width]
            rTv.textContainer?.widthTracksTextView = true
            rScroll.documentView = rTv

            rawStack.addArrangedSubview(rScroll)
            rScroll.widthAnchor.constraint(equalTo: rawStack.widthAnchor, constant: -24).isActive = true
            rScroll.heightAnchor.constraint(equalToConstant: 210).isActive = true

            let rawBox = makeGlassCardBox(highlighted: false, innerStack: rawStack)
            cardStack.addArrangedSubview(rawBox)
            rawBox.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true
        }

        return makeGlassCardBox(highlighted: false, innerStack: cardStack)
    }

    private func friendlyStatusMeta(for status: String) -> (title: String, symbol: String, color: NSColor) {
        switch status {
        case "written": return (L10n.t("Files Updated", "Fichiers enregistrés"), "checkmark.circle.fill", .systemGreen)
        case "dry-run": return (L10n.t("Preview Only", "Aperçu simulé"), "eye.circle.fill", .systemTeal)
        case "copied":  return (L10n.t("Copied for AI", "Copié pour l'IA"), "doc.on.clipboard.fill", .systemPurple)
        case "error":   return (L10n.t("Action Failed", "Action impossible"), "exclamationmark.triangle.fill", .systemRed)
        case "ignored": return (L10n.t("Ignored Copy", "Copie ignorée"), "minus.circle.fill", .systemOrange)
        default:        return (status.capitalized, "circle.fill", .secondaryLabelColor)
        }
    }

    private func friendlyEventHeadline(_ ev: RouterEvent) -> String {
        if let first = ev.actions.first, ev.actions.count == 1 {
            return friendlyActionDescription(first)
                .replacingOccurrences(of: "^[✓✖•]\\s*", with: "", options: .regularExpression)
        }
        if !ev.actions.isEmpty {
            let cmds = ev.actions.prefix(3).map { a in
                a.target.isEmpty ? "@@\(a.kind)" : "@@\(a.kind): \(a.target)"
            }.joined(separator: " · ")
            return ev.actions.count > 3 ? "\(cmds) (+\(ev.actions.count - 3))" : cmds
        }
        if ev.summary.hasPrefix("No @@<action> frames") {
            let snippet = ev.summary.replacingOccurrences(of: #"^No @@<action> frames\s*·\s*"#, with: "", options: .regularExpression)
            return L10n.t(
                "Regular clipboard copy - \(snippet)",
                "Copie normale (sans instruction IA) - \(snippet)"
            )
        }
        if ev.summary.hasPrefix("Blocked disabled source") {
            return L10n.t(
                "Paused app '\(ev.sourceApp)' - enable it in Trusted Apps",
                "Application en pause « \(ev.sourceApp) » - activez-la dans Apps autorisées"
            )
        }
        return ev.summary
    }

    private func friendlyActionDescription(_ action: RouterEventAction) -> String {
        switch action.badge {
        case "NEW":    return L10n.t("✓ Created \(action.target)", "✓ Créé : \(action.target)")
        case "UPDATE": return L10n.t("✓ Updated \(action.target)", "✓ Mis à jour : \(action.target)")
        case "MOVE":   return L10n.t("✓ Moved \(action.target)", "✓ Déplacé : \(action.target)")
        case "DELETE": return L10n.t("✓ Moved to Trash: \(action.target)", "✓ Mis à la corbeille : \(action.target)")
        case "READ":   return L10n.t("✓ Shared \(action.target) with AI", "✓ Lu pour l'IA : \(action.target)")
        case "TREE":   return L10n.t("✓ Shared folder structure (\(action.target))", "✓ Arborescence partagée (\(action.target))")
        case "GREP":   return L10n.t("✓ Searched '\(action.target)' (\(action.detail))", "✓ Recherche « \(action.target) » (\(action.detail))")
        case "CMD":    return L10n.t("✓ Ran '\(action.target)' (\(action.detail))", "✓ Exécuté « \(action.target) » (\(action.detail))")
        case "TERM":   return L10n.t("✓ Opened in Terminal: \(action.target)", "✓ Ouvert dans le Terminal : \(action.target)")
        case "GIT":    return "✓ Git: \(action.target) (\(action.detail))"
        case "DUMP":   return L10n.t("✓ Shared \(action.target)", "✓ Partagé : \(action.target)")
        case "SKILLS": return L10n.t("✓ Loaded skills: \(action.target)", "✓ Compétence(s) chargée(s) : \(action.target)")
        case "SKILL+": return L10n.t("✓ Activated skill: \(action.target)", "✓ Compétence activée : \(action.target)")
        case "SKILL-": return L10n.t("✓ Deactivated skill: \(action.target)", "✓ Compétence désactivée : \(action.target)")
        case "AUDIT":  return L10n.t("✓ Saved audit note", "✓ Note de contrôle enregistrée")
        case "RESUME": return L10n.t("✓ Saved summary note", "✓ Résumé enregistré")
        case "CAL":    return "✓ @@\(action.kind): \(action.target)"
        case "REM":    return "✓ @@\(action.kind): \(action.target)"
        case "TIMER":  return "✓ @@\(action.kind): \(action.target)"
        case "MAIL":   return "✓ @@\(action.kind): \(action.target)"
        case "CONT":   return "✓ @@\(action.kind): \(action.target)"
        case "MSG":    return "✓ @@\(action.kind): \(action.target)"
        case "OPEN":   return "✓ @@open: \(action.target)"
        case "FINDER": return "✓ @@reveal: \(action.target)"
        case "APP":    return "✓ @@app-open: \(action.target)"
        case "MAPS":   return "✓ @@maps: \(action.target)"
        case "ROUTE":  return "✓ @@maps-route: \(action.target)"
        case "WEB":    return "✓ @@web-search: \(action.target)"
        case "SHORT":  return "✓ @@shortcut: \(action.target)"
        case "API":    return "✓ @@\(action.kind): \(action.target)"
        case "WS":     return "✓ @@ws: \(action.target)"
        case "PLAN":   return "✓ @@\(action.kind): \(action.target)"
        case "RESTORE": return "✓ @@restore: \(action.target)"
        case "ERROR":  return L10n.t("✖ Couldn't complete \(action.target): \(action.detail)", "✖ Échec pour \(action.target) : \(action.detail)")
        default:       return "• \(action.badge): \(action.target)"
        }
    }

    private func copyEventDetails(_ ev: RouterEvent) {
        let body = ev.rawPreview.isEmpty ? ev.summary : ev.rawPreview
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("# ACTIVITY DETAILS (\(ev.projectName))\nSource: dump-src\n\n```\n\(body)\n```", forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        controller?.setRouterState(.copied, holdDuration: 1.2)
    }

    // MARK: Tab 3 - Trusted Apps

    private func reloadSourcesView() {
        let stack = sourcesStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 4

        let titleLbl = NSTextField(labelWithString: L10n.t("Trusted Apps", "Applications autorisées"))
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        let subLbl = NSTextField(labelWithString: L10n.t(
            "Choose which apps can trigger actions when you copy text.",
            "Choisissez quelles applications peuvent déclencher des actions lors d'une copie."
        ))
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(spacer)

        if let st = controller?.store {
            let enableAll = makeActionButton(L10n.t("Allow All", "Tout autoriser"), controlSize: .small) { [weak self] in
                for item in st.sources { st.setEnabled(item.key, true) }
                self?.reloadSourcesView()
            }
            let disableAll = makeActionButton(L10n.t("Pause All", "Tout bloquer"), controlSize: .small) { [weak self] in
                for item in st.sources { st.setEnabled(item.key, false) }
                self?.reloadSourcesView()
            }
            headerRow.addArrangedSubview(enableAll)
            headerRow.addArrangedSubview(disableAll)
        }

        stack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        guard let st = controller?.store else {
            let eStack = NSStackView()
            eStack.edgeInsets = NSEdgeInsets(top: 24, left: 20, bottom: 24, right: 20)
            let lbl = NSTextField(labelWithString: L10n.t(
                "Add or select a workspace in Projects first to manage trusted apps for that folder.",
                "Ajoutez ou sélectionnez d'abord un dossier dans Projets pour gérer ses applications."
            ))
            lbl.font = NSFont.systemFont(ofSize: 13)
            lbl.textColor = .secondaryLabelColor
            eStack.addArrangedSubview(lbl)
            let emptyCard = makeGlassCardBox(highlighted: false, innerStack: eStack)
            stack.addArrangedSubview(emptyCard)
            emptyCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        st.load()
        let items = st.sortedSources()
        if items.isEmpty {
            let eStack = NSStackView()
            eStack.edgeInsets = NSEdgeInsets(top: 24, left: 20, bottom: 24, right: 20)
            let lbl = NSTextField(labelWithString: L10n.t(
                "No apps recorded yet. Copy from Safari, Obsidian, Cursor, or any AI app and it will appear here automatically.",
                "Aucune application détectée pour l'instant. Copiez du texte depuis Safari, Obsidian ou une IA pour la voir apparaître ici."
            ))
            lbl.font = NSFont.systemFont(ofSize: 13)
            lbl.textColor = .secondaryLabelColor
            lbl.lineBreakMode = .byWordWrapping
            eStack.addArrangedSubview(lbl)
            let emptyCard = makeGlassCardBox(highlighted: false, innerStack: eStack)
            stack.addArrangedSubview(emptyCard)
            emptyCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        let groupStack = NSStackView()
        groupStack.orientation = .vertical
        groupStack.alignment = .leading
        groupStack.spacing = 0
        groupStack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        for (idx, item) in items.enumerated() {
            let appName = item.0
            let enabled = (item.1["enabled"] as? Bool) ?? true
            let count = (item.1["count"] as? Int) ?? 0

            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)

            let iconView = NSImageView()
            iconView.translatesAutoresizingMaskIntoConstraints = false
            iconView.widthAnchor.constraint(equalToConstant: 30).isActive = true
            iconView.heightAnchor.constraint(equalToConstant: 30).isActive = true
            iconView.image = findAppIcon(named: appName)
            row.addArrangedSubview(iconView)

            let txtStack = NSStackView()
            txtStack.orientation = .vertical
            txtStack.alignment = .leading
            txtStack.spacing = 2

            let nameLbl = NSTextField(labelWithString: appName)
            nameLbl.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
            let statusWord = enabled ? L10n.t("Allowed", "Autorisée") : L10n.t("Paused", "En pause")
            let countLbl = NSTextField(labelWithString: "\(statusWord) · \(count) \(L10n.t("actions captured", "actions reçues"))")
            countLbl.font = NSFont.systemFont(ofSize: 11.5)
            countLbl.textColor = .secondaryLabelColor
            txtStack.addArrangedSubview(nameLbl)
            txtStack.addArrangedSubview(countLbl)
            row.addArrangedSubview(txtStack)

            let rSpacer = NSView()
            rSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(rSpacer)

            let sw = makeActionSwitch(isOn: enabled) { [weak self] newVal in
                st.setEnabled(appName, newVal)
                self?.reloadSourcesView()
            }
            row.addArrangedSubview(sw)

            groupStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: groupStack.widthAnchor, constant: -32).isActive = true

            if idx < items.count - 1 {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                groupStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: groupStack.widthAnchor, constant: -32).isActive = true
            }
        }

        let groupCard = makeGlassCardBox(highlighted: false, innerStack: groupStack)
        stack.addArrangedSubview(groupCard)
        groupCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    }

    // MARK: Bottom Tab - AI Permissions & macOS Privacy

    private func reloadPermissionsView() {
        let stack = permissionsStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let s = CommandSettingsStore.shared.settings

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 4

        let titleLbl = NSTextField(labelWithString: L10n.t("AI Permissions", "Permissions IA"))
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        let subLbl = NSTextField(labelWithString: L10n.t(
            "Choose whether each AI action runs silently, sends a macOS notification, asks once per batch, or stays blocked.",
            "Choisissez si chaque action IA s'exécute directement, notifie, demande 1 fois par lot ou reste bloquée."
        ))
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(spacer)

        let fluidBtn = makeActionButton(L10n.t("Fluid (Notify)", "Fluide (Notifier)"), controlSize: .small) { [weak self] in
            CommandSettingsStore.shared.applyPermissionPreset("fluid")
            self?.reloadPermissionsView()
        }
        let balancedBtn = makeActionButton(L10n.t("Balanced", "Équilibré"), controlSize: .small) { [weak self] in
            CommandSettingsStore.shared.applyPermissionPreset("balanced")
            self?.reloadPermissionsView()
        }
        let strictBtn = makeActionButton(L10n.t("Ask All", "Tout demander"), controlSize: .small) { [weak self] in
            CommandSettingsStore.shared.applyPermissionPreset("strict")
            self?.reloadPermissionsView()
        }
        headerRow.addArrangedSubview(fluidBtn)
        headerRow.addArrangedSubview(balancedBtn)
        headerRow.addArrangedSubview(strictBtn)

        stack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Behavior card
        let behStack = NSStackView()
        behStack.orientation = .vertical
        behStack.alignment = .leading
        behStack.spacing = 0
        behStack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        func makePermToggleRow(title: String, subtitle: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) -> NSStackView {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)
            let txt = NSStackView()
            txt.orientation = .vertical
            txt.alignment = .leading
            txt.spacing = 2
            let t = NSTextField(labelWithString: title)
            t.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
            let sub = NSTextField(labelWithString: subtitle)
            sub.font = NSFont.systemFont(ofSize: 11.5)
            sub.textColor = .secondaryLabelColor
            txt.addArrangedSubview(t)
            txt.addArrangedSubview(sub)
            row.addArrangedSubview(txt)
            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)
            row.addArrangedSubview(makeActionSwitch(isOn: isOn, onToggle: onToggle))
            return row
        }

        let batchRow = makePermToggleRow(
            title: L10n.t("Batch Approval (Stop Repeated Popups)", "Approbation par lot"),
            subtitle: L10n.t("Adds 'Allow All (N)' (⌘Return) so 5 calendar deletes ask once instead of 5 times.", "Permet d'autoriser tout un lot avec ⌘Entrée."),
            isOn: s.batchConfirmEnabled
        ) { newVal in
            CommandSettingsStore.shared.update { $0.batchConfirmEnabled = newVal }
        }
        let notifyRow = makePermToggleRow(
            title: L10n.t("Notification Banners", "Bannières de notification"),
            subtitle: L10n.t("Show a non-blocking macOS banner when Notify/Auto actions run.", "Affiche une notification macOS sans bloquer l'écran."),
            isOn: s.notifyOnAutoActions
        ) { newVal in
            CommandSettingsStore.shared.update { $0.notifyOnAutoActions = newVal }
        }
        behStack.addArrangedSubview(batchRow)
        batchRow.widthAnchor.constraint(equalTo: behStack.widthAnchor, constant: -32).isActive = true
        let bSep = NSBox(); bSep.boxType = .separator; bSep.translatesAutoresizingMaskIntoConstraints = false
        behStack.addArrangedSubview(bSep)
        bSep.widthAnchor.constraint(equalTo: behStack.widthAnchor, constant: -32).isActive = true
        behStack.addArrangedSubview(notifyRow)
        notifyRow.widthAnchor.constraint(equalTo: behStack.widthAnchor, constant: -32).isActive = true

        let behCard = makeGlassCardBox(highlighted: false, innerStack: behStack)
        stack.addArrangedSubview(behCard)
        behCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // AI Categories Card
        let catHeader = NSTextField(labelWithString: L10n.t("AI Action Permissions", "Permissions des actions IA"))
        catHeader.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        catHeader.textColor = .secondaryLabelColor
        stack.addArrangedSubview(catHeader)

        let catStack = NSStackView()
        catStack.orientation = .vertical
        catStack.alignment = .leading
        catStack.spacing = 0
        catStack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        let modes: [AIPermissionMode] = [.allow, .notify, .ask, .block]
        let allCats = AIPermissionCategory.allCases
        for (idx, cat) in allCats.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 9, left: 4, bottom: 9, right: 4)

            let iconView = NSImageView()
            iconView.translatesAutoresizingMaskIntoConstraints = false
            iconView.widthAnchor.constraint(equalToConstant: 20).isActive = true
            iconView.heightAnchor.constraint(equalToConstant: 20).isActive = true
            iconView.image = makeSymbol(cat.symbolName, pointSize: 14, weight: .medium, color: .controlAccentColor)
            row.addArrangedSubview(iconView)

            let txt = NSStackView()
            txt.orientation = .vertical
            txt.alignment = .leading
            txt.spacing = 1
            let t = NSTextField(labelWithString: cat.displayTitle)
            t.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            let sub = NSTextField(labelWithString: cat.subtitle)
            sub.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
            sub.textColor = .secondaryLabelColor
            txt.addArrangedSubview(t)
            txt.addArrangedSubview(sub)
            row.addArrangedSubview(txt)

            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)

            let seg = ActionSegmentedControl(
                labels: modes.map { $0.displayTitle },
                trackingMode: .selectOne,
                target: nil,
                action: nil
            )
            seg.target = seg
            seg.action = #selector(ActionSegmentedControl.triggerSegment)
            seg.segmentStyle = .rounded
            seg.controlSize = .small
            let curMode = CommandSettingsStore.shared.permissionMode(for: cat)
            seg.selectedSegment = modes.firstIndex(of: curMode) ?? 2
            seg.onSegmentChanged = { segIdx in
                guard segIdx >= 0 && segIdx < modes.count else { return }
                CommandSettingsStore.shared.setPermissionMode(modes[segIdx], for: cat)
            }
            row.addArrangedSubview(seg)

            catStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: catStack.widthAnchor, constant: -32).isActive = true

            if idx < allCats.count {
                let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
                catStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: catStack.widthAnchor, constant: -32).isActive = true
            }
        }

        // Shell & Terminal Row synced with CommandSecurityMode
        let shellRow = NSStackView()
        shellRow.orientation = .horizontal
        shellRow.spacing = 12
        shellRow.alignment = .centerY
        shellRow.edgeInsets = NSEdgeInsets(top: 9, left: 4, bottom: 9, right: 4)
        let shellIcon = NSImageView()
        shellIcon.translatesAutoresizingMaskIntoConstraints = false
        shellIcon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        shellIcon.heightAnchor.constraint(equalToConstant: 20).isActive = true
        shellIcon.image = makeSymbol("terminal.fill", pointSize: 14, weight: .medium, color: .controlAccentColor)
        shellRow.addArrangedSubview(shellIcon)
        let shellTxt = NSStackView()
        shellTxt.orientation = .vertical
        shellTxt.alignment = .leading
        shellTxt.spacing = 1
        let stLbl = NSTextField(labelWithString: L10n.t("Shell & Terminal", "Shell et Terminal"))
        stLbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let stSub = NSTextField(labelWithString: "@@command · @@terminal (trusted prefixes in Settings)")
        stSub.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        stSub.textColor = .secondaryLabelColor
        shellTxt.addArrangedSubview(stLbl)
        shellTxt.addArrangedSubview(stSub)
        shellRow.addArrangedSubview(shellTxt)
        let shSp = NSView(); shSp.setContentHuggingPriority(.init(1), for: .horizontal)
        shellRow.addArrangedSubview(shSp)

        let shModes: [CommandSecurityMode] = [.auto, .allowlist, .prompt]
        let shSeg = ActionSegmentedControl(
            labels: [L10n.t("Auto", "Auto"), L10n.t("Allowlist", "Liste"), L10n.t("Ask", "Demander")],
            trackingMode: .selectOne,
            target: nil,
            action: nil
        )
        shSeg.target = shSeg
        shSeg.action = #selector(ActionSegmentedControl.triggerSegment)
        shSeg.segmentStyle = .rounded
        shSeg.controlSize = .small
        shSeg.selectedSegment = shModes.firstIndex(of: s.commandSecurityMode) ?? 2
        shSeg.onSegmentChanged = { idx in
            guard idx >= 0 && idx < shModes.count else { return }
            CommandSettingsStore.shared.update { $0.commandSecurityMode = shModes[idx] }
        }
        shellRow.addArrangedSubview(shSeg)
        catStack.addArrangedSubview(shellRow)
        shellRow.widthAnchor.constraint(equalTo: catStack.widthAnchor, constant: -32).isActive = true

        let catCard = makeGlassCardBox(highlighted: false, innerStack: catStack)
        stack.addArrangedSubview(catCard)
        catCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // macOS System Privacy Card
        let sysHeader = NSTextField(labelWithString: L10n.t("macOS System Privacy", "Confidentialité macOS"))
        sysHeader.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        sysHeader.textColor = .secondaryLabelColor
        stack.addArrangedSubview(sysHeader)

        let sysStack = NSStackView()
        sysStack.orientation = .vertical
        sysStack.alignment = .leading
        sysStack.spacing = 0
        sysStack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        let privacyRows = SystemPrivacyStatus.snapshot()
        for (idx, p) in privacyRows.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 9, left: 4, bottom: 9, right: 4)

            let ic = NSImageView()
            ic.translatesAutoresizingMaskIntoConstraints = false
            ic.widthAnchor.constraint(equalToConstant: 20).isActive = true
            ic.heightAnchor.constraint(equalToConstant: 20).isActive = true
            ic.image = makeSymbol(p.symbol, pointSize: 14, weight: .medium, color: p.granted ? .systemGreen : .systemOrange)
            row.addArrangedSubview(ic)

            let txt = NSStackView()
            txt.orientation = .vertical
            txt.alignment = .leading
            txt.spacing = 1
            let t = NSTextField(labelWithString: p.title)
            t.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            let sub = NSTextField(labelWithString: p.subtitle)
            sub.font = NSFont.systemFont(ofSize: 11)
            sub.textColor = .secondaryLabelColor
            txt.addArrangedSubview(t)
            txt.addArrangedSubview(sub)
            row.addArrangedSubview(txt)

            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)

            let statusLbl = NSTextField(labelWithString: p.granted ? L10n.t("Granted", "Autorisé") : L10n.t("Needs Access", "À autoriser"))
            statusLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
            statusLbl.textColor = p.granted ? .systemGreen : .systemOrange
            row.addArrangedSubview(statusLbl)

            let openBtn = makeActionButton(L10n.t("Open Settings", "Ouvrir"), controlSize: .small) {
                if let url = URL(string: p.settingsURL) {
                    NSWorkspace.shared.open(url)
                }
            }
            row.addArrangedSubview(openBtn)

            sysStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: sysStack.widthAnchor, constant: -32).isActive = true

            if idx < privacyRows.count - 1 {
                let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
                sysStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: sysStack.widthAnchor, constant: -32).isActive = true
            }
        }

        let sysCard = makeGlassCardBox(highlighted: false, innerStack: sysStack)
        stack.addArrangedSubview(sysCard)
        sysCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    }

    // MARK: Tab 4 - Friendly Apple Settings

    private func reloadSettingsView() {
        let stack = settingsStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let titleLbl = NSTextField(labelWithString: L10n.t("Settings", "Réglages"))
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        let subLbl = NSTextField(labelWithString: L10n.t(
            "Simple controls to keep your Mac safe and tailored to how you work.",
            "Des réglages simples pour garder votre Mac sûr et adapté à votre façon de travailler."
        ))
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        stack.addArrangedSubview(titleLbl)
        stack.addArrangedSubview(subLbl)

        func makeSettingRow(title: String, subtitle: String, control: NSView) -> NSStackView {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)

            let txt = NSStackView()
            txt.orientation = .vertical
            txt.alignment = .leading
            txt.spacing = 2
            let t = NSTextField(labelWithString: title)
            t.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
            let s = NSTextField(labelWithString: subtitle)
            s.font = NSFont.systemFont(ofSize: 11.5)
            s.textColor = .secondaryLabelColor
            txt.addArrangedSubview(t)
            txt.addArrangedSubview(s)
            row.addArrangedSubview(txt)

            let sp = NSView()
            sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)
            row.addArrangedSubview(control)
            return row
        }

        let s = CommandSettingsStore.shared.settings

        // Group 0: Appearance & Language
        let g0Title = NSTextField(labelWithString: L10n.t("Appearance & Language", "Apparence et langue"))
        g0Title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        g0Title.textColor = .secondaryLabelColor
        stack.addArrangedSubview(g0Title)

        let c0Stack = NSStackView()
        c0Stack.orientation = .vertical
        c0Stack.alignment = .leading
        c0Stack.spacing = 0
        c0Stack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        let themeChoices: [AppTheme] = [.light, .dark, .system]
        let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for t in themeChoices { themePopup.addItem(withTitle: t.displayTitle) }
        if let idx = themeChoices.firstIndex(of: s.theme) { themePopup.selectItem(at: idx) }
        themePopup.target = self
        themePopup.action = #selector(onSettingsThemePopup(_:))

        let tr = makeSettingRow(
            title: L10n.t("Theme", "Thème"),
            subtitle: L10n.t(
                "Clean Apple Light style by default, or switch to Dark / macOS Automatic.",
                "Style Apple clair par défaut, ou passez en sombre / automatique."
            ),
            control: themePopup
        )
        c0Stack.addArrangedSubview(tr)
        tr.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let sep0 = NSBox(); sep0.boxType = .separator; sep0.translatesAutoresizingMaskIntoConstraints = false
        c0Stack.addArrangedSubview(sep0)
        sep0.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let langChoices: [AppLanguage] = [.auto, .english, .french]
        let langPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for l in langChoices { langPopup.addItem(withTitle: l.displayTitle) }
        if let idx = langChoices.firstIndex(of: s.language) { langPopup.selectItem(at: idx) }
        langPopup.target = self
        langPopup.action = #selector(onSettingsLanguagePopup(_:))

        let lr = makeSettingRow(
            title: L10n.t("App Language", "Langue de l'interface"),
            subtitle: L10n.t(
                "AI instructions work in both English and French at all times.",
                "Les instructions IA fonctionnent en français et en anglais à tout moment."
            ),
            control: langPopup
        )
        c0Stack.addArrangedSubview(lr)
        lr.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let sepCLI = NSBox(); sepCLI.boxType = .separator; sepCLI.translatesAutoresizingMaskIntoConstraints = false
        c0Stack.addArrangedSubview(sepCLI)
        sepCLI.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let cliControls = NSStackView()
        cliControls.orientation = .horizontal
        cliControls.spacing = 6
        let existingCLI = CLIShellInstaller.installedCLIPath()
        let cliBtnTitle = existingCLI == nil
            ? L10n.t("Install 'clipdump' in PATH", "Installer 'clipdump' dans PATH")
            : L10n.t("Reinstall 'clipdump'", "Réinstaller 'clipdump'")
        let cliInstallBtn = makeActionButton(cliBtnTitle, symbol: "terminal", controlSize: .small) { [weak self] in
            self?.controller?.installCLICommand()
        }
        cliControls.addArrangedSubview(cliInstallBtn)
        if existingCLI != nil {
            let cliRemoveBtn = makeActionButton(L10n.t("Uninstall", "Désinstaller"), symbol: "trash", controlSize: .small) { [weak self] in
                self?.controller?.uninstallCLICommand()
            }
            cliControls.addArrangedSubview(cliRemoveBtn)
        }
        let cliSubtitle = existingCLI.map {
            L10n.t("Installed at \($0) · Run `clipdump` from any Terminal.", "Installé dans \($0) · Exécutez `clipdump` dans le Terminal.")
        } ?? L10n.t(
            "Install the `clipdump` shell command in PATH (just like VS Code).",
            "Installe la commande Terminal `clipdump` dans votre PATH (comme VS Code)."
        )
        let cliRow = makeSettingRow(
            title: L10n.t("Terminal Command (clipdump)", "Commande Terminal (clipdump)"),
            subtitle: cliSubtitle,
            control: cliControls
        )
        c0Stack.addArrangedSubview(cliRow)
        cliRow.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let card0 = makeGlassCardBox(highlighted: false, innerStack: c0Stack)
        stack.addArrangedSubview(card0)
        card0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Group 0B: API Secrets Vault (macOS Keychain)
        let gSecretsTitle = NSTextField(labelWithString: L10n.t("API Secrets (Keychain Vault)", "Secrets API (Trousseau macOS)"))
        gSecretsTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        gSecretsTitle.textColor = .secondaryLabelColor
        stack.addArrangedSubview(gSecretsTitle)

        let secStack = NSStackView()
        secStack.orientation = .vertical
        secStack.alignment = .leading
        secStack.spacing = 8
        secStack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

        let secInfo = NSTextField(labelWithString: L10n.t(
            "Use {{secret:NAME}} in @@api / @@ws commands. Raw values stay in Keychain and are scrubbed from AI responses.",
            "Utilisez {{secret:NAME}} dans @@api / @@ws. Les valeurs restent dans le Trousseau et sont masquées des réponses."
        ))
        secInfo.font = NSFont.systemFont(ofSize: 11.5)
        secInfo.textColor = .secondaryLabelColor
        secInfo.lineBreakMode = .byWordWrapping
        secStack.addArrangedSubview(secInfo)
        secInfo.widthAnchor.constraint(equalTo: secStack.widthAnchor, constant: -32).isActive = true

        let secAddRow = NSStackView()
        secAddRow.orientation = .horizontal
        secAddRow.spacing = 8
        let sNameField = NSTextField()
        sNameField.placeholderString = "TEST_JWT"
        sNameField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        sNameField.widthAnchor.constraint(equalToConstant: 150).isActive = true
        apiSecretNameFieldRef = sNameField
        let sValField = NSSecureTextField()
        sValField.placeholderString = L10n.t("Secret / token value…", "Valeur du secret / jeton…")
        sValField.setContentHuggingPriority(.init(1), for: .horizontal)
        apiSecretValueFieldRef = sValField
        let sSaveBtn = makeActionButton(L10n.t("Save", "Enregistrer"), symbol: "key.fill", controlSize: .small) { [weak self] in
            guard let self = self else { return }
            let n = APISecretVault.sanitizeName(self.apiSecretNameFieldRef?.stringValue ?? "")
            let v = self.apiSecretValueFieldRef?.stringValue ?? ""
            guard !n.isEmpty, !v.isEmpty else { return }
            try? APISecretVault.set(name: n, value: v)
            self.apiSecretNameFieldRef?.stringValue = ""
            self.apiSecretValueFieldRef?.stringValue = ""
            self.invalidateTabs([.settings])
        }
        secAddRow.addArrangedSubview(sNameField)
        secAddRow.addArrangedSubview(sValField)
        secAddRow.addArrangedSubview(sSaveBtn)
        secStack.addArrangedSubview(secAddRow)
        secAddRow.widthAnchor.constraint(equalTo: secStack.widthAnchor, constant: -32).isActive = true

        let secretNames = APISecretVault.listNames()
        for keyName in secretNames {
            let kRow = NSStackView()
            kRow.orientation = .horizontal
            kRow.alignment = .centerY
            kRow.spacing = 8
            let kLbl = NSTextField(labelWithString: "\(keyName)  ·  {{secret:\(keyName)}}")
            kLbl.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            let kSp = NSView(); kSp.setContentHuggingPriority(.init(1), for: .horizontal)
            let cpBtn = makeActionButton(L10n.t("Copy Tag", "Copier"), symbol: "doc.on.clipboard", controlSize: .small) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("{{secret:\(keyName)}}", forType: .string)
            }
            let delBtn = makeActionButton(L10n.t("Remove", "Retirer"), symbol: "trash", controlSize: .small) { [weak self] in
                APISecretVault.delete(name: keyName)
                self?.invalidateTabs([.settings])
            }
            kRow.addArrangedSubview(kLbl)
            kRow.addArrangedSubview(kSp)
            kRow.addArrangedSubview(cpBtn)
            kRow.addArrangedSubview(delBtn)
            secStack.addArrangedSubview(kRow)
            kRow.widthAnchor.constraint(equalTo: secStack.widthAnchor, constant: -32).isActive = true
        }

        let cardSecrets = makeGlassCardBox(highlighted: false, innerStack: secStack)
        stack.addArrangedSubview(cardSecrets)
        cardSecrets.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Group 1: Clipboard & Safety
        let g1Title = NSTextField(labelWithString: L10n.t("Clipboard & Safety", "Presse-papiers et sécurité"))
        g1Title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        g1Title.textColor = .secondaryLabelColor
        stack.addArrangedSubview(g1Title)

        let c1Stack = NSStackView()
        c1Stack.orientation = .vertical
        c1Stack.alignment = .leading
        c1Stack.spacing = 0
        c1Stack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        let watchSw = makeActionSwitch(isOn: controller?.active ?? true) { [weak self] _ in
            self?.controller?.toggleActive()
        }
        let r1 = makeSettingRow(
            title: L10n.t("Watch Clipboard Automatically", "Surveiller le presse-papiers automatiquement"),
            subtitle: L10n.t("Detects actions whenever you copy text from an AI.", "Détecte les instructions dès que vous copiez depuis une IA."),
            control: watchSw
        )
        c1Stack.addArrangedSubview(r1)
        r1.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let sepArrive = NSBox(); sepArrive.boxType = .separator; sepArrive.translatesAutoresizingMaskIntoConstraints = false
        c1Stack.addArrangedSubview(sepArrive)
        sepArrive.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let actionColorPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for choice in ActionColorChoice.allCases {
            actionColorPopup.addItem(withTitle: choice.displayTitle)
        }
        if let idx = ActionColorChoice.allCases.firstIndex(of: s.actionColor) {
            actionColorPopup.selectItem(at: idx)
        }
        actionColorPopup.target = self
        actionColorPopup.action = #selector(onSettingsActionColorPopup(_:))

        let rActionCol = makeSettingRow(
            title: L10n.t("Action State Color", "Couleur d'exécution"),
            subtitle: L10n.t(
                "Color shown on the tray icon and bot while running commands and saving files.",
                "Couleur affichée sur l'icône et le bot lors de l'exécution d'actions."
            ),
            control: actionColorPopup
        )
        c1Stack.addArrangedSubview(rActionCol)
        rActionCol.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let sep1 = NSBox(); sep1.boxType = .separator; sep1.translatesAutoresizingMaskIntoConstraints = false
        c1Stack.addArrangedSubview(sep1)
        sep1.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let drySw = makeActionSwitch(isOn: controller?.dryRun ?? false) { [weak self] _ in
            self?.controller?.toggleDryRun()
        }
        let r2 = makeSettingRow(
            title: L10n.t("Safe Preview Mode (Dry-Run)", "Mode aperçu sécurisé"),
            subtitle: L10n.t("Test what AI actions would do without changing any files.", "Teste les actions sans modifier vos fichiers sur le disque."),
            control: drySw
        )
        c1Stack.addArrangedSubview(r2)
        r2.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let sepSound = NSBox(); sepSound.boxType = .separator; sepSound.translatesAutoresizingMaskIntoConstraints = false
        c1Stack.addArrangedSubview(sepSound)
        sepSound.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let soundSw = makeActionSwitch(isOn: s.soundEnabled) { nextSound in
            CommandSettingsStore.shared.update(notify: false) { $0.soundEnabled = nextSound }
        }
        let rSound = makeSettingRow(
            title: L10n.t("Sound Effects", "Effets sonores"),
            subtitle: L10n.t("Play a subtle Apple chime when an action saves, copies, or fails.", "Joue un son discret lorsqu'une action réussit, copie ou échoue."),
            control: soundSw
        )
        c1Stack.addArrangedSubview(rSound)
        rSound.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let sep2 = NSBox(); sep2.boxType = .separator; sep2.translatesAutoresizingMaskIntoConstraints = false
        c1Stack.addArrangedSubview(sep2)
        sep2.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let shareFilesBtn = makeActionButton(L10n.t("Share Files…", "Partager…"), symbol: "doc.on.clipboard") { [weak self] in
            self?.controller?.onDumpSrc()
        }
        let r3 = makeSettingRow(
            title: L10n.t("Share Files with AI (⌘⇧D)", "Partager des fichiers (⌘⇧D)"),
            subtitle: L10n.t("Pick workspace files to copy for your AI, or press ⌘⇧D anywhere.", "Sélectionnez des fichiers à copier pour l'IA, ou utilisez ⌘⇧D."),
            control: shareFilesBtn
        )
        c1Stack.addArrangedSubview(r3)
        r3.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let card1 = makeGlassCardBox(highlighted: false, innerStack: c1Stack)
        stack.addArrangedSubview(card1)
        card1.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Group 2: Per-Project Settings
        let allWorkspaces = WorkspaceStore.shared.workspaces
        let targetWS = allWorkspaces.first(where: { $0.id == settingsTargetWorkspaceId }) ?? WorkspaceStore.shared.activeWorkspace
        if let tws = targetWS {
            settingsTargetWorkspaceId = tws.id
        }

        let projHdrRow = NSStackView()
        projHdrRow.orientation = .horizontal
        projHdrRow.alignment = .centerY
        let g2Title = NSTextField(labelWithString: L10n.t("Per-Project Settings", "Réglages par projet"))
        g2Title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        g2Title.textColor = .secondaryLabelColor
        projHdrRow.addArrangedSubview(g2Title)

        let pHdrSpacer = NSView()
        pHdrSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        projHdrRow.addArrangedSubview(pHdrSpacer)

        if !allWorkspaces.isEmpty {
            let wsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
            for ws in allWorkspaces {
                let item = NSMenuItem(title: ws.name, action: nil, keyEquivalent: "")
                item.representedObject = ws.id
                wsPopup.menu?.addItem(item)
            }
            if let tid = settingsTargetWorkspaceId,
               let idx = allWorkspaces.firstIndex(where: { $0.id == tid }) {
                wsPopup.selectItem(at: idx)
            }
            wsPopup.target = self
            wsPopup.action = #selector(onSettingsTargetWorkspaceChanged(_:))
            projHdrRow.addArrangedSubview(wsPopup)
        }
        stack.addArrangedSubview(projHdrRow)
        projHdrRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        guard let ws = targetWS else {
            let emptyStack = NSStackView()
            emptyStack.edgeInsets = NSEdgeInsets(top: 18, left: 16, bottom: 18, right: 16)
            let lbl = NSTextField(labelWithString: L10n.t(
                "Add a folder in Projects first to configure per-project settings.",
                "Ajoutez d'abord un dossier dans Projets pour le configurer ici."
            ))
            lbl.font = NSFont.systemFont(ofSize: 12.5)
            lbl.textColor = .secondaryLabelColor
            emptyStack.addArrangedSubview(lbl)
            let emptyCard = makeGlassCardBox(highlighted: false, innerStack: emptyStack)
            stack.addArrangedSubview(emptyCard)
            emptyCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        let ps = ws.settings
        let c2Stack = NSStackView()
        c2Stack.orientation = .vertical
        c2Stack.alignment = .leading
        c2Stack.spacing = 0
        c2Stack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        // Docs Folder Name row
        let docsControl = NSStackView()
        docsControl.orientation = .horizontal
        docsControl.spacing = 6
        let docsField = NSTextField()
        docsField.stringValue = ps.docsFolderName
        docsField.placeholderString = "docs"
        docsField.widthAnchor.constraint(equalToConstant: 140).isActive = true
        docsFolderFieldRef = docsField
        let docsApplyBtn = makeActionButton(L10n.t("Save", "Appliquer"), controlSize: .small) { [weak self] in
            guard let self = self else { return }
            let raw = self.docsFolderFieldRef?.stringValue ?? "docs"
            let clean = sanitizeDocsFolder(raw)
            self.docsFolderFieldRef?.stringValue = clean
            WorkspaceStore.shared.updateSettings(for: ws.id) { $0.docsFolderName = clean }
            if ws.id == WorkspaceStore.shared.activeWorkspaceId {
                self.controller?.indexer?.docsFolderName = clean
                self.controller?.indexer?.reindexAsync()
            }
        }
        docsControl.addArrangedSubview(docsField)
        docsControl.addArrangedSubview(docsApplyBtn)
        let dr0 = makeSettingRow(
            title: L10n.t("Docs Folder Name (@@docs)", "Nom du dossier de notes (@@docs)"),
            subtitle: L10n.t(
                "Folder inside \(ws.name) used by @@docs / @@notes and #tag indexing.",
                "Dossier dans \(ws.name) utilisé par @@docs / @@notes et les #tags."
            ),
            control: docsControl
        )
        c2Stack.addArrangedSubview(dr0)
        dr0.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let pSep0 = NSBox(); pSep0.boxType = .separator; pSep0.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(pSep0)
        pSep0.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        // Plans Folder Path row (Per-project file storage + live migration)
        let plansBlock = NSStackView()
        plansBlock.orientation = .vertical
        plansBlock.alignment = .leading
        plansBlock.spacing = 8
        plansBlock.edgeInsets = NSEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)

        let plansTop = NSStackView()
        plansTop.orientation = .horizontal
        plansTop.spacing = 8
        plansTop.alignment = .centerY

        let plansTxt = NSStackView()
        plansTxt.orientation = .vertical
        plansTxt.alignment = .leading
        plansTxt.spacing = 2
        plansTxt.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let plansTitleLbl = NSTextField(labelWithString: L10n.t("Plans Folder (@@plan)", "Dossier des Plans (@@plan)"))
        plansTitleLbl.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        let plansLocText = PlanStore.shared.displayLocation(for: ws.path)
        let plansSubLbl = NSTextField(labelWithString: L10n.t(
            "Currently: \(plansLocText) · Changing moves all plans of \(ws.name) automatically.",
            "Actuel : \(plansLocText) · Changer déplace automatiquement les plans de \(ws.name)."
        ))
        plansSubLbl.font = NSFont.systemFont(ofSize: 11.5)
        plansSubLbl.textColor = .secondaryLabelColor
        plansSubLbl.lineBreakMode = .byTruncatingMiddle
        plansTxt.addArrangedSubview(plansTitleLbl)
        plansTxt.addArrangedSubview(plansSubLbl)
        plansTop.addArrangedSubview(plansTxt)

        let pSp = NSView()
        pSp.setContentHuggingPriority(.init(1), for: .horizontal)
        plansTop.addArrangedSubview(pSp)

        let choosePlansBtn = makeActionButton(L10n.t("Choose…", "Choisir…"), symbol: "folder.badge.gearshape", controlSize: .small) { [weak self] in
            self?.choosePlansDirectory(for: ws)
        }
        plansTop.addArrangedSubview(choosePlansBtn)

        if !ps.plansFolderPath.isEmpty {
            let resetPlansBtn = makeActionButton(L10n.t("App Default", "Par défaut"), controlSize: .small) { [weak self] in
                self?.migratePlansDirectory(for: ws, to: "")
            }
            plansTop.addArrangedSubview(resetPlansBtn)
        }

        let openPlansDirBtn = makeActionButton("", symbol: "arrow.up.forward.app", controlSize: .small) {
            let dir = PlanStore.shared.plansDirectory(for: ws.path)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
        openPlansDirBtn.toolTip = L10n.t("Reveal Plans Folder in Finder", "Ouvrir le dossier des Plans dans le Finder")
        plansTop.addArrangedSubview(openPlansDirBtn)

        plansBlock.addArrangedSubview(plansTop)
        plansTop.widthAnchor.constraint(equalTo: plansBlock.widthAnchor, constant: -8).isActive = true

        let plansBottom = NSStackView()
        plansBottom.orientation = .horizontal
        plansBottom.spacing = 8
        plansBottom.alignment = .centerY

        let plansField = NSTextField()
        plansField.stringValue = ps.plansFolderPath
        plansField.placeholderString = L10n.t("Empty = App Files (or enter e.g. dump, docs/plans)", "Vide = Fichiers de l'app (ou ex: dump, docs/plans)")
        plansField.setContentHuggingPriority(.init(1), for: .horizontal)
        plansFolderFieldRef = plansField
        plansBottom.addArrangedSubview(plansField)

        let movePlansBtn = makeActionButton(L10n.t("Move Plans", "Déplacer"), symbol: "arrow.right.doc.on.clipboard", controlSize: .small) { [weak self] in
            let raw = self?.plansFolderFieldRef?.stringValue ?? ""
            self?.migratePlansDirectory(for: ws, to: raw)
        }
        plansBottom.addArrangedSubview(movePlansBtn)

        plansBlock.addArrangedSubview(plansBottom)
        plansBottom.widthAnchor.constraint(equalTo: plansBlock.widthAnchor, constant: -8).isActive = true

        c2Stack.addArrangedSubview(plansBlock)
        plansBlock.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let pSepPlans = NSBox(); pSepPlans.boxType = .separator; pSepPlans.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(pSepPlans)
        pSepPlans.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let wsDrySw = makeActionSwitch(isOn: ws.dryRun) { [weak self] nextDry in
            WorkspaceStore.shared.setDryRun(for: ws.id, nextDry)
            if ws.id == WorkspaceStore.shared.activeWorkspaceId {
                self?.controller?.syncWithActiveWorkspace()
            } else {
                self?.invalidateTabs([.projects, .settings])
            }
        }
        let drDry = makeSettingRow(
            title: L10n.t("Safe Preview Mode (\(ws.name))", "Mode aperçu sécurisé (\(ws.name))"),
            subtitle: L10n.t("Preview changes without modifying files in this folder.", "Teste les actions sans modifier les fichiers de ce dossier."),
            control: wsDrySw
        )
        c2Stack.addArrangedSubview(drDry)
        drDry.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let pSep1 = NSBox(); pSep1.boxType = .separator; pSep1.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(pSep1)
        pSep1.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let cpModes: [GitCheckpointMode] = [.turn, .manual, .off]
        let cpPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for m in cpModes { cpPopup.addItem(withTitle: m.displayTitle) }
        if let idx = cpModes.firstIndex(of: ps.gitCheckpointMode) { cpPopup.selectItem(at: idx) }
        cpPopup.target = self
        cpPopup.action = #selector(onSettingsGitCheckpointPopup(_:))
        let srGit = makeSettingRow(
            title: L10n.t("Git Turn Checkpoints", "Points de sauvegarde Git"),
            subtitle: L10n.t("Automatically commits mutated files after successful AI response turns.", "Enregistre automatiquement un commit propre par réponse IA réussie."),
            control: cpPopup
        )
        c2Stack.addArrangedSubview(srGit)
        srGit.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let pSepGit = NSBox(); pSepGit.boxType = .separator; pSepGit.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(pSepGit)
        pSepGit.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let secModes: [CommandSecurityMode] = [.prompt, .allowlist, .auto]
        let secPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for m in secModes { secPopup.addItem(withTitle: m.displayTitle) }
        if let idx = secModes.firstIndex(of: ps.commandSecurityMode) { secPopup.selectItem(at: idx) }
        secPopup.target = self
        secPopup.action = #selector(onSettingsSecurityPopup(_:))
        let sr1 = makeSettingRow(
            title: L10n.t("Command Permission Level", "Autorisation des commandes"),
            subtitle: L10n.t("Recommended: keep 'Ask me every time' enabled for safety.", "Recommandé : gardez « Toujours me demander » activé."),
            control: secPopup
        )
        c2Stack.addArrangedSubview(sr1)
        sr1.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let sSep1 = NSBox(); sSep1.boxType = .separator; sSep1.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(sSep1)
        sSep1.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let copyModes: [CommandCopyMode] = [.standalone, .explicit, .always]
        let copyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for c in copyModes { copyPopup.addItem(withTitle: c.displayTitle) }
        if let idx = copyModes.firstIndex(of: ps.commandCopyMode) { copyPopup.selectItem(at: idx) }
        copyPopup.target = self
        copyPopup.action = #selector(onSettingsCopyPopup(_:))
        let sr2 = makeSettingRow(
            title: L10n.t("Share Command Output Back to AI", "Copier la sortie vers l'IA"),
            subtitle: L10n.t("Keeps normal multi-step edits uninterrupted.", "Préserve votre presse-papiers pendant les modifications multiples."),
            control: copyPopup
        )
        c2Stack.addArrangedSubview(sr2)
        sr2.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let sSep2 = NSBox(); sSep2.boxType = .separator; sSep2.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(sSep2)
        sSep2.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let termChoices: [TerminalAppChoice] = [.auto, .terminal, .ghostty, .iterm, .warp]
        let termPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for t in termChoices { termPopup.addItem(withTitle: t.displayTitle) }
        if let idx = termChoices.firstIndex(of: ps.terminalApp) { termPopup.selectItem(at: idx) }
        termPopup.target = self
        termPopup.action = #selector(onSettingsTerminalPopup(_:))
        let sr3 = makeSettingRow(
            title: L10n.t("Preferred Terminal App", "Application Terminal"),
            subtitle: L10n.t("App opened when AI sends a visible terminal task.", "Application ouverte lors d'une commande visible."),
            control: termPopup
        )
        c2Stack.addArrangedSubview(sr3)
        sr3.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let sSep3 = NSBox(); sSep3.boxType = .separator; sSep3.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(sSep3)
        sSep3.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let timeouts: [Double] = [15, 30, 60, 120]
        let timePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for sec in timeouts { timePopup.addItem(withTitle: "\(Int(sec)) \(L10n.t("seconds", "secondes"))") }
        if let idx = timeouts.firstIndex(of: ps.commandTimeoutSeconds) { timePopup.selectItem(at: idx) }
        timePopup.target = self
        timePopup.action = #selector(onSettingsTimeoutPopup(_:))
        let sr4 = makeSettingRow(
            title: L10n.t("Time Limit", "Délai maximal"),
            subtitle: L10n.t("Stops frozen background tasks automatically.", "Arrête automatiquement une tâche bloquée."),
            control: timePopup
        )
        c2Stack.addArrangedSubview(sr4)
        sr4.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let card2 = makeGlassCardBox(highlighted: false, innerStack: c2Stack)
        stack.addArrangedSubview(card2)
        card2.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Group 3: Per-Project Trusted Command Prefixes
        let g3Title = NSTextField(labelWithString: L10n.t(
            "Trusted Commands for \(ws.name)",
            "Commandes autorisées pour \(ws.name)"
        ))
        g3Title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        g3Title.textColor = .secondaryLabelColor
        stack.addArrangedSubview(g3Title)

        let c3Stack = NSStackView()
        c3Stack.orientation = .vertical
        c3Stack.alignment = .leading
        c3Stack.spacing = 10
        c3Stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)

        let addRow = NSStackView()
        addRow.orientation = .horizontal
        addRow.spacing = 8
        let field = NSTextField()
        field.placeholderString = L10n.t("Add trusted command (e.g. swift test, npm test)…", "Ajouter une commande de confiance…")
        field.setContentHuggingPriority(.init(1), for: .horizontal)
        prefixFieldRef = field
        addRow.addArrangedSubview(field)

        let addBtn = makeActionButton(L10n.t("Add", "Ajouter"), symbol: "plus", controlSize: .small) { [weak self] in
            let text = self?.prefixFieldRef?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            WorkspaceStore.shared.updateSettings(for: ws.id) { p in
                if !p.allowedCommandPrefixes.contains(text) {
                    p.allowedCommandPrefixes.append(text)
                    p.allowedCommandPrefixes.sort { $0.lowercased() < $1.lowercased() }
                }
            }
            self?.prefixFieldRef?.stringValue = ""
        }
        addRow.addArrangedSubview(addBtn)
        c3Stack.addArrangedSubview(addRow)
        addRow.widthAnchor.constraint(equalTo: c3Stack.widthAnchor, constant: -32).isActive = true

        if ps.allowedCommandPrefixes.isEmpty {
            let emptyLbl = NSTextField(labelWithString: L10n.t(
                "No trusted commands saved for \(ws.name). Click 'Always Allow' when prompted to save here.",
                "Aucune commande enregistrée pour \(ws.name). Cliquez sur « Toujours autoriser » lors d'une confirmation."
            ))
            emptyLbl.font = NSFont.systemFont(ofSize: 12)
            emptyLbl.textColor = .secondaryLabelColor
            emptyLbl.lineBreakMode = .byWordWrapping
            c3Stack.addArrangedSubview(emptyLbl)
        } else {
            for (idx, prefix) in ps.allowedCommandPrefixes.enumerated() {
                let pRow = NSStackView()
                pRow.orientation = .horizontal
                pRow.alignment = .centerY
                let pLbl = NSTextField(labelWithString: prefix)
                pLbl.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
                let pSpacer = NSView()
                pSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
                let rmBtn = makeActionButton(L10n.t("Remove", "Retirer"), symbol: "trash", controlSize: .small) {
                    WorkspaceStore.shared.removeAllowedPrefix(at: idx, for: ws.id)
                }
                pRow.addArrangedSubview(pLbl)
                pRow.addArrangedSubview(pSpacer)
                pRow.addArrangedSubview(rmBtn)
                c3Stack.addArrangedSubview(pRow)
                pRow.widthAnchor.constraint(equalTo: c3Stack.widthAnchor, constant: -32).isActive = true
            }
        }

        let card3 = makeGlassCardBox(highlighted: false, innerStack: c3Stack)
        stack.addArrangedSubview(card3)
        card3.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    }

    // MARK: Actions & Notifications

    @objc private func onEventsChanged() {
        invalidateTabs([.dashboard, .activity])
    }

    @objc private func onDashboardDataChanged() {
        syncSidebarHeader()
        invalidateTabs([.dashboard])
    }

    @objc private func onWorkspacesChanged() {
        settingsTargetWorkspaceId = WorkspaceStore.shared.activeWorkspaceId
        invalidateTabs([.dashboard, .projects, .activity, .git, .sources, .settings])
    }

    @objc private func onStateChanged(_ note: Notification) {
        syncSidebarHeader()
        if let state = controller?.blobState {
            dashboardPageController?.updateState(state)
        }
    }

    @objc private func onSettingsChanged() {
        applyAppTheme()
        applyContentHostBackground()
        invalidateTabs([.dashboard, .projects, .activity, .git, .skills, .sources, .settings])
        controller?.rebuildMenu()
        controller?.setupMainMenu()
    }

    @objc private func onSkillsChanged() {
        invalidateTabs([.dashboard, .skills])
    }

    @objc private func onProjectsLayoutChanged(_ sender: NSSegmentedControl) {
        let gallery = (sender.selectedSegment == 0)
        CommandSettingsStore.shared.update(notify: false) { $0.projectsGalleryMode = gallery }
        DispatchQueue.main.async { [weak self] in
            self?.invalidateTabs([.projects])
        }
    }



    @objc private func onActivityFilterChanged() {
        applyActivityFilter()
    }

    @objc private func onSettingsActionColorPopup(_ sender: NSPopUpButton) {
        let choices = ActionColorChoice.allCases
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < choices.count else { return }
        CommandSettingsStore.shared.update { $0.actionColor = choices[idx] }
        TrayIconCache.shared.clear()
        controller?.rebuildMenu()
        controller?.syncStateAppearance()
    }

    @objc private func onSettingsThemePopup(_ sender: NSPopUpButton) {
        let choices: [AppTheme] = [.light, .dark, .system]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < choices.count else { return }
        CommandSettingsStore.shared.update { $0.theme = choices[idx] }
    }

    @objc private func onSettingsLanguagePopup(_ sender: NSPopUpButton) {
        let choices: [AppLanguage] = [.auto, .english, .french]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < choices.count else { return }
        CommandSettingsStore.shared.update { $0.language = choices[idx] }
    }

    private func choosePlansDirectory(for ws: ProjectWorkspace) {
        let panel = NSOpenPanel()
        panel.title = L10n.t("Select Plans Folder for \(ws.name)", "Choisir le dossier des Plans pour \(ws.name)")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = ws.url

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let pickedURL = panel.url {
            let pickedStd = pickedURL.standardizedFileURL.path
            let wsStd = ws.url.standardizedFileURL.path
            let settingValue: String
            if pickedStd.hasPrefix(wsStd + "/") {
                settingValue = String(pickedStd.dropFirst(wsStd.count + 1))
            } else {
                settingValue = abbreviateHomePath(pickedStd)
            }
            migratePlansDirectory(for: ws, to: settingValue)
        }
    }

    private func migratePlansDirectory(for ws: ProjectWorkspace, to newSetting: String) {
        let res = PlanStore.shared.migratePlansDirectory(for: ws.id, to: newSetting)
        if !res.ok {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.t("Couldn't Move Plans", "Impossible de déplacer les plans")
            alert.informativeText = res.error ?? L10n.t("Unknown error.", "Erreur inconnue.")
            alert.runModal()
            return
        }
        if ws.id == WorkspaceStore.shared.activeWorkspaceId {
            controller?.indexer?.reindexAsync()
        }
        invalidateTabs([.dashboard, .settings])
    }

    @objc private func onSettingsTargetWorkspaceChanged(_ sender: NSPopUpButton) {
        guard let id = sender.selectedItem?.representedObject as? String else { return }
        settingsTargetWorkspaceId = id
        invalidateTabs([.settings])
    }

    @objc private func onSettingsGitCheckpointPopup(_ sender: NSPopUpButton) {
        let modes: [GitCheckpointMode] = [.turn, .manual, .off]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < modes.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.gitCheckpointMode = modes[idx] }
    }

    @objc private func onSettingsSecurityPopup(_ sender: NSPopUpButton) {
        let modes: [CommandSecurityMode] = [.prompt, .allowlist, .auto]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < modes.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.commandSecurityMode = modes[idx] }
    }

    @objc private func onSettingsCopyPopup(_ sender: NSPopUpButton) {
        let modes: [CommandCopyMode] = [.standalone, .explicit, .always]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < modes.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.commandCopyMode = modes[idx] }
    }

    @objc private func onSettingsTerminalPopup(_ sender: NSPopUpButton) {
        let choices: [TerminalAppChoice] = [.auto, .terminal, .ghostty, .iterm, .warp]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < choices.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.terminalApp = choices[idx] }
    }

    @objc private func onSettingsTimeoutPopup(_ sender: NSPopUpButton) {
        let timeouts: [Double] = [15, 30, 60, 120]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < timeouts.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.commandTimeoutSeconds = timeouts[idx] }
    }

    func controlTextDidChange(_ obj: Notification) {
        if activeTab == .activity {
            applyActivityFilter()
        }
    }

}

// MARK: - 14. Menu Bar Controller (Smooth Gemini Color Easing + Multi-Project)

final class MenuBarController: NSObject, NSApplicationDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var root: URL?
    var dryRun: Bool = false
    var active: Bool = true
    var store: ClipboardSourceStore?
    var indexer: ProjectIndexer?

    var lastChangeCount: Int = -1
    var lastHash: String = ""
    var timer: Timer?

    var searchController: RealtimeSearchController?
    var dumpSkillsController: DumpSkillsController?
    var dumpPlansController: DumpPlansController?
    var mainWindowController: MainAppWindowController?
    var openWindowOnLaunch: Bool = false
    private var hotKeyRefs: [EventHotKeyRef?] = []

    var currentState: RouterState = .normal
    var lastActionState: RouterState = .normal
    var runningSummary: String = ""
    var blobState: RouterState { return active ? lastActionState : .paused }
    var currentTint: NSColor = colorForState(.normal)
    var trayIconView: TrayIconView?
    var animTimer: Timer?
    var revertTimer: Timer?

    init(initialRoot: URL?, dryRun: Bool, openWindowOnLaunch: Bool = false) {
        self.dryRun = dryRun
        self.openWindowOnLaunch = openWindowOnLaunch
        super.init()

        if let r = initialRoot, r.path != "/" {
            WorkspaceStore.shared.registerOrSelect(url: r, dryRun: dryRun)
        } else {
            WorkspaceStore.shared.load()
        }
        syncWithActiveWorkspace(rebuildUI: false)
    }

    func syncWithActiveWorkspace(rebuildUI: Bool = true) {
        if let ws = WorkspaceStore.shared.activeWorkspace {
            self.root = ws.url
            self.dryRun = ws.dryRun
            self.store = ClipboardSourceStore(root: ws.url)
            if let idx = self.indexer {
                idx.updateRootAsync(ws.url) { [weak self] in
                    if let sc = self?.searchController, sc.window.isVisible {
                        sc.updateFilter(query: sc.searchField.stringValue)
                    }
                }
                if let sc = self.searchController {
                    sc.indexer = idx
                    sc.stagedPaths.removeAll()
                } else {
                    self.searchController = RealtimeSearchController(indexer: idx)
                }
            } else {
                let idx = ProjectIndexer(root: ws.url)
                self.indexer = idx
                self.searchController = RealtimeSearchController(indexer: idx)
            }
        } else {
            self.root = nil
            self.store = nil
            self.indexer = nil
            self.searchController = nil
        }
        if rebuildUI {
            rebuildMenu()
            mainWindowController?.invalidateTabs([.dashboard, .projects, .activity, .git, .sources])
        }
    }

    func switchWorkspace(id: String) {
        lastActionState = .normal
        WorkspaceStore.shared.select(id: id)
        syncWithActiveWorkspace()
    }

    func promptAddProject() {
        let panel = NSOpenPanel()
        panel.title = "Select Project or Obsidian Vault Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            WorkspaceStore.shared.registerOrSelect(url: url, dryRun: false)
            syncWithActiveWorkspace()
        }
    }

    func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Open Clip Dump", action: #selector(openDashboard), keyEquivalent: "o")
        appMenu.addItem(withTitle: "Permissions…", action: #selector(openPermissions), keyEquivalent: "")
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        appMenu.addItem(withTitle: "Install 'clipdump' Command in PATH", action: #selector(installCLICommand), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide Clip Dump", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit Clip Dump", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Add Workspace Folder…", action: #selector(addProjectFromMenu), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "Share Files with AI…", action: #selector(onDumpSrc), keyEquivalent: "")
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private func setupTrayIconView() {
        guard let button = statusItem.button, trayIconView == nil else { return }
        button.image = NSImage(size: NSSize(width: 18, height: 18))
        button.imagePosition = .imageOnly

        let view = TrayIconView(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        view.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(view)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 18),
            view.heightAnchor.constraint(equalToConstant: 18),
            view.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            view.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        self.trayIconView = view
    }

    private func applyTrayIcon(for state: RouterState, animated: Bool = true, duration: TimeInterval? = nil) {
        setupTrayIconView()
        if state == .running {
            trayIconView?.setThinkingPulse(canvasEdge: 18)
            return
        }
        let entry = TrayIconCache.shared.entry(for: state, canvasEdge: 18)
        let fadeDuration = duration ?? ((state == .normal || state == .paused) ? 0.45 : 0.26)
        trayIconView?.setIcon(entry.image, cacheKey: entry.key, animated: animated, duration: fadeDuration)
    }

    func syncStateAppearance() {
        let state = currentState
        currentTint = colorForState(state)
        applyTrayIcon(for: state, animated: true)
        NotificationCenter.default.post(name: .routerStateDidChange, object: state)
    }

    func easeToColor(_ target: NSColor, duration: TimeInterval = 0.28, completion: (() -> Void)? = nil) {
        currentTint = target
        applyTrayIcon(for: currentState, animated: true, duration: duration)
        completion?()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !Bundle.main.bundlePath.hasSuffix(".app") {
            let candidates: [String] = [
                root?.appendingPathComponent("build/ClipDump.app/Contents/Resources/AppIcon.icns").path,
                root?.appendingPathComponent("assets/AppIcon.png").path,
                "/Applications/ClipDump.app/Contents/Resources/AppIcon.icns",
                FileManager.default.currentDirectoryPath + "/build/ClipDump.app/Contents/Resources/AppIcon.icns",
                FileManager.default.currentDirectoryPath + "/assets/AppIcon.png"
            ].compactMap { $0 }
            for p in candidates where FileManager.default.fileExists(atPath: p) {
                if let img = NSImage(contentsOfFile: p) {
                    NSApp.applicationIconImage = img
                    break
                }
            }
        }
        applyAppTheme()
        setupMainMenu()
        lastChangeCount = NSPasteboard.general.changeCount
        lastHash = sha256Hex(NSPasteboard.general.string(forType: .string) ?? "")

        currentState = active ? .normal : .paused
        currentTint = colorForState(currentState)
        applyTrayIcon(for: currentState, animated: false)

        dumpSkillsController = DumpSkillsController()
        dumpPlansController = DumpPlansController()
        NotificationCenter.default.addObserver(forName: .routerSkillsDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildMenu()
        }

        _ = CLIShellInstaller.installSilentIfNeeded()
        TimerManager.shared.restoreOnLaunch()
        rebuildMenu()
        setupGlobalShortcut()

        let t = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.pollPasteboard()
        }
        RunLoop.main.add(t, forMode: .common)
        self.timer = t

        if openWindowOnLaunch {
            openDashboard()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDashboard()
        return true
    }

    func setRouterState(_ state: RouterState, holdDuration: TimeInterval = 1.3) {
        let applyBlock = { [weak self] in
            guard let self = self else { return }
            let wasAlreadyRunning = (self.currentState == .running && state == .running)
            self.revertTimer?.invalidate()
            self.currentState = state
            if self.active && state != .paused {
                self.lastActionState = state
            }
            if state != .running {
                self.runningSummary = ""
            }

            // Trigger GPU-composited fade synchronously before audio chime for 0ms desync and 0% per-frame CPU
            let targetColor = colorForState(state)
            self.currentTint = targetColor
            self.applyTrayIcon(for: state, animated: true, duration: (state == .normal || state == .paused) ? 0.45 : 0.26)
            NotificationCenter.default.post(name: .routerStateDidChange, object: state)

            if !wasAlreadyRunning {
                RouterSoundPlayer.shared.play(for: state)
            }

            let baseState: RouterState = self.active ? .normal : .paused
            if state != baseState && state != .running {
                let t = Timer(timeInterval: holdDuration, repeats: false) { [weak self] _ in
                    guard let self = self else { return }
                    let revertState: RouterState = self.active ? .normal : .paused
                    self.currentState = revertState
                    self.currentTint = colorForState(revertState)
                    self.applyTrayIcon(for: revertState, animated: true, duration: 0.48)
                    NotificationCenter.default.post(name: .routerStateDidChange, object: revertState)
                }
                self.revertTimer = t
                RunLoop.main.add(t, forMode: .common)
            }
        }

        if Thread.isMainThread {
            applyBlock()
        } else {
            DispatchQueue.main.async(execute: applyBlock)
        }
    }

    func setupGlobalShortcut() {
        let modifiers = UInt32(cmdKey | shiftKey)
        var refD: EventHotKeyRef?
        var refS: EventHotKeyRef?
        var refP: EventHotKeyRef?
        let idD = EventHotKeyID(signature: OSType(0x444D5053), id: 1)
        let idS = EventHotKeyID(signature: OSType(0x444D5053), id: 2)
        let idP = EventHotKeyID(signature: OSType(0x444D5053), id: 3)

        let stD = RegisterEventHotKey(UInt32(kVK_ANSI_D), modifiers, idD, GetEventDispatcherTarget(), 0, &refD)
        let stS = RegisterEventHotKey(UInt32(kVK_ANSI_S), modifiers, idS, GetEventDispatcherTarget(), 0, &refS)
        let stP = RegisterEventHotKey(UInt32(kVK_ANSI_P), modifiers, idP, GetEventDispatcherTarget(), 0, &refP)
        hotKeyRefs = [refD, refS, refP]

        if stD == noErr || stS == noErr || stP == noErr {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { (_, event, userData) -> OSStatus in
                let controller = Unmanaged<MenuBarController>.fromOpaque(userData!).takeUnretainedValue()
                var hkID = EventHotKeyID()
                if let ev = event {
                    GetEventParameter(
                        ev,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &hkID
                    )
                }
                DispatchQueue.main.async {
                    switch hkID.id {
                    case 2: controller.onDumpSkills()
                    case 3: controller.onDumpPlans()
                    default: controller.onDumpSrc()
                    }
                }
                return noErr
            }, 1, &eventType, UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()), nil)
            print("\(ui.bold(ui.cyan("◆ router active:"))) \(ui.green("⌘⇧D")) Dump Src · \(ui.green("⌘⇧S")) Dump Skills · \(ui.green("⌘⇧P")) Dump Plans")
        }
    }

    func rebuildMenu() {
        let menu = NSMenu()

        let dashItem = NSMenuItem(title: L10n.t("Open Clip Dump…", "Ouvrir Clip Dump…"), action: #selector(openDashboard), keyEquivalent: "o")
        dashItem.target = self
        menu.addItem(dashItem)

        let projectsItem = NSMenuItem(title: L10n.t("Projects", "Projets"), action: nil, keyEquivalent: "")
        let projectsSubmenu = NSMenu()
        let workspaces = WorkspaceStore.shared.workspaces
        if workspaces.isEmpty {
            let emptyItem = NSMenuItem(title: L10n.t("No Projects Added", "Aucun dossier ajouté"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            projectsSubmenu.addItem(emptyItem)
        } else {
            for ws in workspaces {
                let item = NSMenuItem(title: ws.name, action: #selector(selectProjectFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = ws.id
                item.toolTip = ws.path
                item.state = (ws.id == WorkspaceStore.shared.activeWorkspaceId) ? .on : .off
                projectsSubmenu.addItem(item)
            }
        }
        projectsSubmenu.addItem(NSMenuItem.separator())
        let addProjItem = NSMenuItem(title: L10n.t("Add Folder…", "Ajouter un dossier…"), action: #selector(addProjectFromMenu), keyEquivalent: "")
        addProjItem.target = self
        projectsSubmenu.addItem(addProjItem)
        projectsItem.submenu = projectsSubmenu
        menu.addItem(projectsItem)

        menu.addItem(NSMenuItem.separator())

        let watchItem = NSMenuItem(title: L10n.t("Watch Clipboard", "Surveillance auto"), action: #selector(toggleActive), keyEquivalent: "")
        watchItem.target = self
        watchItem.state = active ? .on : .off
        menu.addItem(watchItem)

        let dryItem = NSMenuItem(title: L10n.t("Safe Preview Mode", "Mode aperçu sécurisé"), action: #selector(toggleDryRun), keyEquivalent: "")
        dryItem.target = self
        dryItem.state = dryRun ? .on : .off
        menu.addItem(dryItem)

        menu.addItem(NSMenuItem.separator())

        let sourcesItem = NSMenuItem(title: L10n.t("Trusted Apps…", "Apps autorisées…"), action: #selector(openSources), keyEquivalent: "s")
        sourcesItem.target = self
        menu.addItem(sourcesItem)

        let dumpItem = NSMenuItem(title: L10n.t("Share Files with AI (⌘⇧D)…", "Partager des fichiers (⌘⇧D)…"), action: #selector(onDumpSrc), keyEquivalent: "d")
        dumpItem.target = self
        dumpItem.isEnabled = (indexer != nil)
        menu.addItem(dumpItem)

        let dumpSkillsItem = NSMenuItem(title: L10n.t("Share Skills (⌘⇧S)…", "Partager des compétences (⌘⇧S)…"), action: #selector(onDumpSkills), keyEquivalent: "")
        dumpSkillsItem.target = self
        menu.addItem(dumpSkillsItem)

        let dumpPlansItem = NSMenuItem(title: L10n.t("Share Plans (⌘⇧P)…", "Partager des plans (⌘⇧P)…"), action: #selector(onDumpPlans), keyEquivalent: "")
        dumpPlansItem.target = self
        dumpPlansItem.isEnabled = (root != nil)
        menu.addItem(dumpPlansItem)

        let mgrItem = NSMenuItem(title: L10n.t("Copy Manager Prompt", "Copier le Gestionnaire"), action: #selector(onCopyManagerPrompt), keyEquivalent: "")
        mgrItem.target = self
        menu.addItem(mgrItem)

        let skillsMenuItem = NSMenuItem(title: L10n.t("Skills", "Compétences"), action: nil, keyEquivalent: "")
        let skillsSubmenu = NSMenu()
        let activeSkills = SkillStore.shared.activeSkills
        if activeSkills.isEmpty {
            let emptySkillItem = NSMenuItem(title: L10n.t("No Active Skills", "Aucune compétence active"), action: nil, keyEquivalent: "")
            emptySkillItem.isEnabled = false
            skillsSubmenu.addItem(emptySkillItem)
        } else {
            for s in activeSkills {
                let item = NSMenuItem(title: "\(s.name) (\(s.folder))", action: #selector(copySkillFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = s.relPath
                skillsSubmenu.addItem(item)
            }
        }
        skillsMenuItem.submenu = skillsSubmenu
        menu.addItem(skillsMenuItem)

        let processItem = NSMenuItem(title: L10n.t("Process Clipboard Now", "Traiter le presse-papiers"), action: #selector(processNow), keyEquivalent: "p")
        processItem.target = self
        processItem.isEnabled = (root != nil)
        menu.addItem(processItem)

        let cliMenuTitle = CLIShellInstaller.installedCLIPath() == nil
            ? L10n.t("Install 'clipdump' in PATH", "Installer 'clipdump' dans PATH")
            : L10n.t("Reinstall 'clipdump' in PATH", "Réinstaller 'clipdump' dans PATH")
        let cliMenuItem = NSMenuItem(title: cliMenuTitle, action: #selector(installCLICommand), keyEquivalent: "")
        cliMenuItem.target = self
        menu.addItem(cliMenuItem)

        let permsItem = NSMenuItem(title: L10n.t("Permissions…", "Permissions…"), action: #selector(openPermissions), keyEquivalent: "")
        permsItem.target = self
        menu.addItem(permsItem)

        let settingsItem = NSMenuItem(title: L10n.t("Settings…", "Réglages…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: L10n.t("Quit", "Quitter"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc func openDashboard() {
        if mainWindowController == nil {
            mainWindowController = MainAppWindowController(controller: self)
        }
        mainWindowController?.show(tab: nil)
    }

    func openDashboardTab(_ tab: MainAppWindowController.NavTab) {
        if mainWindowController == nil {
            mainWindowController = MainAppWindowController(controller: self)
        }
        mainWindowController?.show(tab: tab)
    }

    @objc func installCLICommand() {
        do {
            let res = try CLIShellInstaller.install()
            rebuildMenu()
            mainWindowController?.invalidateTabs([.settings])
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L10n.t(
                "Shell command 'clipdump' installed in PATH",
                "Commande Terminal 'clipdump' installée dans PATH"
            )
            var info = L10n.t(
                "Installed at:\n\(res.path)\n\nYou can now run `clipdump` from Terminal.",
                "Installée dans :\n\(res.path)\n\nVous pouvez maintenant lancer `clipdump` depuis le Terminal."
            )
            if res.addedToZshrc {
                info += L10n.t(
                    "\n\nAdded ~/.local/bin to ~/.zshrc (open a new Terminal tab to use it).",
                    "\n\n~/.local/bin a été ajouté à ~/.zshrc (ouvrez un nouvel onglet Terminal)."
                )
            }
            alert.informativeText = info
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.t("Failed to install 'clipdump' command", "Échec de l'installation de 'clipdump'")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc func uninstallCLICommand() {
        _ = CLIShellInstaller.uninstall()
        rebuildMenu()
        mainWindowController?.invalidateTabs([.settings])
    }

    @objc func selectProjectFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        switchWorkspace(id: id)
    }

    @objc func addProjectFromMenu() {
        promptAddProject()
    }

    @objc func toggleActive() {
        active.toggle()
        if active {
            lastChangeCount = NSPasteboard.general.changeCount
            lastHash = sha256Hex(NSPasteboard.general.string(forType: .string) ?? "")
        }
        if active {
            lastActionState = .normal
        }
        let nextState: RouterState = active ? .normal : .paused
        currentState = nextState
        syncStateAppearance()
        rebuildMenu()
        mainWindowController?.refreshAll()
    }

    @objc func toggleDryRun() {
        dryRun.toggle()
        if let activeId = WorkspaceStore.shared.activeWorkspaceId {
            WorkspaceStore.shared.setDryRun(for: activeId, dryRun)
        }
        rebuildMenu()
        mainWindowController?.refreshAll()
    }

    @objc func openSources() {
        openDashboardTab(.sources)
    }

    @objc func openPermissions() {
        openDashboardTab(.permissions)
    }

    @objc func openSettings() {
        openDashboardTab(.settings)
    }

    func syncPasteboardSnapshot() {
        lastChangeCount = NSPasteboard.general.changeCount
        lastHash = sha256Hex(NSPasteboard.general.string(forType: .string) ?? "")
    }

    @objc func onCopyManagerPrompt() {
        let prompt = SkillStore.shared.buildManagerPrompt()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(prompt, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        syncPasteboardSnapshot()
        setRouterState(.copied, holdDuration: 1.3)
    }

    @objc func copySkillFromMenu(_ sender: NSMenuItem) {
        guard let rel = sender.representedObject as? String,
              let skill = SkillStore.shared.skills.first(where: { $0.relPath == rel }) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(skill.body.isEmpty ? skill.rawContent : skill.body, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        setRouterState(.copied, holdDuration: 1.3)
    }

    @objc func onDumpSkills() {
        setRouterState(.normal)
        dumpSkillsController?.show(onCopied: { [weak self] _, _ in
            self?.syncPasteboardSnapshot()
            self?.setRouterState(.copied, holdDuration: 1.4)
        }, onDismiss: { [weak self] in
            guard let self = self else { return }
            let baseState: RouterState = self.active ? .normal : .paused
            self.currentState = baseState
            self.syncStateAppearance()
        })
    }

    @objc func onDumpPlans() {
        guard let root = root else {
            openDashboard()
            promptAddProject()
            return
        }
        setRouterState(.normal)
        dumpPlansController?.show(root: root, onCopied: { [weak self] chosenPlans, tokens in
            guard let self = self else { return }
            self.syncPasteboardSnapshot()
            let projectName = root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent
            EventHistoryStore.shared.append(RouterEvent(
                id: UUID().uuidString,
                timestamp: Date(),
                projectName: projectName,
                projectPath: root.path,
                sourceApp: "Dump Plans",
                status: "copied",
                summary: "PLAN DUMP \(chosenPlans.count) plan(s) (~\(formatTokenCount(tokens)) tokens)",
                actions: chosenPlans.map {
                    RouterEventAction(badge: "DUMP", kind: "dump-plan", target: $0.title, detail: "copied to clipboard", ok: true)
                },
                rawPreview: chosenPlans.map { $0.title }.joined(separator: "\n")
            ))
            self.setRouterState(.copied, holdDuration: 1.4)
        }, onDismiss: { [weak self] in
            guard let self = self else { return }
            let baseState: RouterState = self.active ? .normal : .paused
            self.currentState = baseState
            self.syncStateAppearance()
        })
    }

    @objc func onDumpSrc() {
        guard let root = root, let indexer = indexer else {
            openDashboard()
            promptAddProject()
            return
        }
        setRouterState(.normal)
        searchController?.show(onSelected: { [weak self] selectedPaths in
            guard let self = self else { return }
            let tokens = buildAndCopyPayload(paths: selectedPaths, root: root)
            self.lastChangeCount = NSPasteboard.general.changeCount
            self.lastHash = sha256Hex(NSPasteboard.general.string(forType: .string) ?? "")
            let projectName = root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent
            let summaryText = tokens > 0
                ? "DUMP \(selectedPaths.count) item(s) (~\(formatTokenCount(tokens)) tokens)"
                : "DUMP \(selectedPaths.count) photo(s)"
            EventHistoryStore.shared.append(RouterEvent(
                id: UUID().uuidString,
                timestamp: Date(),
                projectName: projectName,
                projectPath: root.path,
                sourceApp: "Dump Src",
                status: "copied",
                summary: summaryText,
                actions: selectedPaths.sorted().map {
                    RouterEventAction(badge: "DUMP", kind: "dump", target: $0, detail: "copied to clipboard", ok: true)
                },
                rawPreview: selectedPaths.sorted().joined(separator: "\n")
            ))
            self.setRouterState(.copied, holdDuration: 1.4)
        }, onDismiss: { [weak self] in
            guard let self = self else { return }
            let baseState: RouterState = self.active ? .normal : .paused
            self.currentState = baseState
            self.syncStateAppearance()
        })
        indexer.reindexAsync { [weak self] in
            if let query = self?.searchController?.searchField.stringValue {
                self?.searchController?.updateFilter(query: query)
            }
        }
    }

    @objc func processNow() {
        guard let root = root else { return }
        if let text = NSPasteboard.general.string(forType: .string) {
            lastHash = sha256Hex(text)
            runPayload(
                root: root,
                text: text,
                dryRun: dryRun,
                store: store,
                asyncCommands: true,
                allowInteractivePrompt: true,
                onState: { [weak self] state in
                    self?.setRouterState(state, holdDuration: 1.3)
                },
                onRunningSummary: { [weak self] sum in
                    if Thread.isMainThread { self?.runningSummary = sum }
                    else { DispatchQueue.main.async { self?.runningSummary = sum } }
                },
                completion: { [weak self] success in
                    if success {
                        self?.indexer?.reindexAsync()
                    }
                }
            )
        }
    }

    @objc func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    private let pollerQueue = DispatchQueue(label: "clipdump.pasteboard.poller", qos: .userInteractive)
    private var isPollingActive = false

    func pollPasteboard() {
        guard active, root != nil else { return }
        let pb = NSPasteboard.general
        let count = pb.changeCount
        if count == lastChangeCount { return }
        lastChangeCount = count

        guard !isPollingActive else { return }
        isPollingActive = true

        guard let text = pb.string(forType: .string), !text.isEmpty else {
            isPollingActive = false
            return
        }

        // Heavy SHA-256 payload digest calculation offloaded from main thread to background queue
        pollerQueue.async { [weak self] in
            guard let self = self else { return }
            let h = sha256Hex(text)
            if h == self.lastHash {
                DispatchQueue.main.async { self.isPollingActive = false }
                return
            }
            self.lastHash = h

            DispatchQueue.main.async {
                self.isPollingActive = false
                guard let activeRoot = self.root else { return }
                runPayload(
                    root: activeRoot,
                    text: text,
                    dryRun: self.dryRun,
                    store: self.store,
                    asyncCommands: true,
                    allowInteractivePrompt: true,
                    onState: { [weak self] state in
                        self?.setRouterState(state, holdDuration: 1.3)
                    },
                    onRunningSummary: { [weak self] sum in
                        if Thread.isMainThread { self?.runningSummary = sum }
                        else { DispatchQueue.main.async { self?.runningSummary = sum } }
                    },
                    completion: { [weak self] success in
                        if success {
                            self?.indexer?.reindexAsync()
                        }
                    }
                )
            }
        }
    }
}

// MARK: - 15. CLI & Entry Point

enum CLIShellInstaller {
    static let cliFileName = "clipdump"

    static var currentAppExecutablePath: String? {
        let bundlePath = Bundle.main.bundlePath
        guard bundlePath.hasSuffix(".app") else { return nil }
        let execPath = Bundle.main.executablePath ?? (bundlePath + "/Contents/MacOS/ClipDump")
        return FileManager.default.isExecutableFile(atPath: execPath) ? execPath : nil
    }

    static var isInstalledInApplications: Bool {
        let bp = Bundle.main.bundlePath
        return bp.hasPrefix("/Applications/") || bp.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    static func installedCLIPath() -> String? {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/\(cliFileName)",
            "/usr/local/bin/\(cliFileName)",
            NSHomeDirectory() + "/.local/bin/\(cliFileName)"
        ]
        for p in candidates {
            if fm.fileExists(atPath: p) || (try? fm.destinationOfSymbolicLink(atPath: p)) != nil {
                return p
            }
        }
        return nil
    }

    static func pointsToCurrentApp(at cliPath: String) -> Bool {
        guard let execPath = currentAppExecutablePath else { return false }
        guard let content = try? String(contentsOfFile: cliPath, encoding: .utf8) else { return false }
        return content.contains("\"\(execPath)\" --cli")
    }

    @discardableResult
    static func installSilentIfNeeded() -> String? {
        guard isInstalledInApplications, let execPath = currentAppExecutablePath else { return nil }
        if let existing = installedCLIPath(), pointsToCurrentApp(at: existing) {
            return existing
        }
        return try? install(execPath: execPath).path
    }

    static func install(execPath: String? = nil) throws -> (path: String, addedToZshrc: Bool) {
        let fm = FileManager.default
        let targetExec = execPath ?? currentAppExecutablePath ?? "/Applications/ClipDump.app/Contents/MacOS/ClipDump"

        let targetDir: String
        if fm.isWritableFile(atPath: "/opt/homebrew/bin") {
            targetDir = "/opt/homebrew/bin"
        } else if fm.isWritableFile(atPath: "/usr/local/bin") {
            targetDir = "/usr/local/bin"
        } else {
            let localBin = NSHomeDirectory() + "/.local/bin"
            try fm.createDirectory(atPath: localBin, withIntermediateDirectories: true)
            targetDir = localBin
        }

        let cliPath = (targetDir as NSString).appendingPathComponent(cliFileName)
        try? fm.removeItem(atPath: cliPath)

        let script = "#!/usr/bin/env bash\nexec \"\(targetExec)\" --cli \"$@\"\n"
        try script.write(toFile: cliPath, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliPath)

        var addedToZshrc = false
        if targetDir == NSHomeDirectory() + "/.local/bin" {
            let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
            if !envPath.split(separator: ":").contains(Substring(targetDir)) {
                let zshrc = NSHomeDirectory() + "/.zshrc"
                let existing = (try? String(contentsOfFile: zshrc, encoding: .utf8)) ?? ""
                if !existing.contains(".local/bin") {
                    let line = "\nexport PATH=\"$HOME/.local/bin:$PATH\"\n"
                    try (existing + line).write(toFile: zshrc, atomically: true, encoding: .utf8)
                    addedToZshrc = true
                }
            }
        }
        return (cliPath, addedToZshrc)
    }

    static func uninstall() -> Bool {
        let fm = FileManager.default
        var removed = false
        for p in [
            "/opt/homebrew/bin/\(cliFileName)",
            "/usr/local/bin/\(cliFileName)",
            NSHomeDirectory() + "/.local/bin/\(cliFileName)"
        ] where fm.fileExists(atPath: p) || (try? fm.destinationOfSymbolicLink(atPath: p)) != nil {
            if (try? fm.removeItem(atPath: p)) != nil {
                removed = true
            }
        }
        return removed
    }
}

func runClipDumpMain() {
    let args = CommandLine.arguments
    let isPopup = args.contains("--popup")
    let isOnce = args.contains("--once")
    let isStdin = args.contains("--stdin")
    let isSources = args.contains("--sources-popup")
    let isWindow = args.contains("--window")
    let isTray = args.contains("--tray")
    let dryRun = args.contains("--dry-run")

    var explicitRootPath = ""
    if let idx = args.firstIndex(of: "--root"), idx + 1 < args.count {
        explicitRootPath = args[idx + 1]
    }

    let isCLIFlag = args.contains("--cli")
    let isAppBundle = !isCLIFlag && Bundle.main.bundlePath.hasSuffix(".app")
    let cwd = FileManager.default.currentDirectoryPath
    let detectedCLIURL: URL? = {
        if !explicitRootPath.isEmpty {
            return URL(fileURLWithPath: explicitRootPath).standardizedFileURL
        }
        if !isAppBundle && cwd != "/" {
            return findGitRoot(from: URL(fileURLWithPath: cwd))
        }
        return nil
    }()

    if isSources {
        let rootURL = detectedCLIURL ?? WorkspaceStore.shared.activeWorkspace?.url ?? URL(fileURLWithPath: cwd)
        let store = ClipboardSourceStore(root: rootURL)
        SourcesWindowManager.shared.show(store: store)
        NSApp.run()
        exit(0)
    }

    if isStdin {
        let rootURL = detectedCLIURL ?? WorkspaceStore.shared.activeWorkspace?.url ?? URL(fileURLWithPath: cwd)
        let store = ClipboardSourceStore(root: rootURL)
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let text = String(data: input, encoding: .utf8) ?? ""
        exit(runPayload(root: rootURL, text: text, dryRun: dryRun, store: store, asyncCommands: false, allowInteractivePrompt: false) ? 0 : 1)
    }

    if isOnce {
        let rootURL = detectedCLIURL ?? WorkspaceStore.shared.activeWorkspace?.url ?? URL(fileURLWithPath: cwd)
        let store = ClipboardSourceStore(root: rootURL)
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        exit(runPayload(root: rootURL, text: text, dryRun: dryRun, store: store, asyncCommands: false, allowInteractivePrompt: false) ? 0 : 1)
    }

    if args.count > 1 && !isPopup && !isTray && !isWindow {
        let rawQuery = args.dropFirst().filter { !$0.hasPrefix("--") }.joined(separator: " ")
        if !rawQuery.isEmpty {
            let rootURL = detectedCLIURL ?? WorkspaceStore.shared.activeWorkspace?.url ?? URL(fileURLWithPath: cwd)
            let indexer = ProjectIndexer(root: rootURL)
            let items = indexer.filter(query: rawQuery)
            let paths = Array(Set(items.flatMap { $0.relPaths }))
            guard !paths.isEmpty else {
                FileHandle.standardError.write(Data("✖ no files matched '\(rawQuery)'\n".utf8))
                exit(1)
            }
            buildAndCopyPayload(paths: paths, root: rootURL)
            exit(0)
        }
    }

    let app = NSApplication.shared
    let openDashboardOnLaunch = isWindow || (isAppBundle && !isTray && !isPopup)
    app.setActivationPolicy(openDashboardOnLaunch ? .regular : .accessory)

    let delegate = MenuBarController(
        initialRoot: detectedCLIURL,
        dryRun: dryRun,
        openWindowOnLaunch: openDashboardOnLaunch
    )
    app.delegate = delegate

    if isPopup {
        delegate.onDumpSrc()
    } else {
        let activePath = delegate.root?.path ?? "(no project selected)"
        print("\(ui.bold(ui.cyan("◆ clip-dump active (Swift)"))))  \(ui.dim("root:")) \(activePath)")
        print("  \(ui.dim("color states:")) \(ui.cyan("Blue (Active)")) · \(ui.magenta("Purple (Copied)")) · \(ui.green("Green (Written)"))")
    }

    app.run()
}


@main
struct ClipDumpApp {
    static func main() {
        runClipDumpMain()
    }
}
