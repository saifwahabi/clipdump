import Foundation
import AppKit

final class DumpActivityController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private enum EntryRow {
        case dayHeader(String, Int)
        case event(RouterEvent)
        case empty
    }

    var window: DumpSrcPanel!
    private var searchField: NSTextField!
    private var filterSeg: NSSegmentedControl!
    private var tableView: NSTableView!
    private var previewBadgeBox: NSBox!
    private var previewBadgeLbl: NSTextField!
    private var previewTitleLbl: NSTextField!
    private var previewTimeLbl: NSTextField!
    private var previewMetaLbl: NSTextField!
    private var previewActionsStack: NSStackView!
    private var previewRawBox: NSBox!
    private var previewRawLbl: NSTextField!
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
        panel.minSize = NSSize(width: 720, height: 420)
        panel.center()

        let glass = NSVisualEffectView(frame: panel.contentView!.bounds)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 18
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]

        let rootStack = NSStackView(frame: glass.bounds)
        rootStack.orientation = .vertical
        rootStack.spacing = 12
        rootStack.edgeInsets = NSEdgeInsets(top: 38, left: 22, bottom: 16, right: 22)
        rootStack.autoresizingMask = [.width, .height]

        let searchBox = NSBox()
        searchBox.boxType = .custom
        searchBox.cornerRadius = 11
        searchBox.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.5)
        searchBox.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        searchBox.borderWidth = 1
        searchBox.contentViewMargins = .zero
        searchBox.translatesAutoresizingMaskIntoConstraints = false

        let sStack = NSStackView()
        sStack.orientation = .horizontal
        sStack.spacing = 10
        sStack.alignment = .centerY
        sStack.edgeInsets = NSEdgeInsets(top: 9, left: 14, bottom: 9, right: 14)

        if let ico = makeSymbol("clock.arrow.circlepath", pointSize: 15, weight: .medium, color: .controlAccentColor) {
            sStack.addArrangedSubview(NSImageView(image: ico))
        }

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 15.5, weight: .regular)
        searchField.placeholderString = L10n.t(
            "Search activity, files, actions, resume… (↑/↓ · Space stage · ⏎ copy)",
            "Rechercher activité, fichiers, actions, résumé… (↑/↓ · Espace · ⏎ copier)"
        )
        searchField.delegate = self
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sStack.addArrangedSubview(searchField)

        searchBox.contentView = sStack
        rootStack.addArrangedSubview(searchBox)
        searchBox.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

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

        let hintLbl = NSTextField(labelWithString: L10n.t("Space stage · Esc close", "Espace cocher · Échap fermer"))
        hintLbl.font = NSFont.systemFont(ofSize: 10.5)
        hintLbl.textColor = .tertiaryLabelColor
        filterRow.addArrangedSubview(hintLbl)

        rootStack.addArrangedSubview(filterRow)
        filterRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        let panesRow = NSStackView()
        panesRow.orientation = .horizontal
        panesRow.alignment = .top
        panesRow.distribution = .fillEqually
        panesRow.spacing = 14
        panesRow.translatesAutoresizingMaskIntoConstraints = false

        let leftPane = NSBox()
        leftPane.boxType = .custom
        leftPane.cornerRadius = 12
        leftPane.borderWidth = 0.75
        leftPane.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        leftPane.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.38)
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

        let rightPane = NSBox()
        rightPane.boxType = .custom
        rightPane.cornerRadius = 12
        rightPane.borderWidth = 0.75
        rightPane.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        rightPane.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.38)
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

        previewTitleLbl = NSTextField(labelWithString: L10n.t("Activity Details", "Détails"))
        previewTitleLbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        previewTitleLbl.textColor = .labelColor
        previewTitleLbl.lineBreakMode = .byTruncatingMiddle
        previewTitleLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        pHdr.addArrangedSubview(previewTitleLbl)

        let phSp = NSView(); phSp.setContentHuggingPriority(.init(1), for: .horizontal)
        pHdr.addArrangedSubview(phSp)

        previewTimeLbl = NSTextField(labelWithString: "")
        previewTimeLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        previewTimeLbl.textColor = .tertiaryLabelColor
        pHdr.addArrangedSubview(previewTimeLbl)

        let pSep = NSBox()
        pSep.boxType = .separator
        pSep.translatesAutoresizingMaskIntoConstraints = false

        let pPane = makeScrollableStackPane()
        let pScroll = pPane.scroll
        pScroll.translatesAutoresizingMaskIntoConstraints = false
        previewActionsStack = pPane.stack
        previewActionsStack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 12, right: 12)
        previewActionsStack.spacing = 8

        previewMetaLbl = NSTextField(labelWithString: "")
        previewMetaLbl.font = NSFont.systemFont(ofSize: 11)
        previewMetaLbl.textColor = .secondaryLabelColor

        previewRawBox = NSBox()
        previewRawBox.boxType = .custom
        previewRawBox.cornerRadius = 8
        previewRawBox.borderWidth = 0.5
        previewRawBox.borderColor = NSColor.separatorColor.withAlphaComponent(0.35)
        previewRawBox.fillColor = NSColor.labelColor.withAlphaComponent(0.04)
        previewRawBox.contentViewMargins = .zero
        previewRawLbl = NSTextField(wrappingLabelWithString: "")
        previewRawLbl.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        previewRawLbl.textColor = .secondaryLabelColor
        previewRawLbl.isSelectable = true
        previewRawLbl.translatesAutoresizingMaskIntoConstraints = false
        if let rc = previewRawBox.contentView {
            rc.addSubview(previewRawLbl)
            NSLayoutConstraint.activate([
                previewRawLbl.topAnchor.constraint(equalTo: rc.topAnchor, constant: 8),
                previewRawLbl.leadingAnchor.constraint(equalTo: rc.leadingAnchor, constant: 10),
                previewRawLbl.trailingAnchor.constraint(equalTo: rc.trailingAnchor, constant: -10),
                previewRawLbl.bottomAnchor.constraint(equalTo: rc.bottomAnchor, constant: -8)
            ])
        }

        if let rc = rightPane.contentView {
            rc.addSubview(pHdr)
            rc.addSubview(pSep)
            rc.addSubview(pScroll)
            NSLayoutConstraint.activate([
                pHdr.topAnchor.constraint(equalTo: rc.topAnchor, constant: 10),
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

        panesRow.addArrangedSubview(leftPane)
        panesRow.addArrangedSubview(rightPane)
        leftPane.heightAnchor.constraint(equalTo: panesRow.heightAnchor).isActive = true
        rightPane.heightAnchor.constraint(equalTo: panesRow.heightAnchor).isActive = true

        rootStack.addArrangedSubview(panesRow)
        panesRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true
        panesRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        panesRow.setContentHuggingPriority(.defaultLow, for: .vertical)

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
        footRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -44).isActive = true

        glass.addSubview(rootStack)
        panel.contentView = glass
        window = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.window.isVisible else { return event }
            switch event.keyCode {
            case 53:
                self.hidePanel()
                return nil
            case 36, 76:
                self.copySelected(resumeOnly: false)
                return nil
            case 125:
                self.moveSelection(delta: 1)
                return nil
            case 126:
                self.moveSelection(delta: -1)
                return nil
            case 49:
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
        rows = []
        tableView.reloadData()
        previewActionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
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
        if cal.isDateInToday(date) { return L10n.t("Today", "Aujourd'hui") }
        if cal.isDateInYesterday(date) { return L10n.t("Yesterday", "Hier") }
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d"
        return f.string(from: date)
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

    private func friendlyActionMeta(_ a: RouterEventAction) -> (verb: String, color: NSColor, title: String, subtitle: String) {
        if !a.ok {
            return ("ERROR", .systemRed, friendlyTarget(a.target, fallback: a.kind), cleanDetailLine(a.detail))
        }
        let color: NSColor
        let verb: String
        switch a.kind.lowercased() {
        case "full":            verb = "CREATE";  color = .systemBlue
        case "replace", "insert": verb = "EDIT";  color = .systemBlue
        case "move":            verb = "MOVE";    color = .systemIndigo
        case "delete":          verb = "DELETE";  color = .systemOrange
        case "restore":         verb = "RESTORE"; color = .systemTeal
        case "read", "filetree", "grep": verb = "READ"; color = .systemPurple
        case "command":         verb = "RUN";     color = .systemTeal
        case "terminal":        verb = "TERM";    color = .systemIndigo
        case "git":             verb = "GIT";     color = .systemGreen
        case "resume":          verb = "SUMMARY"; color = .systemPurple
        case "audit":           verb = "AUDIT";   color = .systemOrange
        case "ai":              verb = "MODEL";   color = .secondaryLabelColor
        default:
            if a.kind.hasPrefix("plan") { verb = "PLAN"; color = .systemBlue }
            else if a.kind.hasPrefix("calendar") { verb = "CAL"; color = .systemGreen }
            else if a.kind.hasPrefix("mail") { verb = "MAIL"; color = .systemBlue }
            else if a.kind.hasPrefix("messages") { verb = "MSG"; color = .systemGreen }
            else if a.kind.hasPrefix("reminders") { verb = "REM"; color = .systemOrange }
            else if a.kind.hasPrefix("skill") { verb = "SKILL"; color = .systemPurple }
            else { verb = a.badge; color = .secondaryLabelColor }
        }
        let title = (a.kind == "resume") ? L10n.t("Summary note saved", "Résumé enregistré") : friendlyTarget(a.target, fallback: a.kind)
        return (verb, color, title, cleanDetailLine(a.detail))
    }

    private func friendlyTarget(_ raw: String, fallback: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.lowercased() == "@@resume" { return fallback }
        if t.contains("/") {
            let last = URL(fileURLWithPath: t.components(separatedBy: " [").first ?? t).lastPathComponent
            if !last.isEmpty { return last }
        }
        return t
    }

    private func cleanDetailLine(_ raw: String) -> String {
        let line = raw.components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return line.count > 110 ? String(line.prefix(110)) + "…" : line
    }

    private func eventHasResume(_ ev: RouterEvent) -> Bool {
        if ev.actions.contains(where: { $0.kind == "resume" || $0.kind == "audit" }) { return true }
        return ev.rawPreview.range(of: "@@resume", options: .caseInsensitive) != nil
    }

    private func cleanHeadline(for ev: RouterEvent) -> String {
        let meaningful = ev.actions.filter { $0.kind != "resume" && $0.kind != "audit" && $0.kind != "ai" }
        if let first = meaningful.first {
            let name = friendlyTarget(first.target, fallback: first.kind)
            return meaningful.count == 1 ? name : "\(name) +\(meaningful.count - 1)"
        }
        if ev.summary.hasPrefix("No @@<action> frames") {
            return L10n.t("Regular clipboard copy", "Copie normale")
        }
        return ev.summary
    }

    private func compactPillText(for ev: RouterEvent) -> String {
        if ev.actions.isEmpty { return statusStyle(for: ev.status).label }
        let ok = ev.actions.filter { $0.ok }.count
        let err = ev.actions.count - ok
        return err > 0 ? "\(ok)/\(ev.actions.count)" : "\(ok) ok"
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

        var nextRows: [EntryRow] = []
        if matched.isEmpty {
            nextRows.append(.empty)
        } else {
            var grouped: [(String, [RouterEvent])] = []
            for ev in matched {
                let d = dayLabel(for: ev.timestamp)
                if let lastIdx = grouped.indices.last, grouped[lastIdx].0 == d {
                    grouped[lastIdx].1.append(ev)
                } else {
                    grouped.append((d, [ev]))
                }
            }
            for (label, list) in grouped {
                nextRows.append(.dayHeader(label, list.count))
                for ev in list { nextRows.append(.event(ev)) }
            }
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
            return String(raw[rng.lowerBound...].prefix(1200)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private func makeActionCardView(_ a: RouterEventAction) -> NSBox {
        let meta = friendlyActionMeta(a)
        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 4
        cardStack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 7

        let vBox = NSBox()
        vBox.boxType = .custom
        vBox.cornerRadius = 4
        vBox.borderWidth = 0
        vBox.contentViewMargins = .zero
        vBox.fillColor = meta.color.withAlphaComponent(0.15)
        let vLbl = NSTextField(labelWithString: meta.verb)
        vLbl.font = NSFont.systemFont(ofSize: 9.5, weight: .bold)
        vLbl.textColor = meta.color
        vLbl.translatesAutoresizingMaskIntoConstraints = false
        if let vc = vBox.contentView {
            vc.addSubview(vLbl)
            NSLayoutConstraint.activate([
                vLbl.topAnchor.constraint(equalTo: vc.topAnchor, constant: 2),
                vLbl.bottomAnchor.constraint(equalTo: vc.bottomAnchor, constant: -2),
                vLbl.leadingAnchor.constraint(equalTo: vc.leadingAnchor, constant: 5),
                vLbl.trailingAnchor.constraint(equalTo: vc.trailingAnchor, constant: -5)
            ])
        }
        topRow.addArrangedSubview(vBox)

        let titleLbl = NSTextField(labelWithString: meta.title)
        titleLbl.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLbl.textColor = a.ok ? .labelColor : .systemRed
        titleLbl.lineBreakMode = .byTruncatingMiddle
        titleLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(titleLbl)

        cardStack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -20).isActive = true

        if !meta.subtitle.isEmpty {
            let detLbl = NSTextField(wrappingLabelWithString: meta.subtitle)
            detLbl.font = NSFont.systemFont(ofSize: 11)
            detLbl.textColor = a.ok ? .secondaryLabelColor : .systemRed
            detLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            cardStack.addArrangedSubview(detLbl)
            detLbl.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -20).isActive = true
        }

        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 0.6
        box.borderColor = (a.ok ? NSColor.separatorColor : NSColor.systemRed).withAlphaComponent(0.30)
        box.fillColor = (a.ok ? NSColor.labelColor : NSColor.systemRed).withAlphaComponent(0.04)
        box.contentViewMargins = .zero
        box.translatesAutoresizingMaskIntoConstraints = false
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        if let bc = box.contentView {
            bc.addSubview(cardStack)
            NSLayoutConstraint.activate([
                cardStack.topAnchor.constraint(equalTo: bc.topAnchor),
                cardStack.leadingAnchor.constraint(equalTo: bc.leadingAnchor),
                cardStack.trailingAnchor.constraint(equalTo: bc.trailingAnchor),
                cardStack.bottomAnchor.constraint(equalTo: bc.bottomAnchor)
            ])
        }
        return box
    }

    private func rebuildInspector(for ev: RouterEvent) {
        previewActionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        previewMetaLbl.stringValue = "\(ev.projectName) · from \(ev.sourceApp) · \(Self.fullFmt.string(from: ev.timestamp))"
        previewActionsStack.addArrangedSubview(previewMetaLbl)

        if !ev.actions.isEmpty {
            for a in ev.actions {
                let card = makeActionCardView(a)
                previewActionsStack.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: previewActionsStack.widthAnchor, constant: -24).isActive = true
            }
        } else {
            let lbl = NSTextField(wrappingLabelWithString: ev.summary)
            lbl.font = NSFont.systemFont(ofSize: 12)
            lbl.textColor = .secondaryLabelColor
            previewActionsStack.addArrangedSubview(lbl)
        }

        let resume = extractResumeSnippet(from: ev.rawPreview)
        if !resume.isEmpty {
            let rHdr = NSTextField(labelWithString: L10n.t("Summary", "Résumé"))
            rHdr.font = NSFont.systemFont(ofSize: 11, weight: .bold)
            rHdr.textColor = .systemPurple
            previewActionsStack.addArrangedSubview(rHdr)

            previewRawLbl.stringValue = resume
            previewActionsStack.addArrangedSubview(previewRawBox)
            previewRawBox.widthAnchor.constraint(equalTo: previewActionsStack.widthAnchor, constant: -24).isActive = true
        }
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
                rebuildInspector(for: ev)
            }
        } else if !lastPreviewEventId.isEmpty {
            lastPreviewEventId = ""
            previewBadgeBox.fillColor = NSColor.labelColor.withAlphaComponent(0.08)
            previewBadgeLbl.stringValue = "NONE"
            previewBadgeLbl.textColor = .secondaryLabelColor
            previewTitleLbl.stringValue = L10n.t("Activity Details", "Détails")
            previewTimeLbl.stringValue = ""
            previewActionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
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

    func numberOfRows(in tableView: NSTableView) -> Int {
        return rows.count
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .event = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .dayHeader: return 24
        case .empty:     return 120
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
        switch rows[row] {
        case .empty:
            let cell = NSTableCellView()
            let lbl = NSTextField(labelWithString: L10n.t("No matching activity", "Aucune activité correspondante"))
            lbl.translatesAutoresizingMaskIntoConstraints = false
            lbl.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            lbl.textColor = .secondaryLabelColor
            cell.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                lbl.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell

        case .dayHeader(let label, let count):
            let id = NSUserInterfaceItemIdentifier("dayHdrCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let c = NSTableCellView()
                c.identifier = id
                let lbl = NSTextField(labelWithString: "")
                lbl.identifier = NSUserInterfaceItemIdentifier("hdrLbl")
                lbl.translatesAutoresizingMaskIntoConstraints = false
                lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
                lbl.textColor = .secondaryLabelColor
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
            cell.configure(
                row: row,
                headline: cleanHeadline(for: ev),
                subtitle: "\(Self.timeFmt.string(from: ev.timestamp)) · \(ev.projectName) · \(ev.sourceApp)",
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
        topLbl.setContentHuggingPriority(.init(1), for: .horizontal)

        subLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        subLbl.textColor = .secondaryLabelColor
        subLbl.lineBreakMode = .byTruncatingTail
        subLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        subLbl.setContentHuggingPriority(.init(1), for: .horizontal)

        let infoStack = NSStackView(views: [topLbl, subLbl])
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 2
        infoStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        infoStack.setContentHuggingPriority(.init(1), for: .horizontal)

        pill.boxType = .custom
        pill.cornerRadius = 5
        pill.borderWidth = 0
        pill.contentViewMargins = .zero
        pill.setContentCompressionResistancePriority(.required, for: .horizontal)
        pill.setContentHuggingPriority(.required, for: .horizontal)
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

        let rowStack = NSStackView(views: [chk, dot, infoStack, pill])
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
            card.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.38)
            card.borderWidth = 0.9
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
