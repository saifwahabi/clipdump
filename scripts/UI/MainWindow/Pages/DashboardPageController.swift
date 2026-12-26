import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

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
    private var lastRenderFingerprint: String = ""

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

    func reload(force: Bool = false) {
        titleLbl.stringValue = L10n.t("Dashboard", "Tableau de bord")
        subLbl.stringValue = L10n.t(
            "Plans, breakdowns, and diagrams shared across AI conversations.",
            "Plans, réflexions et diagrammes partagés au fil des conversations IA."
        )

        reloadWorkspacePopup()
        updateState(menuController?.blobState ?? .normal)

        let rootPath = menuController?.root?.path ?? "none"
        let activePlan = menuController?.root.flatMap { PlanStore.shared.activePlan(for: $0.path) }
        let planCount = menuController?.root.map { PlanStore.shared.plans(for: $0.path).count } ?? 0
        let fp = "\(rootPath)|\(activePlan?.id ?? "")|\(activePlan?.updatedAt.timeIntervalSince1970 ?? 0)|\(planCount)|\(editingPlanId ?? "")|\(isLightThemeActive())|\(L10n.isFrench)"
        if !force && fp == lastRenderFingerprint && !stack.arrangedSubviews.isEmpty {
            return
        }
        lastRenderFingerprint = fp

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

        let checkRx = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s*\[([ xX✓]?)\]\s*(.+)$"#)
        let prefixTaskRx = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]\s*)?(todo|task|done)\s*:\s*(.+)$"#, options: .caseInsensitive)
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

            // 6. Interactive Checkbox line (- [ ], - [], -todo:, task:, -done:)
            if let km = checkRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                flushProse()
                let mark = ns.substring(with: km.range(at: 1))
                let done = (mark.lowercased() == "x" || mark == "✓")
                let text = ns.substring(with: km.range(at: 2)).trimmingCharacters(in: .whitespaces)
                blocks.append(.checkbox(lineIndex: i, done: done, text: text))
                i += 1
                continue
            }
            if !trimmed.hasPrefix(">"), let pm = prefixTaskRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                flushProse()
                let kw = ns.substring(with: pm.range(at: 1)).lowercased()
                let done = (kw == "done")
                let text = ns.substring(with: pm.range(at: 2)).trimmingCharacters(in: .whitespaces)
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
            self?.reload(force: true)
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
