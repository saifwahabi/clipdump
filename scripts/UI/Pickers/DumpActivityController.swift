import Foundation
import AppKit
import QuartzCore

final class DumpActivityController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private enum EntryRow {
        case dayHeader(String, Int)
        case event(RouterEvent)
    }

    var window: DumpSrcPanel!
    private var searchField: NSTextField!
    private var filterSeg: NSSegmentedControl!
    private var splitView: NSSplitView!
    private var tableView: NSTableView!
    private var previewBadgeBox: NSBox!
    private var previewBadgeLbl: NSTextField!
    private var previewTitleLbl: NSTextField!
    private var previewTimeLbl: NSTextField!
    private var previewTextView: NSTextView!
    private var stagedBadge: NSTextField!
    private var copyResumeBtn: ActionButton!
    private var copyFullBtn: ActionButton!

    private var allEvents: [RouterEvent] = []
    private var rows: [EntryRow] = []
    private var stagedIds = Set<String>()
    private var lastSelectedRow: Int = -1
    private var lastPreviewEventId: String = ""
    private var isUpdatingSelection = false
    private var searchWork: DispatchWorkItem?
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
        searchWork?.cancel()
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
    }

    private func setupUI() {
        let panel = DumpSrcPanel(
            contentRect: NSRect(x: 0, y: 0, width: 940, height: 560),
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
        panel.minSize = NSSize(width: 720, height: 420)
        panel.center()

        let glass = NSVisualEffectView(frame: panel.contentView!.bounds)
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 16
        glass.layer?.borderWidth = 0.75
        glass.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]

        let rootStack = NSStackView(frame: glass.bounds)
        rootStack.orientation = .vertical
        rootStack.spacing = 10
        rootStack.edgeInsets = NSEdgeInsets(top: 32, left: 20, bottom: 14, right: 20)
        rootStack.autoresizingMask = [.width, .height]

        // 1. Sleek Spotlight-style Search Bar
        let searchBox = NSBox()
        searchBox.boxType = .custom
        searchBox.cornerRadius = 10
        searchBox.fillColor = NSColor.labelColor.withAlphaComponent(isLightThemeActive() ? 0.045 : 0.07)
        searchBox.borderColor = NSColor.labelColor.withAlphaComponent(0.10)
        searchBox.borderWidth = 0.75
        searchBox.wantsLayer = true
        searchBox.translatesAutoresizingMaskIntoConstraints = false

        let sStack = NSStackView()
        sStack.orientation = .horizontal
        sStack.spacing = 10
        sStack.alignment = .centerY
        sStack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)

        if let ico = makeSymbol("magnifyingglass", pointSize: 14, weight: .semibold, color: .secondaryLabelColor) {
            sStack.addArrangedSubview(NSImageView(image: ico))
        }

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 15, weight: .regular)
        searchField.placeholderString = L10n.t(
            "Search activity, files, @@actions, resume, errors…",
            "Rechercher activité, fichiers, @@actions, résumé, erreurs…"
        )
        searchField.delegate = self
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sStack.addArrangedSubview(searchField)

        let shortcutPill = NSTextField(labelWithString: "⌘⇧A")
        shortcutPill.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        shortcutPill.textColor = .tertiaryLabelColor
        sStack.addArrangedSubview(shortcutPill)

        searchBox.contentView = sStack
        rootStack.addArrangedSubview(searchBox)
        searchBox.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -40).isActive = true

        // 2. Filter Bar
        let filterRow = NSStackView()
        filterRow.orientation = .horizontal
        filterRow.alignment = .centerY
        filterRow.spacing = 10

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
        filterSeg.segmentStyle = .rounded
        filterSeg.selectedSegment = 0
        filterRow.addArrangedSubview(filterSeg)

        let fSp = NSView()
        fSp.setContentHuggingPriority(.init(1), for: .horizontal)
        filterRow.addArrangedSubview(fSp)

        let hintLbl = NSTextField(labelWithString: L10n.t("↑↓ navigate · Space stage · ⏎ copy · Esc close", "↑↓ nav · Espace cocher · ⏎ copier · Échap fermer"))
        hintLbl.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        hintLbl.textColor = .tertiaryLabelColor
        filterRow.addArrangedSubview(hintLbl)

        rootStack.addArrangedSubview(filterRow)
        filterRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -40).isActive = true

        // 3. SplitView: Timeline (left) | Styled Inspector (right)
        splitView = NSSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false

        let leftPane = NSBox()
        leftPane.boxType = .custom
        leftPane.cornerRadius = 11
        leftPane.borderWidth = 0.75
        leftPane.borderColor = NSColor.labelColor.withAlphaComponent(0.08)
        leftPane.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(isLightThemeActive() ? 0.55 : 0.30)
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
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 3)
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
                scroll.topAnchor.constraint(equalTo: lc.topAnchor, constant: 6),
                scroll.leadingAnchor.constraint(equalTo: lc.leadingAnchor, constant: 6),
                scroll.trailingAnchor.constraint(equalTo: lc.trailingAnchor, constant: -6),
                scroll.bottomAnchor.constraint(equalTo: lc.bottomAnchor, constant: -6)
            ])
        }

        // Right Inspector Card
        let rightPane = NSBox()
        rightPane.boxType = .custom
        rightPane.cornerRadius = 11
        rightPane.borderWidth = 0.75
        rightPane.borderColor = NSColor.labelColor.withAlphaComponent(0.08)
        rightPane.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(isLightThemeActive() ? 0.55 : 0.30)
        rightPane.contentViewMargins = .zero

        let pHdr = NSStackView()
        pHdr.translatesAutoresizingMaskIntoConstraints = false
        pHdr.orientation = .horizontal
        pHdr.alignment = .centerY
        pHdr.spacing = 8

        previewBadgeBox = NSBox()
        previewBadgeBox.boxType = .custom
        previewBadgeBox.cornerRadius = 5
        previewBadgeBox.borderWidth = 0
        previewBadgeBox.contentViewMargins = .zero
        previewBadgeBox.fillColor = NSColor.systemBlue.withAlphaComponent(0.16)
        previewBadgeLbl = NSTextField(labelWithString: "IDLE")
        previewBadgeLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .bold)
        previewBadgeLbl.textColor = .systemBlue
        previewBadgeLbl.translatesAutoresizingMaskIntoConstraints = false
        if let bc = previewBadgeBox.contentView {
            bc.addSubview(previewBadgeLbl)
            NSLayoutConstraint.activate([
                previewBadgeLbl.topAnchor.constraint(equalTo: bc.topAnchor, constant: 2),
                previewBadgeLbl.bottomAnchor.constraint(equalTo: bc.bottomAnchor, constant: -2),
                previewBadgeLbl.leadingAnchor.constraint(equalTo: bc.leadingAnchor, constant: 6),
                previewBadgeLbl.trailingAnchor.constraint(equalTo: bc.trailingAnchor, constant: -6)
            ])
        }
        pHdr.addArrangedSubview(previewBadgeBox)

        previewTitleLbl = NSTextField(labelWithString: L10n.t("Inspector", "Inspecteur"))
        previewTitleLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        previewTitleLbl.textColor = .labelColor
        previewTitleLbl.lineBreakMode = .byTruncatingTail
        previewTitleLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        pHdr.addArrangedSubview(previewTitleLbl)

        let phSp = NSView(); phSp.setContentHuggingPriority(.init(1), for: .horizontal)
        pHdr.addArrangedSubview(phSp)

        previewTimeLbl = NSTextField(labelWithString: "")
        previewTimeLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        previewTimeLbl.textColor = .tertiaryLabelColor
        pHdr.addArrangedSubview(previewTimeLbl)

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
        previewTextView.textContainerInset = NSSize(width: 14, height: 12)
        previewTextView.isVerticallyResizable = true
        previewTextView.isHorizontallyResizable = false
        previewTextView.autoresizingMask = [.width]
        previewTextView.textContainer?.widthTracksTextView = true
        pScroll.documentView = previewTextView

        if let rc = rightPane.contentView {
            rc.addSubview(pHdr)
            rc.addSubview(pSep)
            rc.addSubview(pScroll)
            NSLayoutConstraint.activate([
                pHdr.topAnchor.constraint(equalTo: rc.topAnchor, constant: 10),
                pHdr.leadingAnchor.constraint(equalTo: rc.leadingAnchor, constant: 12),
                pHdr.trailingAnchor.constraint(equalTo: rc.trailingAnchor, constant: -12),

                pSep.topAnchor.constraint(equalTo: pHdr.bottomAnchor, constant: 9),
                pSep.leadingAnchor.constraint(equalTo: rc.leadingAnchor),
                pSep.trailingAnchor.constraint(equalTo: rc.trailingAnchor),

                pScroll.topAnchor.constraint(equalTo: pSep.bottomAnchor),
                pScroll.leadingAnchor.constraint(equalTo: rc.leadingAnchor),
                pScroll.trailingAnchor.constraint(equalTo: rc.trailingAnchor),
                pScroll.bottomAnchor.constraint(equalTo: rc.bottomAnchor, constant: -4)
            ])
        }

        splitView.addArrangedSubview(leftPane)
        splitView.addArrangedSubview(rightPane)
        leftPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 290).isActive = true
        rightPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 290).isActive = true

        rootStack.addArrangedSubview(splitView)
        splitView.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -40).isActive = true
        splitView.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        splitView.setContentHuggingPriority(.defaultLow, for: .vertical)

        // 4. Crisp Footer Bar
        let footSep = NSBox()
        footSep.boxType = .separator
        footSep.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(footSep)
        footSep.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -40).isActive = true

        let footRow = NSStackView()
        footRow.orientation = .horizontal
        footRow.alignment = .centerY
        footRow.spacing = 8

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
        footRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -40).isActive = true

        glass.addSubview(rootStack)
        panel.contentView = glass
        window = panel

        DispatchQueue.main.async {
            self.splitView.setPosition(445, ofDividerAt: 0)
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
            case 49: // Space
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
        self.lastSelectedRow = -1
        self.lastPreviewEventId = ""
        self.allEvents = EventHistoryStore.shared.events
        self.searchField.stringValue = ""
        updateFilter()
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(searchField)
    }

    func hidePanel() {
        guard window.isVisible else { return }
        searchWork?.cancel()
        window.orderOut(nil)
        onDismiss?()
    }

    func windowDidResignKey(_ notification: Notification) {
        if window.isVisible {
            hidePanel()
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        searchWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.updateFilter()
        }
        searchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    @objc private func onFilterChanged() {
        updateFilter()
    }

    private func dayLabel(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return L10n.t("TODAY", "AUJOURD'HUI") }
        if cal.isDateInYesterday(date) { return L10n.t("YESTERDAY", "HIER") }
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d"
        return f.string(from: date).uppercased()
    }

    private func statusStyle(for status: String) -> (color: NSColor, label: String) {
        switch status {
        case "written": return (.systemGreen, "WRITTEN")
        case "copied":  return (.systemPurple, "COPIED")
        case "error":   return (.systemRed, "ERROR")
        case "dry-run": return (.systemTeal, "PREVIEW")
        case "ignored": return (.systemOrange, "IGNORED")
        default:        return (.secondaryLabelColor, status.uppercased())
        }
    }

    private func eventHasResume(_ ev: RouterEvent) -> Bool {
        return ev.actions.contains { $0.kind == "resume" || $0.kind == "audit" }
            || ev.rawPreview.lowercased().contains("@@resume")
            || ev.rawPreview.lowercased().contains("@@audit")
    }

    private func cleanHeadline(for ev: RouterEvent) -> String {
        let meaningful = ev.actions.filter { $0.kind != "resume" && $0.kind != "audit" && $0.kind != "ai" }
        if let first = meaningful.first {
            let shortTarget = URL(fileURLWithPath: first.target).lastPathComponent
            let displayTarget = first.target.contains("/") ? shortTarget : first.target
            if meaningful.count == 1 {
                return "@@\(first.kind) · \(displayTarget.isEmpty ? first.badge : displayTarget)"
            }
            return "\(displayTarget.isEmpty ? "@@\(first.kind)" : displayTarget) +\(meaningful.count - 1)"
        }
        return ev.summary
    }

    private func compactPillText(for ev: RouterEvent) -> String {
        if ev.actions.isEmpty { return statusStyle(for: ev.status).label }
        let ok = ev.actions.filter { $0.ok }.count
        let err = ev.actions.count - ok
        return err > 0 ? "\(ok)/\(ev.actions.count) ok" : "\(ok) ok"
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

        var grouped: [(String, [RouterEvent])] = []
        for ev in matching.prefix(60) {
            let d = dayLabel(for: ev.timestamp)
            if let lastIdx = grouped.indices.last, grouped[lastIdx].0 == d {
                grouped[lastIdx].1.append(ev)
            } else {
                grouped.append((d, [ev]))
            }
        }

        var nextRows: [EntryRow] = []
        for (label, list) in grouped {
            nextRows.append(.dayHeader(label, list.count))
            for ev in list { nextRows.append(.event(ev)) }
        }
        isUpdatingSelection = true
        rows = nextRows
        lastSelectedRow = -1
        tableView.reloadData()

        if let firstEventRow = rows.firstIndex(where: { if case .event = $0 { return true }; return false }) {
            tableView.selectRowIndexes(IndexSet(integer: firstEventRow), byExtendingSelection: false)
            lastSelectedRow = firstEventRow
            applyRowStyle(at: firstEventRow)
        }
        isUpdatingSelection = false
        updatePreviewAndBadge()
    }

    private func applyRowStyle(at row: Int) {
        guard row >= 0 && row < rows.count,
              case .event(let ev) = rows[row],
              let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) else { return }
        let isSelected = (tableView.selectedRow == row)
        let isStaged = stagedIds.contains(ev.id)
        if let card = cell.subviews.first(where: { $0.identifier?.rawValue == "rowCard" }) as? NSBox {
            if isSelected {
                card.fillColor = NSColor.controlAccentColor.withAlphaComponent(isLightThemeActive() ? 0.12 : 0.18)
                card.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.42)
                card.borderWidth = 1
            } else if isStaged {
                card.fillColor = NSColor.systemPurple.withAlphaComponent(0.08)
                card.borderColor = NSColor.systemPurple.withAlphaComponent(0.28)
                card.borderWidth = 0.75
            } else {
                card.fillColor = .clear
                card.borderColor = .clear
                card.borderWidth = 0
            }
            if let chk = card.contentView?.subviews.first?.subviews.first(where: { $0 is NSButton }) as? NSButton {
                chk.state = isStaged ? .on : .off
            }
        }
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
                return
            }
        }
    }

    private func toggleStagedSelection() {
        let r = tableView.selectedRow
        guard r >= 0 && r < rows.count, case .event(let ev) = rows[r] else { return }
        if stagedIds.contains(ev.id) { stagedIds.remove(ev.id) } else { stagedIds.insert(ev.id) }
        applyRowStyle(at: r)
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

    private func extractResumeSnippet(from raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        if let rng = raw.range(of: "## @@resume", options: .caseInsensitive) ?? raw.range(of: "@@resume", options: .caseInsensitive) {
            return String(raw[rng.lowerBound...].prefix(1600)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private func buildStyledInspector(_ ev: RouterEvent) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let baseFont = NSFont.systemFont(ofSize: 12, weight: .regular)
        let boldFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let secFont = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        let monoFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let monoBold = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)

        func add(_ str: String, font: NSFont, color: NSColor, spacingBefore: CGFloat = 0, spacingAfter: CGFloat = 2, indent: CGFloat = 0) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = spacingBefore
            p.paragraphSpacing = spacingAfter
            p.lineSpacing = 2.5
            p.firstLineHeadIndent = indent
            p.headIndent = indent
            out.append(NSAttributedString(string: str, attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: p
            ]))
        }

        // Metadata line
        add("\(ev.projectName) · from \(ev.sourceApp) · \(Self.fullFmt.string(from: ev.timestamp))\n", font: NSFont.systemFont(ofSize: 11, weight: .medium), color: .secondaryLabelColor, spacingAfter: 6)

        // Actions
        if !ev.actions.isEmpty {
            add("ACTIONS (\(ev.actions.count))\n", font: secFont, color: .tertiaryLabelColor, spacingBefore: 4, spacingAfter: 4)
            for a in ev.actions {
                let mark = a.ok ? "✓ " : "✖ "
                let markColor: NSColor = a.ok ? .systemGreen : .systemRed
                add(mark, font: boldFont, color: markColor)
                add("@@\(a.kind)", font: monoBold, color: .labelColor)
                if !a.target.isEmpty {
                    add("  \(a.target)", font: baseFont, color: .labelColor)
                }
                add("\n", font: baseFont, color: .labelColor, spacingAfter: 1)

                let cleanDetail = a.detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanDetail.isEmpty {
                    let shortDet = cleanDetail.components(separatedBy: "\n").prefix(2).joined(separator: " ")
                    add("\(String(shortDet.prefix(160)))\n", font: NSFont.systemFont(ofSize: 11), color: a.ok ? .secondaryLabelColor : .systemRed, spacingAfter: 3, indent: 16)
                }
                if let ch = a.changes.first, !ch.after.isEmpty && a.kind != "replace" {
                    let snip = ch.after.components(separatedBy: "\n").prefix(3).joined(separator: "\n")
                    let clip = snip.count > 220 ? String(snip.prefix(220)) + "…" : snip
                    add("\(clip)\n", font: monoFont, color: .secondaryLabelColor, spacingAfter: 4, indent: 16)
                }
            }
        } else {
            add("\(ev.summary)\n", font: baseFont, color: .secondaryLabelColor, spacingAfter: 8)
        }

        // Dedicated Resume section
        let resume = extractResumeSnippet(from: ev.rawPreview)
        if !resume.isEmpty {
            add("\nRESUME & AUDIT\n", font: secFont, color: .systemPurple, spacingBefore: 6, spacingAfter: 4)
            add("\(resume)\n", font: monoFont, color: .labelColor, spacingAfter: 6, indent: 8)
        } else if !ev.rawPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add("\nRAW PAYLOAD\n", font: secFont, color: .tertiaryLabelColor, spacingBefore: 6, spacingAfter: 4)
            let clipped = ev.rawPreview.count > 1200 ? String(ev.rawPreview.prefix(1200)) + "\n…" : ev.rawPreview
            add("\(clipped)\n", font: monoFont, color: .secondaryLabelColor, spacingAfter: 4, indent: 8)
        }

        return out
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
                let res = extractResumeSnippet(from: ev.rawPreview)
                if !res.isEmpty { rLines.append("\n\(res)") }
                chunks.append(rLines.joined(separator: "\n"))
            } else {
                var body = ["## [\(stamp)] \(ev.projectName) · \(ev.status.uppercased()) · from \(ev.sourceApp)"]
                for a in ev.actions {
                    body.append("- \(a.ok ? "✓" : "✖") `@@\(a.kind)` `\(a.target)` — \(a.detail)")
                }
                if !ev.rawPreview.isEmpty {
                    body.append("\n```markdown\n\(String(ev.rawPreview.prefix(4000)))\n```")
                }
                chunks.append(body.joined(separator: "\n"))
            }
        }
        return chunks.joined(separator: "\n\n")
    }

    private func updatePreviewAndBadge() {
        let r = tableView.selectedRow
        if r >= 0 && r < rows.count, case .event(let ev) = rows[r] {
            if ev.id != lastPreviewEventId {
                lastPreviewEventId = ev.id
                let st = statusStyle(for: ev.status)
                previewBadgeBox.fillColor = st.color.withAlphaComponent(0.16)
                previewBadgeLbl.stringValue = st.label
                previewBadgeLbl.textColor = st.color
                previewTitleLbl.stringValue = cleanHeadline(for: ev)
                previewTimeLbl.stringValue = Self.timeFmt.string(from: ev.timestamp)
                let attr = buildStyledInspector(ev)
                previewTextView.textStorage?.beginEditing()
                previewTextView.textStorage?.setAttributedString(attr)
                previewTextView.textStorage?.endEditing()
                previewTextView.scrollToBeginningOfDocument(nil)
            }
        } else if !lastPreviewEventId.isEmpty {
            lastPreviewEventId = ""
            previewBadgeBox.fillColor = NSColor.labelColor.withAlphaComponent(0.08)
            previewBadgeLbl.stringValue = "NONE"
            previewBadgeLbl.textColor = .secondaryLabelColor
            previewTitleLbl.stringValue = L10n.t("Select an activity item", "Sélectionnez une activité")
            previewTimeLbl.stringValue = ""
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
        applyRowStyle(at: r)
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
        case .dayHeader: return 26
        case .event:     return 52
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingSelection else { return }
        let old = lastSelectedRow
        let new = tableView.selectedRow
        lastSelectedRow = new
        if old >= 0 && old != new { applyRowStyle(at: old) }
        if new >= 0 { applyRowStyle(at: new) }
        updatePreviewAndBadge()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < rows.count else { return nil }
        let cell = NSTableCellView()

        switch rows[row] {
        case .dayHeader(let label, let count):
            let lbl = NSTextField(labelWithString: "\(label) · \(count)")
            lbl.translatesAutoresizingMaskIntoConstraints = false
            lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
            lbl.textColor = .tertiaryLabelColor
            cell.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                lbl.centerYAnchor.constraint(equalTo: cell.centerYAnchor, constant: 2)
            ])
            return cell

        case .event(let ev):
            let isSelected = (tableView.selectedRow == row)
            let isStaged = stagedIds.contains(ev.id)
            let st = statusStyle(for: ev.status)

            let card = NSBox()
            card.identifier = NSUserInterfaceItemIdentifier("rowCard")
            card.boxType = .custom
            card.cornerRadius = 8
            card.contentViewMargins = .zero
            card.translatesAutoresizingMaskIntoConstraints = false
            if isSelected {
                card.fillColor = NSColor.controlAccentColor.withAlphaComponent(isLightThemeActive() ? 0.12 : 0.18)
                card.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.42)
                card.borderWidth = 1
            } else if isStaged {
                card.fillColor = NSColor.systemPurple.withAlphaComponent(0.08)
                card.borderColor = NSColor.systemPurple.withAlphaComponent(0.28)
                card.borderWidth = 0.75
            } else {
                card.fillColor = .clear
                card.borderColor = .clear
                card.borderWidth = 0
            }

            let rowStack = NSStackView()
            rowStack.translatesAutoresizingMaskIntoConstraints = false
            rowStack.orientation = .horizontal
            rowStack.alignment = .centerY
            rowStack.spacing = 8

            let chk = NSButton(checkboxWithTitle: "", target: self, action: #selector(onCheckboxClicked(_:)))
            chk.state = isStaged ? .on : .off
            chk.tag = row
            rowStack.addArrangedSubview(chk)

            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.5
            dot.layer?.backgroundColor = st.color.cgColor
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
            rowStack.addArrangedSubview(dot)

            let infoStack = NSStackView()
            infoStack.orientation = .vertical
            infoStack.alignment = .leading
            infoStack.spacing = 2
            infoStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

            let topLbl = NSTextField(labelWithString: cleanHeadline(for: ev))
            topLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            topLbl.textColor = .labelColor
            topLbl.lineBreakMode = .byTruncatingMiddle
            topLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            infoStack.addArrangedSubview(topLbl)

            let resumePart = eventHasResume(ev) ? " · resume" : ""
            let subLbl = NSTextField(labelWithString: "\(Self.timeFmt.string(from: ev.timestamp)) · \(ev.projectName) · \(ev.sourceApp)\(resumePart)")
            subLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            subLbl.textColor = .secondaryLabelColor
            subLbl.lineBreakMode = .byTruncatingTail
            infoStack.addArrangedSubview(subLbl)

            rowStack.addArrangedSubview(infoStack)

            let rSp = NSView()
            rSp.setContentHuggingPriority(.init(1), for: .horizontal)
            rowStack.addArrangedSubview(rSp)

            let pill = NSBox()
            pill.boxType = .custom
            pill.cornerRadius = 5
            pill.borderWidth = 0
            pill.contentViewMargins = .zero
            pill.fillColor = st.color.withAlphaComponent(0.14)
            let pLbl = NSTextField(labelWithString: compactPillText(for: ev))
            pLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
            pLbl.textColor = st.color
            pLbl.translatesAutoresizingMaskIntoConstraints = false
            if let pc = pill.contentView {
                pc.addSubview(pLbl)
                NSLayoutConstraint.activate([
                    pLbl.topAnchor.constraint(equalTo: pc.topAnchor, constant: 2),
                    pLbl.bottomAnchor.constraint(equalTo: pc.bottomAnchor, constant: -2),
                    pLbl.leadingAnchor.constraint(equalTo: pc.leadingAnchor, constant: 6),
                    pLbl.trailingAnchor.constraint(equalTo: pc.trailingAnchor, constant: -6)
                ])
            }
            rowStack.addArrangedSubview(pill)

            if let cc = card.contentView {
                cc.addSubview(rowStack)
                NSLayoutConstraint.activate([
                    rowStack.leadingAnchor.constraint(equalTo: cc.leadingAnchor, constant: 8),
                    rowStack.trailingAnchor.constraint(equalTo: cc.trailingAnchor, constant: -10),
                    rowStack.centerYAnchor.constraint(equalTo: cc.centerYAnchor)
                ])
            }

            cell.addSubview(card)
            NSLayoutConstraint.activate([
                card.topAnchor.constraint(equalTo: cell.topAnchor, constant: 1),
                card.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -1),
                card.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                card.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4)
            ])
            return cell
        }
    }
}
