import Foundation
import AppKit
import UniformTypeIdentifiers
import Carbon
import QuartzCore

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
