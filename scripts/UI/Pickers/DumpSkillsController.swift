import Foundation
import AppKit
import UniformTypeIdentifiers
import Carbon
import QuartzCore

struct SkillPickerEntry {
    enum EntryKind: Int { case folder = 0, skill = 1, tag = 2 }
    let kind: EntryKind
    let label: String
    let skillPaths: [String]
    let subtitle: String
}

final class DumpSkillsController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var window: DumpSrcPanel!
    var searchField: NSTextField!
    var stagedBadge: NSTextField!
    var tableView: NSTableView!
    var allEntries: [SkillPickerEntry] = []
    var filtered: [SkillPickerEntry] = []
    var stagedSkillPaths = Set<String>()
    var onCopied: ((Int, Int) -> Void)?
    var onDismiss: (() -> Void)?
    private var keyMonitor: Any?

    override init() {
        super.init()
        setupUI()
        rebuildEntries()
    }

    deinit {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
    }

    private func setupUI() {
        let panel = DumpSrcPanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 520),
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

        if let ico = makeSymbol("sparkles", pointSize: 16, weight: .medium, color: .systemPurple) {
            sStack.addArrangedSubview(NSImageView(image: ico))
        }

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 18, weight: .regular)
        searchField.placeholderString = L10n.t(
            "Search skills, folders, or #tags… (↑/↓ · ⏎ open · Space stage · ⌘⏎ copy)",
            "Rechercher compétences, dossiers ou #tags… (↑/↓ · ⏎ ouvrir · Espace · ⌘⏎ copier)"
        )
        searchField.delegate = self
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sStack.addArrangedSubview(searchField)

        searchBox.contentView = sStack
        rootStack.addArrangedSubview(searchBox)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 728, height: 340))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autoresizingMask = [.width, .height]

        tableView = NSTableView(frame: scroll.bounds)
        tableView.headerView = nil
        tableView.rowHeight = 46
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.delegate = self
        tableView.dataSource = self
        tableView.target = self
        tableView.doubleAction = #selector(onDoubleClicked)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("skillMain"))
        col.width = 710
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

        let mgrBtn = NSButton(title: L10n.t("Copy Manager", "Copier Manager"), target: self, action: #selector(copyManagerTriggered))
        mgrBtn.bezelStyle = .rounded
        bottomRow.addArrangedSubview(mgrBtn)

        let copyBtn = NSButton(title: L10n.t("Copy Skills (⌘⏎)", "Copier (⌘⏎)"), target: self, action: #selector(copyCommandTriggered))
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
            if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "r" {
                self.rebuildEntries()
                self.updateFilter(query: self.searchField.stringValue)
                return nil
            }
            if (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "c") ||
               (event.modifierFlags.contains(.command) && event.keyCode == 36) {
                self.copyCommandTriggered()
                return nil
            }
            if event.keyCode == 36 && !event.modifierFlags.contains(.command) {
                let row = self.tableView.selectedRow
                if row >= 0 && row < self.filtered.count {
                    let item = self.filtered[row]
                    if item.kind == .folder {
                        self.searchField.stringValue = item.label
                        self.updateFilter(query: item.label)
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
    }

    func rebuildEntries() {
        SkillStore.shared.reload(notify: false)
        let skills = SkillStore.shared.skills
        var entries: [SkillPickerEntry] = []

        let byFolder = Dictionary(grouping: skills, by: { $0.folder })
        for folder in byFolder.keys.sorted() {
            let paths = (byFolder[folder] ?? []).map { $0.relPath }.sorted()
            entries.append(SkillPickerEntry(
                kind: .folder,
                label: "\(folder)/",
                skillPaths: paths,
                subtitle: L10n.t("\(paths.count) skill(s)", "\(paths.count) compétence(s)")
            ))
        }

        for s in skills {
            let stateWord = s.isActive ? "ACTIVE" : "OFF"
            entries.append(SkillPickerEntry(
                kind: .skill,
                label: s.relPath,
                skillPaths: [s.relPath],
                subtitle: "[\(stateWord)] \(s.name) - \(s.description)"
            ))
        }

        var tagMap: [String: Set<String>] = [:]
        for s in skills {
            for t in s.tags {
                tagMap[t.lowercased(), default: []].insert(s.relPath)
            }
        }
        for tag in tagMap.keys.sorted() {
            let paths = Array(tagMap[tag] ?? []).sorted()
            entries.append(SkillPickerEntry(
                kind: .tag,
                label: "#\(tag)",
                skillPaths: paths,
                subtitle: L10n.t("\(paths.count) tagged skill(s)", "\(paths.count) compétence(s)")
            ))
        }
        self.allEntries = entries
    }

    func show(onCopied: @escaping (Int, Int) -> Void, onDismiss: (() -> Void)? = nil) {
        self.onCopied = onCopied
        self.onDismiss = onDismiss
        rebuildEntries()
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
            filtered = allEntries
        } else {
            let tokens = q.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            filtered = allEntries.filter { entry in
                let hay = "\(entry.label) \(entry.subtitle)".lowercased()
                return tokens.allSatisfy { tok in
                    let clean = tok.replacingOccurrences(of: "^[#@]+", with: "", options: .regularExpression)
                    return hay.contains(tok) || hay.contains(clean)
                }
            }
        }
        tableView.reloadData()
        if !filtered.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        updateBottomTokenCount()
    }

    private func updateBottomTokenCount() {
        var paths = Set<String>()
        if !stagedSkillPaths.isEmpty {
            paths = stagedSkillPaths
        } else {
            let row = tableView.selectedRow
            if row >= 0 && row < filtered.count {
                paths.formUnion(filtered[row].skillPaths)
            }
        }
        let byPath = Dictionary(uniqueKeysWithValues: SkillStore.shared.skills.map { ($0.relPath, $0) })
        let totalChars = paths.reduce(0) { $0 + (byPath[$1]?.rawContent.count ?? 0) }
        let tok = max(0, totalChars / 4)
        stagedBadge.stringValue = "\(stagedSkillPaths.isEmpty ? L10n.t("Selected", "Sélection") : L10n.t("Staged", "Prêts")): \(paths.count) · ~\(formatTokenCount(tok)) tokens"
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if stagedSkillPaths.isEmpty {
            updateBottomTokenCount()
        }
    }

    private func toggleStagedRow(_ row: Int) {
        guard row >= 0 && row < filtered.count else { return }
        let paths = Set(filtered[row].skillPaths)
        if stagedSkillPaths.isSuperset(of: paths) {
            stagedSkillPaths.subtract(paths)
        } else {
            stagedSkillPaths.formUnion(paths)
        }
        updateBottomTokenCount()
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return filtered.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = filtered[row]
        let cell = NSStackView(frame: NSRect(x: 0, y: 0, width: 710, height: 44))
        cell.orientation = .horizontal
        cell.spacing = 10
        cell.alignment = .centerY
        cell.edgeInsets = NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 10)

        let isStaged = !entry.skillPaths.isEmpty && stagedSkillPaths.isSuperset(of: Set(entry.skillPaths))
        let chk = NSButton(checkboxWithTitle: "", target: self, action: #selector(onCheckboxClicked(_:)))
        chk.tag = row
        chk.state = isStaged ? .on : .off
        cell.addArrangedSubview(chk)

        let (sym, color, badgeText): (String, NSColor, String) = {
            switch entry.kind {
            case .folder: return ("folder.fill", .systemOrange, " DIR ")
            case .tag:    return ("tag.fill", .systemPurple, " TAG ")
            case .skill:  return ("sparkles", .systemBlue, " SKILL ")
            }
        }()

        if let img = makeSymbol(sym, pointSize: 15, weight: .medium, color: color) {
            cell.addArrangedSubview(NSImageView(image: img))
        }

        let badge = NSTextField(labelWithString: badgeText)
        badge.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        badge.textColor = color
        cell.addArrangedSubview(badge)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        let title = NSTextField(labelWithString: entry.label)
        title.font = NSFont.systemFont(ofSize: 13.5, weight: entry.kind == .folder ? .semibold : .regular)
        title.lineBreakMode = .byTruncatingMiddle
        let sub = NSTextField(labelWithString: entry.subtitle)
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

    @objc func onDoubleClicked() {
        let row = tableView.selectedRow
        guard row >= 0 && row < filtered.count else { return }
        if filtered[row].kind == .folder {
            searchField.stringValue = filtered[row].label
            updateFilter(query: filtered[row].label)
        } else {
            copyCommandTriggered()
        }
    }

    @objc func copyManagerTriggered() {
        let prompt = SkillStore.shared.buildManagerPrompt()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(prompt, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        onCopied?(1, max(1, prompt.count / 4))
        hidePanel()
    }

    @objc func copyCommandTriggered() {
        var toCopy: [String] = []
        if !stagedSkillPaths.isEmpty {
            toCopy = Array(stagedSkillPaths).sorted()
        } else {
            let row = tableView.selectedRow
            if row >= 0 && row < filtered.count {
                toCopy = filtered[row].skillPaths
            }
        }
        guard !toCopy.isEmpty else { return }

        let byPath = Dictionary(uniqueKeysWithValues: SkillStore.shared.skills.map { ($0.relPath, $0) })
        let items = toCopy.compactMap { byPath[$0] }
        guard !items.isEmpty else { return }

        let payload: String
        if items.count == 1, let s = items.first {
            payload = """
            # SKILL: \(s.relPath) (\(s.name))
            Source: dump-src

            ```markdown
            \(s.rawContent.trimmingCharacters(in: .newlines))
            ```
            """
        } else {
            var chunks: [String] = ["# SKILLS DUMP (\(items.count) skills)", "Source: dump-src", ""]
            for s in items {
                chunks.append("======================================================================")
                chunks.append("SKILL: \(s.relPath) (\(s.name))")
                chunks.append("======================================================================")
                chunks.append(s.rawContent.trimmingCharacters(in: .newlines))
                chunks.append("")
            }
            payload = chunks.joined(separator: "\n")
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(payload, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))

        let tokens = max(1, payload.count / 4)
        stagedSkillPaths.removeAll()
        onCopied?(items.count, tokens)
        hidePanel()
    }
}

// MARK: - 11C. Native Spotlight Plan Picker (Cmd+Shift+P)
