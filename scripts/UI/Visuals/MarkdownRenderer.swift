import Foundation
import AppKit
import QuartzCore

func renderAIMarkdown(_ raw: String) -> NSAttributedString {
    let baseFont = NSFont.systemFont(ofSize: 14, weight: .regular)
    let boldFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
    let italicFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
    let monoFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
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

        let leading_spaces: Int = {
            var space_count = 0
            for ch in line {
                if ch == " " { space_count += 1 }
                else if ch == "\t" { space_count += 2 }
                else { break }
            }
            return space_count
        }()
        let indent_level = min(5, leading_spaces / 2)
        let indent_offset = CGFloat(indent_level) * 16.0

        let pStyle = NSMutableParagraphStyle()
        pStyle.lineSpacing = 4
        pStyle.paragraphSpacing = 4

        // ── Headings (H6 -> H1 so deeper hashes match first) ──
        if trimmed.hasPrefix("###### ") {
            pStyle.paragraphSpacingBefore = 4
            let content = String(trimmed.dropFirst(7))
            let startIdx = out.length
            appendInline(content, base: NSFont.systemFont(ofSize: 13, weight: .semibold), color: .secondaryLabelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("##### ") {
            pStyle.paragraphSpacingBefore = 5
            let content = String(trimmed.dropFirst(6))
            let startIdx = out.length
            appendInline(content, base: NSFont.systemFont(ofSize: 13.5, weight: .semibold), color: .secondaryLabelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("#### ") {
            pStyle.paragraphSpacingBefore = 6
            let content = String(trimmed.dropFirst(5))
            let startIdx = out.length
            appendInline(content, base: NSFont.systemFont(ofSize: 14.5, weight: .semibold), color: .controlAccentColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("### ") {
            pStyle.paragraphSpacingBefore = 7
            let content = String(trimmed.dropFirst(4))
            let startIdx = out.length
            appendInline(content, base: NSFont.systemFont(ofSize: 15.5, weight: .semibold), color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("## ") {
            pStyle.paragraphSpacingBefore = 9
            let content = String(trimmed.dropFirst(3))
            let startIdx = out.length
            appendInline(content, base: NSFont.systemFont(ofSize: 17, weight: .bold), color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("# ") {
            pStyle.paragraphSpacingBefore = 10
            let content = String(trimmed.dropFirst(2))
            let startIdx = out.length
            appendInline(content, base: NSFont.systemFont(ofSize: 19.5, weight: .bold), color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("> ") {
            pStyle.firstLineHeadIndent = 12
            pStyle.headIndent = 12
            let content = String(trimmed.dropFirst(2))
            let startIdx = out.length
            appendInline(content, base: italicFont, color: .secondaryLabelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [x] ") {
            pStyle.firstLineHeadIndent = 2 + indent_offset
            pStyle.headIndent = 18 + indent_offset
            let content = String(trimmed.dropFirst(6))
            let startIdx = out.length
            out.append(NSAttributedString(string: "☑ ", attributes: [.font: boldFont, .foregroundColor: NSColor.systemGreen]))
            appendInline(content, base: baseFont, color: .secondaryLabelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
            pStyle.firstLineHeadIndent = 2 + indent_offset
            pStyle.headIndent = 18 + indent_offset
            let content = String(trimmed.dropFirst(6))
            let startIdx = out.length
            out.append(NSAttributedString(string: "☐ ", attributes: [.font: boldFont, .foregroundColor: NSColor.controlAccentColor]))
            appendInline(content, base: baseFont, color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            pStyle.firstLineHeadIndent = 4 + indent_offset
            pStyle.headIndent = 16 + indent_offset
            let bullet_glyph = indent_level == 0 ? "•  " : (indent_level == 1 ? "◦  " : "▪  ")
            let content = String(trimmed.dropFirst(2))
            let startIdx = out.length
            out.append(NSAttributedString(string: bullet_glyph, attributes: [.font: boldFont, .foregroundColor: NSColor.secondaryLabelColor]))
            appendInline(content, base: baseFont, color: .labelColor)
            out.addAttribute(.paragraphStyle, value: pStyle, range: NSRange(location: startIdx, length: out.length - startIdx))
        } else if let numRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
            pStyle.firstLineHeadIndent = 4 + indent_offset
            pStyle.headIndent = 18 + indent_offset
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
