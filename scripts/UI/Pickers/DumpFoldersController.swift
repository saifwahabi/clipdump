import Foundation
import AppKit

final class DumpFoldersController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var window: DumpSrcPanel!
    var searchField: NSTextField!
    var statusBadge: NSTextField!
    var tableView: NSTableView!
    var allWorkspaces: [ProjectWorkspace] = []
    var filtered: [ProjectWorkspace] = []
    var onSelected: ((ProjectWorkspace) -> Void)?
    var onAddFolder: (() -> Void)?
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
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 450),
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

        if let ico = makeSymbol("folder.fill", pointSize: 16, weight: .medium, color: .systemOrange) {
            sStack.addArrangedSubview(NSImageView(image: ico))
        }

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 18, weight: .regular)
        searchField.placeholderString = L10n.t(
            "Switch active folder… (↑/↓ · ⏎ switch · ⌘N add folder)",
            "Changer de dossier actif… (↑/↓ · ⏎ activer · ⌘N ajouter)"
        )
        searchField.delegate = self
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sStack.addArrangedSubview(searchField)

        searchBox.contentView = sStack
        rootStack.addArrangedSubview(searchBox)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 668, height: 270))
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
        tableView.doubleAction = #selector(confirmSelection)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folderMain"))
        col.width = 650
        tableView.addTableColumn(col)
        scroll.documentView = tableView
        rootStack.addArrangedSubview(scroll)

        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 12
        bottomRow.alignment = .centerY

        statusBadge = NSTextField(labelWithString: "")
        statusBadge.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
        bottomRow.addArrangedSubview(statusBadge)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bottomRow.addArrangedSubview(spacer)

        let addBtn = NSButton(title: L10n.t("Add Folder…", "Ajouter un dossier…"), target: self, action: #selector(addFolderTriggered))
        addBtn.bezelStyle = .rounded
        bottomRow.addArrangedSubview(addBtn)

        let switchBtn = NSButton(title: L10n.t("Switch Folder (⏎)", "Activer (⏎)"), target: self, action: #selector(confirmSelection))
        switchBtn.bezelStyle = .rounded
        switchBtn.keyEquivalent = "\r"
        bottomRow.addArrangedSubview(switchBtn)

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
            if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "n" {
                self.addFolderTriggered()
                return nil
            }
            if event.keyCode == 125 {
                let maxRow = self.filtered.count - 1
                if maxRow >= 0 {
                    let next = min(maxRow, max(0, self.tableView.selectedRow + 1))
                    self.tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(next)
                    self.updateStatusBadge()
                }
                return nil
            }
            if event.keyCode == 126 {
                let maxRow = self.filtered.count - 1
                if maxRow >= 0 {
                    let prev = max(0, self.tableView.selectedRow - 1)
                    self.tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(prev)
                    self.updateStatusBadge()
                }
                return nil
            }
            if event.keyCode == 36 || (event.modifierFlags.contains(.command) && event.keyCode == 36) {
                self.confirmSelection()
                return nil
            }
            return event
        }
    }

    func show(onSelected: @escaping (ProjectWorkspace) -> Void, onAddFolder: @escaping () -> Void, onDismiss: (() -> Void)? = nil) {
        self.onSelected = onSelected
        self.onAddFolder = onAddFolder
        self.onDismiss = onDismiss
        WorkspaceStore.shared.load()
        self.allWorkspaces = WorkspaceStore.shared.workspaces
        searchField.stringValue = ""
        updateFilter(query: "")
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
            filtered = allWorkspaces
        } else {
            let tokens = q.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            filtered = allWorkspaces.filter { ws in
                let hay = "\(ws.name) \(ws.path)".lowercased()
                return tokens.allSatisfy { hay.contains($0) }
            }
        }
        tableView.reloadData()
        if let activeId = WorkspaceStore.shared.activeWorkspaceId,
           let activeIdx = filtered.firstIndex(where: { $0.id == activeId }) {
            tableView.selectRowIndexes(IndexSet(integer: activeIdx), byExtendingSelection: false)
            tableView.scrollRowToVisible(activeIdx)
        } else if !filtered.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        updateStatusBadge()
    }

    private func updateStatusBadge() {
        let activeName = WorkspaceStore.shared.activeWorkspace?.name ?? L10n.t("None", "Aucun")
        statusBadge.stringValue = L10n.t("Active: \(activeName) · \(filtered.count) folder(s)", "Actif : \(activeName) · \(filtered.count) dossier(s)")
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateStatusBadge()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return filtered.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let ws = filtered[row]
        let isActive = (ws.id == WorkspaceStore.shared.activeWorkspaceId)

        let cell = NSStackView(frame: NSRect(x: 0, y: 0, width: 650, height: 46))
        cell.orientation = .horizontal
        cell.spacing = 10
        cell.alignment = .centerY
        cell.edgeInsets = NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 10)

        let icon = NSImageView(image: cachedFileIcon(forPath: ws.path))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 24).isActive = true
        cell.addArrangedSubview(icon)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1

        let title = NSTextField(labelWithString: ws.name)
        title.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle

        let goalCount = PlanStore.shared.plans(for: ws.path).count
        let goalMeta = goalCount > 0 ? " · \(goalCount) goal(s)" : ""
        let sub = NSTextField(labelWithString: "\(abbreviateHomePath(ws.path))\(goalMeta)")
        sub.font = NSFont.systemFont(ofSize: 11)
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingMiddle

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(sub)
        cell.addArrangedSubview(stack)

        let sp = NSView()
        sp.setContentHuggingPriority(.init(1), for: .horizontal)
        cell.addArrangedSubview(sp)

        if isActive {
            let activeLbl = NSTextField(labelWithString: L10n.t("● ACTIVE", "● ACTIF"))
            activeLbl.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
            activeLbl.textColor = .systemGreen
            cell.addArrangedSubview(activeLbl)
        } else if ws.dryRun {
            let dryLbl = NSTextField(labelWithString: "PREVIEW")
            dryLbl.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
            dryLbl.textColor = .systemOrange
            cell.addArrangedSubview(dryLbl)
        }

        return cell
    }

    @objc func addFolderTriggered() {
        hidePanel()
        onAddFolder?()
    }

    @objc func confirmSelection() {
        let row = tableView.selectedRow
        guard row >= 0 && row < filtered.count else { return }
        let chosen = filtered[row]
        hidePanel()
        onSelected?(chosen)
    }
}
