import Foundation
import AppKit
import UniformTypeIdentifiers
import Carbon
import QuartzCore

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
