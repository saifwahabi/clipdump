import Foundation
import AppKit

final class DumpActivityController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private enum EntryRow {
        case dayHeader(String, Int)
        case event(RouterEvent)
        case empty
    }

    private static let filterSpecs: [(en: String, fr: String)] = [
        ("All", "Tout"),
        ("Actions", "Actions"),
        ("Resumes", "Résumés"),
        ("Errors", "Erreurs"),
        ("Written", "Écrits"),
        ("Copied", "Copiés")
    ]

    var window: DumpSrcPanel!
    private var searchField: NSTextField!
    private var chipButtons: [ActionButton] = []
    private var selectedFilterIndex: Int = 0
    private var splitView: NSSplitView!
    private var tableView: NSTableView!
    private var previewHdrBox: NSBox!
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
    private static let secFont = NSFont.systemFont(ofSize: 10, weight: .bold)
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

    private func makeKeycap(_ text: String) -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 5
        box.borderWidth = 0.75
        box.borderColor = NSColor.labelColor.withAlphaComponent(0.14)
        box.fillColor = NSColor.labelColor.withAlphaComponent(isLightThemeActive() ? 0.05 : 0.08)
        box.contentViewMargins = .zero
        let lbl = NSTextField(labelWithString: text)
        lbl.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
        lbl.textColor = .secondaryLabelColor
        lbl.translatesAutoresizingMaskIntoConstraints = false
        if let bc = box.contentView {
            bc.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.topAnchor.constraint(equalTo: bc.topAnchor, constant: 2),
                lbl.bottomAnchor.constraint(equalTo: bc.bottomAnchor, constant: -2),
                lbl.leadingAnchor.constraint(equalTo: bc.leadingAnchor, constant: 5),
                lbl.trailingAnchor.constraint(equalTo: bc.trailingAnchor, constant: -5)
            ])
        }
        return box
    }

    private func updateChipAppearance() {
        let light = isLightThemeActive()
        for (idx, btn) in chipButtons.enumerated() {
            let active = (idx == selectedFilterIndex)
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 7
            btn.layer?.borderWidth = active ? 0.9 : 0.6
            if active {
                btn.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(light ? 0.14 : 0.22).cgColor
                btn.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.45).cgColor
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                    .foregroundColor: NSColor.controlAccentColor
                ]
                btn.attributedTitle = NSAttributedString(string: btn.title, attributes: attrs)
            } else {
                btn.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(light ? 0.035 : 0.055).cgColor
                btn.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                btn.attributedTitle = NSAttributedString(string: btn.title, attributes: attrs)
            }
        }
    }

    private func setupUI() {
        let light = isLightThemeActive()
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

        // Fast opaque surface (0 WindowServer behind-window blur overhead)
        let shell = NSView(frame: panel.contentView!.bounds)
        shell.wantsLayer = true
        shell.layer?.cornerRadius = 16
        shell.layer?.masksToBounds = true
        shell.layer?.borderWidth = 0.75
        shell.layer?.borderColor = NSColor.labelColor.withAlphaComponent(light ? 0.14 : 0.15).cgColor
        shell.layer?.backgroundColor = (light
            ? NSColor(srgbRed: 0.965, green: 0.97, blue: 0.985, alpha: 0.99)
            : NSColor(srgbRed: 0.095, green: 0.098, blue: 0.112, alpha: 0.99)).cgColor
        shell.autoresizingMask = [.width, .height]

        let rootStack = NSStackView(frame: shell.bounds)
        rootStack.orientation = .vertical
        rootStack.spacing = 11
        rootStack.edgeInsets = NSEdgeInsets(top: 32, left: 20, bottom: 14, right: 20)
        rootStack.autoresizingMask = [.width, .height]

        // 1. Search Bar
        let searchBox = NSBox()
        searchBox.boxType = .custom
        searchBox.cornerRadius = 10
        searchBox.fillColor = light
            ? NSColor.white.withAlphaComponent(0.95)
            : NSColor.white.withAlphaComponent(0.055)
        searchBox.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.28)
        searchBox.borderWidth = 1.0
        searchBox.contentViewMargins = .zero
        searchBox.translatesAutoresizingMaskIntoConstraints = false

        let sStack = NSStackView()
        sStack.orientation = .horizontal
        sStack.spacing = 10
        sStack.alignment = .centerY
        sStack.edgeInsets = NSEdgeInsets(top: 9, left: 13, bottom: 9, right: 11)

        if let ico = makeSymbol("magnifyingglass", pointSize: 14, weight: .semibold, color: .controlAccentColor) {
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

        sStack.addArrangedSubview(makeKeycap("⌘⇧A"))

        searchBox.contentView = sStack
        rootStack.addArrangedSubview(searchBox)
        searchBox.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -40).isActive = true

        // 2. Pill Filter Chips
        let filterRow = NSStackView()
        filterRow.orientation = .horizontal
        filterRow.alignment = .centerY
        filterRow.spacing = 6

        chipButtons = []
        for (idx, spec) in Self.filterSpecs.enumerated() {
            let label = L10n.t(spec.en, spec.fr)
            let btn = ActionButton(title: label, target: nil, action: nil)
            btn.isBordered = false
            btn.contentTintColor = .secondaryLabelColor
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
            btn.widthAnchor.constraint(greaterThanOrEqualToConstant: idx == 0 ? 44 : 62).isActive = true
            btn.onAction = { [weak self] in
                guard let self = self else { return }
                self.selectedFilterIndex = idx
                self.updateChipAppearance()
                self.updateFilter()
            }
            btn.target = btn
            btn.action = #selector(ActionButton.triggerAction)
            chipButtons.append(btn)
            filterRow.addArrangedSubview(btn)
        }
        updateChipAppearance()

        let fSp = NSView()
        fSp.setContentHuggingPriority(.init(1), for: .horizontal)
        filterRow.addArrangedSubview(fSp)

        rootStack.addArrangedSubview(filterRow)
        filterRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -40).isActive = true

        // 3. Split View (Timeline | Styled Inspector)
        splitView = NSSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false

        let leftPane = NSBox()
        leftPane.boxType = .custom
        leftPane.cornerRadius = 11
        leftPane.borderWidth = 0.75
        leftPane.borderColor = NSColor.labelColor.withAlphaComponent(0.08)
        leftPane.fillColor = light
            ? NSColor.white.withAlphaComponent(0.85)
            : NSColor.white.withAlphaComponent(0.035)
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
        rightPane.cornerRadius = 11
        rightPane.borderWidth = 0.75
        rightPane.borderColor = NSColor.labelColor.withAlphaComponent(0.08)
        rightPane.fillColor = light
            ? NSColor.white.withAlphaComponent(0.85)
            : NSColor.white.withAlphaComponent(0.035)
        rightPane.contentViewMargins = .zero

        // Subtle tinted header strip inside Inspector
        previewHdrBox = NSBox()
        previewHdrBox.boxType = .custom
        previewHdrBox.borderWidth = 0
        previewHdrBox.contentViewMargins = .zero
        previewHdrBox.fillColor = NSColor.labelColor.withAlphaComponent(light ? 0.03 : 0.04)
        previewHdrBox.translatesAutoresizingMaskIntoConstraints = false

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
        previewTimeLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        previewTimeLbl.textColor = .tertiaryLabelColor
        pHdr.addArrangedSubview(previewTimeLbl)

        if let hc = previewHdrBox.contentView {
            hc.addSubview(pHdr)
            NSLayoutConstraint.activate([
                pHdr.topAnchor.constraint(equalTo: hc.topAnchor, constant: 9),
                pHdr.bottomAnchor.constraint(equalTo: hc.bottomAnchor, constant: -9),
                pHdr.leadingAnchor.constraint(equalTo: hc.leadingAnchor, constant: 12),
                pHdr.trailingAnchor.constraint(equalTo: hc.trailingAnchor, constant: -12)
            ])
        }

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
            rc.addSubview(previewHdrBox)
            rc.addSubview(pSep)
            rc.addSubview(pScroll)
            NSLayoutConstraint.activate([
                previewHdrBox.topAnchor.constraint(equalTo: rc.topAnchor),
                previewHdrBox.leadingAnchor.constraint(equalTo: rc.leadingAnchor),
                previewHdrBox.trailingAnchor.constraint(equalTo: rc.trailingAnchor),

                pSep.topAnchor.constraint(equalTo: previewHdrBox.bottomAnchor),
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
        leftPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        rightPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true

        rootStack.addArrangedSubview(splitView)
        splitView.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -40).isActive = true
        splitView.heightAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        splitView.setContentHuggingPriority(.defaultLow, for: .vertical)

        // 4. Footer with keycap hints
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
        stagedBadge.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        stagedBadge.textColor = .secondaryLabelColor
        footRow.addArrangedSubview(stagedBadge)

        let dotSep = NSTextField(labelWithString: "·")
        dotSep.font = NSFont.systemFont(ofSize: 11.5)
        dotSep.textColor = .tertiaryLabelColor
        footRow.addArrangedSubview(dotSep)

        let kbLbl = NSTextField(labelWithString: L10n.t("Space stage · ⏎ copy · Esc close", "Espace cocher · ⏎ copier · Échap fermer"))
        kbLbl.font = NSFont.systemFont(ofSize: 10.5)
        kbLbl.textColor = .tertiaryLabelColor
        footRow.addArrangedSubview(kbLbl)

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
        footRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -40).isActive = true

        shell.addSubview(rootStack)
        panel.contentView = shell
        window = panel

        splitView.setPosition(445, ofDividerAt: 0)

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
        updateChipAppearance()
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

    private func dayLabel(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return L10n.t("TODAY", "AUJOURD'HUI") }
        if cal.isDateInYesterday(date) { return L10n.t("YESTERDAY", "HIER") }
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d"
        return f.string(from: date).uppercased()
    }

    private func statusStyle(for status: String) -> (color: NSColor, label: String, symbol: String) {
        switch status {
        case "written": return (.systemGreen, "WRITTEN", "checkmark")
        case "copied":  return (.systemPurple, "COPIED", "doc.on.doc")
        case "error":   return (.systemRed, "ERROR", "exclamationmark")
        case "dry-run": return (.systemTeal, "PREVIEW", "eye")
        case "ignored": return (.systemOrange, "IGNORED", "minus")
        default:        return (.secondaryLabelColor, status.uppercased(), "circle.fill")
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
                return displayOrFallback(shortTarget, fallback: "@@\(first.kind)")
            }
            return "\(displayOrFallback(shortTarget, fallback: "@@\(first.kind)")) +\(meaningful.count - 1)"
        }
        return ev.summary
    }

    private func displayOrFallback(_ s: String, fallback: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : t
    }

    private func compactPillText(for ev: RouterEvent) -> String {
        if ev.actions.isEmpty { return statusStyle(for: ev.status).label }
        let ok = ev.actions.filter { $0.ok }.count
        let err = ev.actions.count - ok
        return err > 0 ? "\(ok)/\(ev.actions.count)" : "\(ok) ok"
    }

    private func updateFilter() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let seg = selectedFilterIndex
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
            return String(raw[rng.lowerBound...].prefix(1400)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private func buildStyledInspector(_ ev: RouterEvent) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let tagBg = NSColor.labelColor.withAlphaComponent(isLightThemeActive() ? 0.065 : 0.11)

        func add(_ str: String, font: NSFont, color: NSColor, bg: NSColor? = nil, before: CGFloat = 0, after: CGFloat = 2, indent: CGFloat = 0) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = before
            p.paragraphSpacing = after
            p.lineSpacing = 2.5
            p.firstLineHeadIndent = indent
            p.headIndent = indent
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: p]
            if let b = bg { attrs[.backgroundColor] = b }
            out.append(NSAttributedString(string: str, attributes: attrs))
        }

        add("\(ev.projectName)  ·  from \(ev.sourceApp)  ·  \(Self.fullFmt.string(from: ev.timestamp))\n", font: NSFont.systemFont(ofSize: 11, weight: .medium), color: .secondaryLabelColor, after: 10)

        if !ev.actions.isEmpty {
            add("ACTIONS  (\(ev.actions.count))\n", font: Self.secFont, color: .tertiaryLabelColor, before: 2, after: 5)
            for a in ev.actions {
                add(a.ok ? "✓ " : "✖ ", font: Self.boldFont, color: a.ok ? .systemGreen : .systemRed)
                add(" @@\(a.kind) ", font: Self.monoBold, color: .labelColor, bg: tagBg)
                if !a.target.isEmpty { add("  \(a.target)", font: Self.baseFont, color: .labelColor) }
                add("\n", font: Self.baseFont, color: .labelColor, after: 2)

                let cleanDetail = a.detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanDetail.isEmpty {
                    let shortDet = cleanDetail.components(separatedBy: "\n").prefix(2).joined(separator: " ")
                    add("\(String(shortDet.prefix(160)))\n", font: NSFont.systemFont(ofSize: 11), color: a.ok ? .secondaryLabelColor : .systemRed, after: 4, indent: 16)
                }
                if let ch = a.changes.first, !ch.after.isEmpty && a.kind != "replace" {
                    let snip = ch.after.components(separatedBy: "\n").prefix(3).joined(separator: "\n")
                    let clip = snip.count > 200 ? String(snip.prefix(200)) + "…" : snip
                    add("\(clip)\n", font: Self.monoFont, color: .secondaryLabelColor, bg: NSColor.labelColor.withAlphaComponent(0.045), after: 5, indent: 16)
                }
            }
        } else {
            add("\(ev.summary)\n", font: Self.baseFont, color: .secondaryLabelColor, after: 8)
        }

        let resume = extractResumeSnippet(from: ev.rawPreview)
        if !resume.isEmpty {
            add("\nRESUME & AUDIT\n", font: Self.secFont, color: .systemPurple, before: 8, after: 4)
            add("\(resume)\n", font: Self.monoFont, color: .labelColor, bg: NSColor.systemPurple.withAlphaComponent(0.06), after: 4, indent: 8)
        } else if !ev.rawPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add("\nRAW PAYLOAD\n", font: Self.secFont, color: .tertiaryLabelColor, before: 8, after: 4)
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
            previewTitleLbl.stringValue = L10n.t("No item selected", "Aucune sélection")
            previewTimeLbl.stringValue = ""
            previewTextView.string = ""
        }

        let picked = chosenEvents()
        let approxChars = picked.reduce(0) { $0 + $1.summary.count + ($1.actions.count * 80) + min(1200, $1.rawPreview.count) }
        let est = estimateTokens(approxChars)
        stagedBadge.stringValue = stagedIds.isEmpty
            ? L10n.t("\(picked.count) selected · ~\(formatTokenCount(est)) tok", "\(picked.count) sél. · ~\(formatTokenCount(est)) tok")
            : L10n.t("\(stagedIds.count) staged · ~\(formatTokenCount(est)) tok", "\(stagedIds.count) cochés · ~\(formatTokenCount(est)) tok")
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
        if case .event = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .dayHeader: return 24
        case .empty:     return 120
        case .event:     return 54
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
            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .centerX
            stack.spacing = 6
            stack.translatesAutoresizingMaskIntoConstraints = false
            if let sym = makeSymbol("magnifyingglass", pointSize: 22, weight: .regular, color: .tertiaryLabelColor) {
                stack.addArrangedSubview(NSImageView(image: sym))
            }
            let lbl = NSTextField(labelWithString: L10n.t("No matching activity", "Aucune activité correspondante"))
            lbl.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            lbl.textColor = .secondaryLabelColor
            stack.addArrangedSubview(lbl)
            cell.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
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
                lbl.font = NSFont.systemFont(ofSize: 10, weight: .bold)
                lbl.textColor = .tertiaryLabelColor
                c.addSubview(lbl)
                NSLayoutConstraint.activate([
                    lbl.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 12),
                    lbl.centerYAnchor.constraint(equalTo: c.centerYAnchor, constant: 3)
                ])
                return c
            }()
            if let lbl = cell.subviews.first(where: { $0.identifier?.rawValue == "hdrLbl" }) as? NSTextField {
                lbl.stringValue = "\(label)  ·  \(count)"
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
                timeText: Self.timeFmt.string(from: ev.timestamp),
                metaText: "\(ev.projectName) · \(ev.sourceApp)",
                hasResume: eventHasResume(ev),
                pillText: compactPillText(for: ev),
                statusColor: st.color,
                statusSymbol: st.symbol,
                selected: tableView.selectedRow == row,
                staged: stagedIds.contains(ev.id)
            )
            return cell
        }
    }
}

private final class ActivityRowCell: NSTableCellView {
    private let card = NSBox()
    private let accentBar = NSView()
    private let chk = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let iconBadge = NSBox()
    private let iconView = NSImageView()
    private let topLbl = NSTextField(labelWithString: "")
    private let subLbl = NSTextField(labelWithString: "")
    private let resumePill = NSBox()
    private let pill = NSBox()
    private let pillLbl = NSTextField(labelWithString: "")

    init(target: AnyObject?, checkboxAction: Selector) {
        super.init(frame: .zero)

        card.boxType = .custom
        card.cornerRadius = 8
        card.contentViewMargins = .zero
        card.translatesAutoresizingMaskIntoConstraints = false

        accentBar.wantsLayer = true
        accentBar.layer?.cornerRadius = 1.5
        accentBar.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        accentBar.translatesAutoresizingMaskIntoConstraints = false
        accentBar.isHidden = true

        chk.target = target
        chk.action = checkboxAction

        iconBadge.boxType = .custom
        iconBadge.cornerRadius = 9
        iconBadge.borderWidth = 0
        iconBadge.contentViewMargins = .zero
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.widthAnchor.constraint(equalToConstant: 18).isActive = true
        iconBadge.heightAnchor.constraint(equalToConstant: 18).isActive = true
        iconView.translatesAutoresizingMaskIntoConstraints = false
        if let ic = iconBadge.contentView {
            ic.addSubview(iconView)
            NSLayoutConstraint.activate([
                iconView.centerXAnchor.constraint(equalTo: ic.centerXAnchor),
                iconView.centerYAnchor.constraint(equalTo: ic.centerYAnchor)
            ])
        }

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

        resumePill.boxType = .custom
        resumePill.cornerRadius = 4
        resumePill.borderWidth = 0
        resumePill.contentViewMargins = .zero
        resumePill.fillColor = NSColor.systemPurple.withAlphaComponent(0.14)
        let rLbl = NSTextField(labelWithString: "RES")
        rLbl.font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
        rLbl.textColor = .systemPurple
        rLbl.translatesAutoresizingMaskIntoConstraints = false
        if let rc = resumePill.contentView {
            rc.addSubview(rLbl)
            NSLayoutConstraint.activate([
                rLbl.topAnchor.constraint(equalTo: rc.topAnchor, constant: 2),
                rLbl.bottomAnchor.constraint(equalTo: rc.bottomAnchor, constant: -2),
                rLbl.leadingAnchor.constraint(equalTo: rc.leadingAnchor, constant: 4),
                rLbl.trailingAnchor.constraint(equalTo: rc.trailingAnchor, constant: -4)
            ])
        }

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

        let rowStack = NSStackView(views: [chk, iconBadge, infoStack, spacer, resumePill, pill])
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 8

        if let cc = card.contentView {
            cc.addSubview(accentBar)
            cc.addSubview(rowStack)
            NSLayoutConstraint.activate([
                accentBar.leadingAnchor.constraint(equalTo: cc.leadingAnchor, constant: 2),
                accentBar.topAnchor.constraint(equalTo: cc.topAnchor, constant: 10),
                accentBar.bottomAnchor.constraint(equalTo: cc.bottomAnchor, constant: -10),
                accentBar.widthAnchor.constraint(equalToConstant: 3),

                rowStack.leadingAnchor.constraint(equalTo: cc.leadingAnchor, constant: 10),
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

    func configure(row: Int, headline: String, timeText: String, metaText: String, hasResume: Bool, pillText: String, statusColor: NSColor, statusSymbol: String, selected: Bool, staged: Bool) {
        chk.tag = row
        chk.state = staged ? .on : .off
        iconBadge.fillColor = statusColor.withAlphaComponent(0.16)
        iconView.image = makeSymbol(statusSymbol, pointSize: 9, weight: .bold, color: statusColor)
        topLbl.stringValue = headline
        subLbl.stringValue = "\(timeText)  ·  \(metaText)"
        resumePill.isHidden = !hasResume
        pill.fillColor = statusColor.withAlphaComponent(0.14)
        pillLbl.stringValue = pillText
        pillLbl.textColor = statusColor
        applySelectionState(selected: selected, staged: staged)
    }

    func applySelectionState(selected: Bool, staged: Bool) {
        chk.state = staged ? .on : .off
        accentBar.isHidden = !selected
        if selected {
            card.fillColor = NSColor.controlAccentColor.withAlphaComponent(isLightThemeActive() ? 0.10 : 0.16)
            card.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.32)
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
