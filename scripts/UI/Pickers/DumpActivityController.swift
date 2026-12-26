import Foundation
import AppKit
import QuartzCore

final class DumpActivityController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private enum EntryRow {
        case dayHeader(String)
        case event(RouterEvent)
    }

    var window: DumpSrcPanel!
    private var searchField: NSTextField!
    private var filterSeg: NSSegmentedControl!
    private var tableView: NSTableView!
    private var previewTitleLbl: NSTextField!
    private var previewTextView: NSTextView!
    private var stagedBadge: NSTextField!
    private var copyResumeBtn: ActionButton!
    private var copyFullBtn: ActionButton!

    private var allEvents: [RouterEvent] = []
    private var rows: [EntryRow] = []
    private var stagedIds = Set<String>()
    private var onCopied: ((Int, Int) -> Void)?
    private var onDismiss: (() -> Void)?
    private var keyMonitor: Any?

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let fullFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    override init() {
        super.init()
        setupUI()
    }

    deinit {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
    }

    private func setupUI() {
        let panel = DumpSrcPanel(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 540),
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
        panel.minSize = NSSize(width: 680, height: 400)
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
        rootStack.spacing = 10
        rootStack.edgeInsets = NSEdgeInsets(top: 38, left: 22, bottom: 16, right: 22)
        rootStack.autoresizingMask = [.width, .height]

        // Search box
        let searchBox = NSBox()
        searchBox.boxType = .custom
        searchBox.cornerRadius = 11
        searchBox.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.5)
        searchBox.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        searchBox.borderWidth = 1
        searchBox.wantsLayer = true
        searchBox.translatesAutoresizingMaskIntoConstraints = false

        let sStack = NSStackView()
        sStack.orientation = .horizontal
        sStack.spacing = 10
        sStack.alignment = .centerY
        sStack.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)

        if let ico = makeSymbol("clock.arrow.circlepath", pointSize: 16, weight: .medium, color: .controlAccentColor) {
            sStack.addArrangedSubview(NSImageView(image: ico))
        }

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 16, weight: .regular)
        searchField.placeholderString = L10n.t(
            "Search activity, @@actions, resume, errors… (↑/↓ · Space stage · ⏎ copy)",
            "Rechercher activité, @@actions, résumé, erreurs… (↑/↓ · Espace · ⏎ copier)"
        )
        searchField.delegate = self
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sStack.addArrangedSubview(searchField)

        searchBox.contentView = sStack
        rootStack.addArrangedSubview(searchBox)
        searchBox.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        // Filter row
        let filterRow = NSStackView()
        filterRow.orientation = .horizontal
        filterRow.alignment = .centerY
        filterRow.spacing = 8

        filterSeg = NSSegmentedControl(
            labels: [
                L10n.t("All", "Tout"),
                L10n.t("Actions", "Actions"),
                L10n.t("Resumes", "Résumés"),
                L10n.t("Errors", "Erreurs"),
                L10n.t("Written", "Écrits"),
                L10n.t("Copied", "Copiés")
            ],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onFilterChanged)
        )
        filterSeg.controlSize = .small
        filterSeg.selectedSegment = 0
        filterRow.addArrangedSubview(filterSeg)

        let fSp = NSView()
        fSp.setContentHuggingPriority(.init(1), for: .horizontal)
        filterRow.addArrangedSubview(fSp)

        let hintLbl = NSTextField(labelWithString: L10n.t("Space: stage · Esc: close", "Espace : sélectionner · Échap : fermer"))
        hintLbl.font = NSFont.systemFont(ofSize: 10.5)
        hintLbl.textColor = .tertiaryLabelColor
        filterRow.addArrangedSubview(hintLbl)

        rootStack.addArrangedSubview(filterRow)
        filterRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        // SplitView: Timeline list (left) | Live Inspector Preview (right)
        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.translatesAutoresizingMaskIntoConstraints = false

        let leftPane = NSBox()
        leftPane.boxType = .custom
        leftPane.cornerRadius = 11
        leftPane.borderWidth = 0.75
        leftPane.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        leftPane.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.32)
        leftPane.contentViewMargins = .zero

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.wantsLayer = true
        scroll.contentView.wantsLayer = true

        tableView = NSTableView()
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.usesAutomaticRowHeights = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(copyFullTriggered)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("actRow"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        scroll.documentView = tableView

        if let lc = leftPane.contentView {
            lc.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: lc.topAnchor, constant: 4),
                scroll.leadingAnchor.constraint(equalTo: lc.leadingAnchor, constant: 4),
                scroll.trailingAnchor.constraint(equalTo: lc.trailingAnchor, constant: -4),
                scroll.bottomAnchor.constraint(equalTo: lc.bottomAnchor, constant: -4)
            ])
        }

        let rightPane = NSBox()
        rightPane.boxType = .custom
        rightPane.cornerRadius = 11
        rightPane.borderWidth = 0.75
        rightPane.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        rightPane.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.32)
        rightPane.contentViewMargins = .zero

        previewTitleLbl = NSTextField(labelWithString: L10n.t("Select an activity item", "Sélectionnez une activité"))
        previewTitleLbl.translatesAutoresizingMaskIntoConstraints = false
        previewTitleLbl.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        previewTitleLbl.textColor = .secondaryLabelColor
        previewTitleLbl.lineBreakMode = .byTruncatingTail

        let pSep = NSBox()
        pSep.boxType = .separator
        pSep.translatesAutoresizingMaskIntoConstraints = false

        let pScroll = NSScrollView()
        pScroll.translatesAutoresizingMaskIntoConstraints = false
        pScroll.hasVerticalScroller = true
        pScroll.drawsBackground = false
        pScroll.borderType = .noBorder

        previewTextView = NSTextView()
        previewTextView.isEditable = false
        previewTextView.isSelectable = true
        previewTextView.drawsBackground = false
        previewTextView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        previewTextView.textColor = .labelColor
        previewTextView.textContainerInset = NSSize(width: 10, height: 8)
        previewTextView.isVerticallyResizable = true
        previewTextView.isHorizontallyResizable = false
        previewTextView.autoresizingMask = [.width]
        previewTextView.textContainer?.widthTracksTextView = true
        pScroll.documentView = previewTextView

        if let rc = rightPane.contentView {
            rc.addSubview(previewTitleLbl)
            rc.addSubview(pSep)
            rc.addSubview(pScroll)
            NSLayoutConstraint.activate([
                previewTitleLbl.topAnchor.constraint(equalTo: rc.topAnchor, constant: 9),
                previewTitleLbl.leadingAnchor.constraint(equalTo: rc.leadingAnchor, constant: 12),
                previewTitleLbl.trailingAnchor.constraint(equalTo: rc.trailingAnchor, constant: -12),

                pSep.topAnchor.constraint(equalTo: previewTitleLbl.bottomAnchor, constant: 7),
                pSep.leadingAnchor.constraint(equalTo: rc.leadingAnchor),
                pSep.trailingAnchor.constraint(equalTo: rc.trailingAnchor),

                pScroll.topAnchor.constraint(equalTo: pSep.bottomAnchor),
                pScroll.leadingAnchor.constraint(equalTo: rc.leadingAnchor),
                pScroll.trailingAnchor.constraint(equalTo: rc.trailingAnchor),
                pScroll.bottomAnchor.constraint(equalTo: rc.bottomAnchor, constant: -4)
            ])
        }

        split.addArrangedSubview(leftPane)
        split.addArrangedSubview(rightPane)
        leftPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        rightPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true

        rootStack.addArrangedSubview(split)
        split.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true
        split.heightAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        split.setContentHuggingPriority(.defaultLow, for: .vertical)

        // Bottom bar
        let footRow = NSStackView()
        footRow.orientation = .horizontal
        footRow.alignment = .centerY
        footRow.spacing = 10

        stagedBadge = NSTextField(labelWithString: "")
        stagedBadge.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        stagedBadge.textColor = .secondaryLabelColor
        footRow.addArrangedSubview(stagedBadge)

        let bSp = NSView()
        bSp.setContentHuggingPriority(.init(1), for: .horizontal)
        footRow.addArrangedSubview(bSp)

        copyResumeBtn = makeActionButton(L10n.t("Copy Resume", "Copier Résumé"), symbol: "text.alignleft", controlSize: .small) { [weak self] in
            self?.copySelected(resumeOnly: true)
        }
        footRow.addArrangedSubview(copyResumeBtn)

        copyFullBtn = makeActionButton(L10n.t("Copy Full (⏎)", "Tout copier (⏎)"), symbol: "doc.on.doc", controlSize: .small, accent: true) { [weak self] in
            self?.copySelected(resumeOnly: false)
        }
        footRow.addArrangedSubview(copyFullBtn)

        rootStack.addArrangedSubview(footRow)
        footRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        glass.addSubview(rootStack)
        panel.contentView = glass
        window = panel

        DispatchQueue.main.async {
            split.setPosition(430, ofDividerAt: 0)
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.window.isVisible else { return event }
            switch event.keyCode {
            case 53: // Esc
                self.hidePanel()
                return nil
            case 36, 76: // Return / Enter
                self.copySelected(resumeOnly: false)
                return nil
            case 125: // Down
                self.moveSelection(delta: 1)
                return nil
            case 126: // Up
                self.moveSelection(delta: -1)
                return nil
            case 49: // Space (only when search field has no focus OR holding Cmd)
                let resp = self.window.firstResponder
                let typingInSearch = (resp as? NSText)?.delegate as? NSTextField === self.searchField
                if !typingInSearch || event.modifierFlags.contains(.command) {
                    self.toggleStagedSelection()
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    func show(onCopied: @escaping (Int, Int) -> Void, onDismiss: (() -> Void)? = nil) {
        self.onCopied = onCopied
        self.onDismiss = onDismiss
        self.stagedIds.removeAll()
        self.allEvents = EventHistoryStore.shared.events
        self.searchField.stringValue = ""
        updateFilter()
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(searchField)
    }

    func hidePanel() {
        window.orderOut(nil)
        onDismiss?()
    }

    func windowDidResignKey(_ notification: Notification) {
        if window.isVisible {
            hidePanel()
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        updateFilter()
    }

    @objc private func onFilterChanged() {
        updateFilter()
    }

    private func dayLabel(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return L10n.t("Today", "Aujourd'hui") }
        if cal.isDateInYesterday(date) { return L10n.t("Yesterday", "Hier") }
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d"
        return f.string(from: date)
    }

    private func eventHasResume(_ ev: RouterEvent) -> Bool {
        return ev.actions.contains { $0.kind == "resume" || $0.kind == "audit" }
            || ev.rawPreview.lowercased().contains("@@resume")
            || ev.rawPreview.lowercased().contains("@@audit")
    }

    private func updateFilter() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let seg = filterSeg.selectedSegment

        let matching = allEvents.filter { ev in
            switch seg {
            case 1: if ev.actions.isEmpty || ev.status == "ignored" { return false }
            case 2: if !eventHasResume(ev) { return false }
            case 3: if ev.status != "error" && !ev.actions.contains(where: { !$0.ok }) { return false }
            case 4: if ev.status != "written" && ev.status != "dry-run" { return false }
            case 5: if ev.status != "copied" { return false }
            default: break
            }
            if !q.isEmpty {
                let acts = ev.actions.map { "\($0.kind) \($0.target) \($0.detail)" }.joined(separator: " ")
                let hay = "\(ev.projectName) \(ev.sourceApp) \(ev.summary) \(acts) \(ev.rawPreview)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }

        var nextRows: [EntryRow] = []
        var lastDay = ""
        for ev in matching.prefix(150) {
            let d = dayLabel(for: ev.timestamp)
            if d != lastDay {
                lastDay = d
                nextRows.append(.dayHeader(d))
            }
            nextRows.append(.event(ev))
        }
        rows = nextRows
        tableView.reloadData()

        if let firstEventRow = rows.firstIndex(where: { if case .event = $0 { return true }; return false }) {
            tableView.selectRowIndexes(IndexSet(integer: firstEventRow), byExtendingSelection: false)
        }
        updatePreviewAndBadge()
    }

    private func moveSelection(delta: Int) {
        guard !rows.isEmpty else { return }
        var idx = tableView.selectedRow
        while true {
            idx += delta
            if idx < 0 || idx >= rows.count { return }
            if case .event = rows[idx] {
                tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
                tableView.scrollRowToVisible(idx)
                updatePreviewAndBadge()
                return
            }
        }
    }

    private func toggleStagedSelection() {
        let r = tableView.selectedRow
        guard r >= 0 && r < rows.count, case .event(let ev) = rows[r] else { return }
        if stagedIds.contains(ev.id) { stagedIds.remove(ev.id) } else { stagedIds.insert(ev.id) }
        tableView.reloadData(forRowIndexes: IndexSet(integer: r), columnIndexes: IndexSet(integer: 0))
        updatePreviewAndBadge()
    }

    private func chosenEvents() -> [RouterEvent] {
        if !stagedIds.isEmpty {
            return allEvents.filter { stagedIds.contains($0.id) }
        }
        let r = tableView.selectedRow
        if r >= 0 && r < rows.count, case .event(let ev) = rows[r] {
            return [ev]
        }
        return []
    }

    private func formatEventForPreview(_ ev: RouterEvent) -> String {
        var lines: [String] = [
            "Time:      \(Self.fullFmt.string(from: ev.timestamp))",
            "Status:    \(ev.status.uppercased())",
            "Workspace: \(ev.projectName) · from \(ev.sourceApp)",
            "Summary:   \(ev.summary)"
        ]
        if !ev.actions.isEmpty {
            lines.append("")
            lines.append("ACTIONS (\(ev.actions.count)):")
            for a in ev.actions {
                let mark = a.ok ? "✓" : "✖"
                lines.append("  \(mark) @@\(a.kind) \(a.target)" + (a.detail.isEmpty ? "" : " — \(a.detail)"))
                for ch in a.changes.prefix(3) {
                    if !ch.after.isEmpty {
                        lines.append("     ↳ \(ch.after.prefix(240).replacingOccurrences(of: "\n", with: "\n       "))")
                    }
                }
            }
        }
        if !ev.rawPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append("RAW INPUT / RESUME:")
            lines.append(String(ev.rawPreview.prefix(4000)))
        }
        return lines.joined(separator: "\n")
    }

    private func formatExportPayload(_ list: [RouterEvent], resumeOnly: Bool) -> String {
        var chunks: [String] = [
            resumeOnly
                ? "# ACTIVITY RESUME (\(list.count) item(s))"
                : "# ACTIVITY EXPORT (\(list.count) item(s))",
            "Source: dump-src"
        ]
        for ev in list {
            let stamp = Self.fullFmt.string(from: ev.timestamp)
            if resumeOnly {
                var rLines: [String] = ["## [\(stamp)] \(ev.projectName) · \(ev.status.uppercased())"]
                if !ev.actions.isEmpty {
                    for a in ev.actions {
                        rLines.append("- \(a.ok ? "✓" : "✖") `@@\(a.kind)` `\(a.target)`" + (a.detail.isEmpty ? "" : " — \(a.detail)"))
                    }
                } else {
                    rLines.append("- \(ev.summary)")
                }
                if ev.rawPreview.lowercased().contains("@@resume") || ev.rawPreview.lowercased().contains("@@audit") {
                    if let rng = ev.rawPreview.range(of: "## @@resume", options: .caseInsensitive) ?? ev.rawPreview.range(of: "@@resume", options: .caseInsensitive) {
                        rLines.append("")
                        rLines.append(String(ev.rawPreview[rng.lowerBound...].prefix(1600)))
                    }
                }
                chunks.append(rLines.joined(separator: "\n"))
            } else {
                chunks.append("## [\(stamp)] \(ev.projectName) · \(ev.status.uppercased()) · from \(ev.sourceApp)\n```text\n\(formatEventForPreview(ev))\n```")
            }
        }
        return chunks.joined(separator: "\n\n")
    }

    private func updatePreviewAndBadge() {
        let r = tableView.selectedRow
        if r >= 0 && r < rows.count, case .event(let ev) = rows[r] {
            previewTitleLbl.stringValue = "\(Self.timeFmt.string(from: ev.timestamp)) · \(ev.projectName) · \(ev.status.uppercased())"
            previewTextView.string = formatEventForPreview(ev)
        } else {
            previewTitleLbl.stringValue = L10n.t("Select an activity item", "Sélectionnez une activité")
            previewTextView.string = ""
        }

        let picked = chosenEvents()
        let est = picked.isEmpty ? 0 : estimateTokens(formatExportPayload(picked, resumeOnly: false).count)
        let stageText = stagedIds.isEmpty
            ? L10n.t("\(picked.count) selected · ~\(formatTokenCount(est)) tokens", "\(picked.count) sél. · ~\(formatTokenCount(est)) tokens")
            : L10n.t("\(stagedIds.count) staged · ~\(formatTokenCount(est)) tokens", "\(stagedIds.count) cochés · ~\(formatTokenCount(est)) tokens")
        stagedBadge.stringValue = stageText
        copyResumeBtn.isEnabled = !picked.isEmpty
        copyFullBtn.isEnabled = !picked.isEmpty
    }

    private func copySelected(resumeOnly: Bool) {
        let picked = chosenEvents()
        guard !picked.isEmpty else { return }
        let payload = formatExportPayload(picked, resumeOnly: resumeOnly)
        writeDumpToPasteboard(text: payload, imageURLs: [])
        let tokens = estimateTokens(payload.count)
        hidePanel()
        onCopied?(picked.count, tokens)
    }

    @objc private func copyFullTriggered() {
        copySelected(resumeOnly: false)
    }

    @objc private func onCheckboxClicked(_ sender: NSButton) {
        let r = sender.tag
        guard r >= 0 && r < rows.count, case .event(let ev) = rows[r] else { return }
        if sender.state == .on { stagedIds.insert(ev.id) } else { stagedIds.remove(ev.id) }
        updatePreviewAndBadge()
    }

    // MARK: NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        return rows.count
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .dayHeader = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .dayHeader: return 24
        case .event:     return 50
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updatePreviewAndBadge()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < rows.count else { return nil }
        let cell = NSTableCellView()

        switch rows[row] {
        case .dayHeader(let label):
            let lbl = NSTextField(labelWithString: label)
            lbl.translatesAutoresizingMaskIntoConstraints = false
            lbl.font = NSFont.systemFont(ofSize: 11, weight: .bold)
            lbl.textColor = .secondaryLabelColor
            cell.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                lbl.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell

        case .event(let ev):
            let rowStack = NSStackView()
            rowStack.translatesAutoresizingMaskIntoConstraints = false
            rowStack.orientation = .horizontal
            rowStack.alignment = .centerY
            rowStack.spacing = 8

            let chk = NSButton(checkboxWithTitle: "", target: self, action: #selector(onCheckboxClicked(_:)))
            chk.tag = row
            chk.state = stagedIds.contains(ev.id) ? .on : .off
            rowStack.addArrangedSubview(chk)

            let statusColor: NSColor = {
                switch ev.status {
                case "written": return .systemGreen
                case "copied":  return .systemPurple
                case "error":   return .systemRed
                case "dry-run": return .systemTeal
                case "ignored": return .systemOrange
                default:        return .secondaryLabelColor
                }
            }()

            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.5
            dot.layer?.backgroundColor = statusColor.cgColor
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
            rowStack.addArrangedSubview(dot)

            let infoStack = NSStackView()
            infoStack.orientation = .vertical
            infoStack.alignment = .leading
            infoStack.spacing = 1
            infoStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

            let topLbl = NSTextField(labelWithString: ev.summary)
            topLbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            topLbl.lineBreakMode = .byTruncatingTail
            topLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            infoStack.addArrangedSubview(topLbl)

            let resumeTag = eventHasResume(ev) ? " · resume" : ""
            let subLbl = NSTextField(labelWithString: "\(Self.timeFmt.string(from: ev.timestamp)) · \(ev.projectName) · \(ev.sourceApp)\(resumeTag)")
            subLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            subLbl.textColor = .secondaryLabelColor
            subLbl.lineBreakMode = .byTruncatingTail
            infoStack.addArrangedSubview(subLbl)

            rowStack.addArrangedSubview(infoStack)
            cell.addSubview(rowStack)
            NSLayoutConstraint.activate([
                rowStack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                rowStack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                rowStack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }
    }
}
