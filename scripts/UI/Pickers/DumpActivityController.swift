import Foundation
import AppKit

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

    private static let baseFont = NSFont.systemFont(ofSize: 12, weight: .regular)
    private static let boldFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private static let secFont = NSFont.systemFont(ofSize: 10.5, weight: .bold)
    private static let monoFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private static let monoBold = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)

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
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 540),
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
        panel.minSize = NSSize(width: 720, height: 400)
        panel.center()

        // Fast opaque-tinted surface (avoids expensive WindowServer behind-window blur compositing)
        let shell = NSView(frame: panel.contentView!.bounds)
        shell.wantsLayer = true
        shell.layer?.cornerRadius = 14
        shell.layer?.masksToBounds = true
        shell.layer?.borderWidth = 0.75
        shell.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
        shell.layer?.backgroundColor = (isLightThemeActive()
            ? NSColor(srgbRed: 0.96, green: 0.965, blue: 0.98, alpha: 0.98)
            : NSColor(srgbRed: 0.11, green: 0.115, blue: 0.125, alpha: 0.98)).cgColor
        shell.autoresizingMask = [.width, .height]

        let rootStack = NSStackView(frame: shell.bounds)
        rootStack.orientation = .vertical
        rootStack.spacing = 10
        rootStack.edgeInsets = NSEdgeInsets(top: 30, left: 18, bottom: 14, right: 18)
        rootStack.autoresizingMask = [.width, .height]

        // 1. Search bar
        let searchBox = NSBox()
        searchBox.boxType = .custom
        searchBox.cornerRadius = 9
        searchBox.fillColor = NSColor.labelColor.withAlphaComponent(isLightThemeActive() ? 0.045 : 0.07)
        searchBox.borderColor = NSColor.labelColor.withAlphaComponent(0.10)
        searchBox.borderWidth = 0.75
        searchBox.translatesAutoresizingMaskIntoConstraints = false

        let sStack = NSStackView()
        sStack.orientation = .horizontal
        sStack.spacing = 8
        sStack.alignment = .centerY
        sStack.edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)

        if let ico = makeSymbol("magnifyingglass", pointSize: 13.5, weight: .semibold, color: .secondaryLabelColor) {
            sStack.addArrangedSubview(NSImageView(image: ico))
        }

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 14.5, weight: .regular)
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
        searchBox.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -36).isActive = true

        // 2. Filters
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

        let hintLbl = NSTextField(labelWithString: L10n.t("↑↓ nav · Space stage · ⏎ copy · Esc close", "↑↓ nav · Espace cocher · ⏎ copier · Échap fermer"))
        hintLbl.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        hintLbl.textColor = .tertiaryLabelColor
        filterRow.addArrangedSubview(hintLbl)

        rootStack.addArrangedSubview(filterRow)
        filterRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -36).isActive = true

        // 3. SplitView
        splitView = NSSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false

        let leftPane = NSBox()
        leftPane.boxType = .custom
        leftPane.cornerRadius = 10
        leftPane.borderWidth = 0.75
        leftPane.borderColor = NSColor.labelColor.withAlphaComponent(0.08)
        leftPane.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(isLightThemeActive() ? 0.65 : 0.35)
        leftPane.contentViewMargins = .zero

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        tableView = NSTableView()
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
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
        rightPane.cornerRadius = 10
        rightPane.borderWidth = 0.75
        rightPane.borderColor = NSColor.labelColor.withAlphaComponent(0.08)
        rightPane.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(isLightThemeActive() ? 0.65 : 0.35)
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
        previewTextView.textContainerInset = NSSize(width: 12, height: 10)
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
                pHdr.topAnchor.constraint(equalTo: rc.topAnchor, constant: 9),
                pHdr.leadingAnchor.constraint(equalTo: rc.leadingAnchor, constant: 12),
                pHdr.trailingAnchor.constraint(equalTo: rc.trailingAnchor, constant: -12),

                pSep.topAnchor.constraint(equalTo: pHdr.bottomAnchor, constant: 8),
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
        splitView.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -36).isActive = true
        splitView.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        splitView.setContentHuggingPriority(.defaultLow, for: .vertical)

        // 4. Footer
        let footSep = NSBox()
        footSep.boxType = .separator
        footSep.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(footSep)
        footSep.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -36).isActive = true

        let footRow = NSStackView()
        footRow.orientation = .horizontal
        footRow.alignment = .centerY
        footRow.spacing = 8

        stagedBadge = NSTextField(labelWithString: "")
        stagedBadge.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        stagedBadge.textColor = .secondaryLabelColor
        footRow.addArrangedSubview(stagedBadge)

        let bSp = NSView(); bSp.setContentHuggingPriority(.init(1), for: .horizontal)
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
        footRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -36).isActive = true

        shell.addSubview(rootStack)
        panel.contentView = shell
        window = panel

        splitView.setPosition(440, ofDividerAt: 0)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.window.isVisible else { return event }
            switch event.keyCode {
            case 53: // Esc
                self.hidePanel()
                return nil
            case 36, 76: // Return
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
        // Release row data when hidden to keep idle memory near zero
        rows = []
        tableView.reloadData()
        previewTextView.string = ""
        lastPreviewEventId = ""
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
        if ev.actions.contains(where: { $0.kind == "resume" || $0.kind == "audit" }) { return true }
        return ev.rawPreview.range(of: "@@resume", options: .caseInsensitive) != nil
    }

    private func cleanHeadline(for ev: RouterEvent) -> String {
        let meaningful = ev.actions.filter { $0.kind != "resume" && $0.kind != "audit" && $0.kind != "ai" }
        if let first = meaningful.first {
            let shortTarget = first.target.contains("/") ? URL(fileURLWithPath: first.target).lastPathComponent : first.target
            if meaningful.count == 1 {
                return "@@\(first.kind) · \(shortTarget.isEmpty ? first.badge : shortTarget)"
            }
            return "\(shortTarget.isEmpty ? "@@\(first.kind)" : shortTarget) +\(meaningful.count - 1)"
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
        let sourceList = EventHistoryStore.shared.events
        let pool = q.isEmpty && seg == 0 ? Array(sourceList.prefix(40)) : sourceList

        var matched: [RouterEvent] = []
        matched.reserveCapacity(40)
        for ev in pool {
            switch seg {
            case 1: if ev.actions.isEmpty || ev.status == "ignored" { continue }
            case 2: if !eventHasResume(ev) { continue }
            case 3: if ev.status != "error" && !ev.actions.contains(where: { !$0.ok }) { continue }
            case 4: if ev.status != "written" && ev.status != "dry-run" { continue }
            case 5: if ev.status != "copied" { continue }
            default: break
            }
            if !q.isEmpty {
                let acts = ev.actions.map { "\($0.kind) \($0.target)" }.joined(separator: " ")
                let hay = "\(ev.projectName) \(ev.sourceApp) \(ev.summary) \(acts)".lowercased()
                if !hay.contains(q) && ev.rawPreview.range(of: q, options: .caseInsensitive) == nil { continue }
            }
            matched.append(ev)
            if matched.count >= 40 { break }
        }

        var grouped: [(String, [RouterEvent])] = []
        for ev in matched {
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
              let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ActivityRowCell else { return }
        cell.applySelectionState(selected: tableView.selectedRow == row, staged: stagedIds.contains(ev.id))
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
            return EventHistoryStore.shared.events.filter { stagedIds.contains($0.id) }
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
            return String(raw[rng.lowerBound...].prefix(1400)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private func buildStyledInspector(_ ev: RouterEvent) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ str: String, font: NSFont, color: NSColor, before: CGFloat = 0, after: CGFloat = 2, indent: CGFloat = 0) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = before
            p.paragraphSpacing = after
            p.lineSpacing = 2
            p.firstLineHeadIndent = indent
            p.headIndent = indent
            out.append(NSAttributedString(string: str, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p]))
        }

        add("\(ev.projectName) · from \(ev.sourceApp) · \(Self.fullFmt.string(from: ev.timestamp))\n", font: NSFont.systemFont(ofSize: 11, weight: .medium), color: .secondaryLabelColor, after: 6)

        if !ev.actions.isEmpty {
            add("ACTIONS (\(ev.actions.count))\n", font: Self.secFont, color: .tertiaryLabelColor, before: 4, after: 4)
            for a in ev.actions {
                add(a.ok ? "✓ " : "✖ ", font: Self.boldFont, color: a.ok ? .systemGreen : .systemRed)
                add("@@\(a.kind)", font: Self.monoBold, color: .labelColor)
                if !a.target.isEmpty { add("  \(a.target)", font: Self.baseFont, color: .labelColor) }
                add("\n", font: Self.baseFont, color: .labelColor, after: 1)

                let cleanDetail = a.detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanDetail.isEmpty {
                    let shortDet = cleanDetail.components(separatedBy: "\n").prefix(2).joined(separator: " ")
                    add("\(String(shortDet.prefix(160)))\n", font: NSFont.systemFont(ofSize: 11), color: a.ok ? .secondaryLabelColor : .systemRed, after: 3, indent: 14)
                }
                if let ch = a.changes.first, !ch.after.isEmpty && a.kind != "replace" {
                    let snip = ch.after.components(separatedBy: "\n").prefix(3).joined(separator: "\n")
                    let clip = snip.count > 200 ? String(snip.prefix(200)) + "…" : snip
                    add("\(clip)\n", font: Self.monoFont, color: .secondaryLabelColor, after: 4, indent: 14)
                }
            }
        } else {
            add("\(ev.summary)\n", font: Self.baseFont, color: .secondaryLabelColor, after: 6)
        }

        let resume = extractResumeSnippet(from: ev.rawPreview)
        if !resume.isEmpty {
            add("\nRESUME & AUDIT\n", font: Self.secFont, color: .systemPurple, before: 6, after: 4)
            add("\(resume)\n", font: Self.monoFont, color: .labelColor, after: 4, indent: 8)
        } else if !ev.rawPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add("\nRAW PAYLOAD\n", font: Self.secFont, color: .tertiaryLabelColor, before: 6, after: 4)
            let clipped = ev.rawPreview.count > 900 ? String(ev.rawPreview.prefix(900)) + "\n…" : ev.rawPreview
            add("\(clipped)\n", font: Self.monoFont, color: .secondaryLabelColor, after: 4, indent: 8)
        }
        return out
    }

    private func formatExportPayload(_ list: [RouterEvent], resumeOnly: Bool) -> String {
        var chunks: [String] = [
            resumeOnly ? "# ACTIVITY RESUME (\(list.count) item(s))" : "# ACTIVITY EXPORT (\(list.count) item(s))",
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
        let approxChars = picked.reduce(0) { $0 + $1.summary.count + ($1.actions.count * 80) + min(1200, $1.rawPreview.count) }
        let est = estimateTokens(approxChars)
        stagedBadge.stringValue = stagedIds.isEmpty
            ? L10n.t("\(picked.count) selected · ~\(formatTokenCount(est)) tokens", "\(picked.count) sél. · ~\(formatTokenCount(est)) tokens")
            : L10n.t("\(stagedIds.count) staged · ~\(formatTokenCount(est)) tokens", "\(stagedIds.count) cochés · ~\(formatTokenCount(est)) tokens")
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
        case .dayHeader: return 24
        case .event:     return 50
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
        switch rows[row] {
        case .dayHeader(let label, let count):
            let id = NSUserInterfaceItemIdentifier("dayHdrCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let c = NSTableCellView()
                c.identifier = id
                let lbl = NSTextField(labelWithString: "")
                lbl.identifier = NSUserInterfaceItemIdentifier("hdrLbl")
                lbl.translatesAutoresizingMaskIntoConstraints = false
                lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
                lbl.textColor = .tertiaryLabelColor
                c.addSubview(lbl)
                NSLayoutConstraint.activate([
                    lbl.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 10),
                    lbl.centerYAnchor.constraint(equalTo: c.centerYAnchor, constant: 2)
                ])
                return c
            }()
            if let lbl = cell.subviews.first(where: { $0.identifier?.rawValue == "hdrLbl" }) as? NSTextField {
                lbl.stringValue = "\(label) · \(count)"
            }
            return cell

        case .event(let ev):
            let id = NSUserInterfaceItemIdentifier("actEvtCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? ActivityRowCell) ?? {
                let c = ActivityRowCell(target: self, checkboxAction: #selector(onCheckboxClicked(_:)))
                c.identifier = id
                return c
            }()
            let st = statusStyle(for: ev.status)
            let resumePart = eventHasResume(ev) ? " · resume" : ""
            cell.configure(
                row: row,
                headline: cleanHeadline(for: ev),
                subtitle: "\(Self.timeFmt.string(from: ev.timestamp)) · \(ev.projectName) · \(ev.sourceApp)\(resumePart)",
                pillText: compactPillText(for: ev),
                statusColor: st.color,
                selected: tableView.selectedRow == row,
                staged: stagedIds.contains(ev.id)
            )
            return cell
        }
    }
}

private final class ActivityRowCell: NSTableCellView {
    private let card = NSBox()
    private let chk = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let dot = NSView()
    private let topLbl = NSTextField(labelWithString: "")
    private let subLbl = NSTextField(labelWithString: "")
    private let pill = NSBox()
    private let pillLbl = NSTextField(labelWithString: "")

    init(target: AnyObject?, checkboxAction: Selector) {
        super.init(frame: .zero)

        card.boxType = .custom
        card.cornerRadius = 8
        card.contentViewMargins = .zero
        card.translatesAutoresizingMaskIntoConstraints = false

        chk.target = target
        chk.action = checkboxAction

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 7).isActive = true

        topLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        topLbl.textColor = .labelColor
        topLbl.lineBreakMode = .byTruncatingMiddle
        topLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        subLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        subLbl.textColor = .secondaryLabelColor
        subLbl.lineBreakMode = .byTruncatingTail
        subLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let infoStack = NSStackView(views: [topLbl, subLbl])
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 2
        infoStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        pill.boxType = .custom
        pill.cornerRadius = 5
        pill.borderWidth = 0
        pill.contentViewMargins = .zero
        pillLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
        pillLbl.translatesAutoresizingMaskIntoConstraints = false
        if let pc = pill.contentView {
            pc.addSubview(pillLbl)
            NSLayoutConstraint.activate([
                pillLbl.topAnchor.constraint(equalTo: pc.topAnchor, constant: 2),
                pillLbl.bottomAnchor.constraint(equalTo: pc.bottomAnchor, constant: -2),
                pillLbl.leadingAnchor.constraint(equalTo: pc.leadingAnchor, constant: 6),
                pillLbl.trailingAnchor.constraint(equalTo: pc.trailingAnchor, constant: -6)
            ])
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let rowStack = NSStackView(views: [chk, dot, infoStack, spacer, pill])
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 8

        if let cc = card.contentView {
            cc.addSubview(rowStack)
            NSLayoutConstraint.activate([
                rowStack.leadingAnchor.constraint(equalTo: cc.leadingAnchor, constant: 8),
                rowStack.trailingAnchor.constraint(equalTo: cc.trailingAnchor, constant: -10),
                rowStack.centerYAnchor.constraint(equalTo: cc.centerYAnchor)
            ])
        }

        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(row: Int, headline: String, subtitle: String, pillText: String, statusColor: NSColor, selected: Bool, staged: Bool) {
        chk.tag = row
        chk.state = staged ? .on : .off
        dot.layer?.backgroundColor = statusColor.cgColor
        topLbl.stringValue = headline
        subLbl.stringValue = subtitle
        pill.fillColor = statusColor.withAlphaComponent(0.14)
        pillLbl.stringValue = pillText
        pillLbl.textColor = statusColor
        applySelectionState(selected: selected, staged: staged)
    }

    func applySelectionState(selected: Bool, staged: Bool) {
        chk.state = staged ? .on : .off
        if selected {
            card.fillColor = NSColor.controlAccentColor.withAlphaComponent(isLightThemeActive() ? 0.12 : 0.18)
            card.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.42)
            card.borderWidth = 1
        } else if staged {
            card.fillColor = NSColor.systemPurple.withAlphaComponent(0.08)
            card.borderColor = NSColor.systemPurple.withAlphaComponent(0.28)
            card.borderWidth = 0.75
        } else {
            card.fillColor = .clear
            card.borderColor = .clear
            card.borderWidth = 0
        }
    }
}
