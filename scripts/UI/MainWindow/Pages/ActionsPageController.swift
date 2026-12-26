import Foundation
import AppKit
import QuartzCore

final class ActionsPageController: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private enum RowItem {
        case sectionHeader(meta: ActionGroupMeta, count: Int)
        case actionPair(first: ClipDumpAction.Type, second: ClipDumpAction.Type?)
        case empty
    }

    let view = NSView()
    weak var menuController: MenuBarController?

    private var titleLbl: NSTextField!
    private var subLbl: NSTextField!
    private var copyRefBtn: ActionButton!
    private var groupPopup: NSPopUpButton!
    private var kindSeg: NSSegmentedControl!
    private var searchField: NSSearchField!
    private var tableScroll: NSScrollView!
    private var tableView: NSTableView!
    private var tableColumn: NSTableColumn!

    private var rows: [RowItem] = []
    private var rowHeights: [CGFloat] = []
    private var cellCache: [Int: NSTableCellView] = [:]
    private var lastTwoColState: Bool = true
    private var lastRenderKey: String = ""
    private var lastPopupLang: Bool? = nil
    private var lastLayoutWidth: CGFloat = 0
    private var searchWork: DispatchWorkItem?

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
        headerRow.spacing = 8
        headerRow.setContentHuggingPriority(.required, for: .vertical)
        headerRow.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        titleLbl = NSTextField(labelWithString: L10n.t("Actions Gallery", "Galerie des actions"))
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        subLbl = NSTextField(labelWithString: "")
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        subLbl.lineBreakMode = .byTruncatingTail
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let hSpacer = NSView()
        hSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(hSpacer)

        copyRefBtn = makeActionButton(
            L10n.t("Copy Reference for AI", "Copier la référence IA"),
            symbol: "doc.on.clipboard",
            accent: true
        ) { [weak self] in
            self?.copyFilteredReference()
        }
        headerRow.addArrangedSubview(copyRefBtn)

        let filterBar = NSStackView()
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.orientation = .horizontal
        filterBar.spacing = 8
        filterBar.alignment = .centerY
        filterBar.setContentHuggingPriority(.required, for: .vertical)
        filterBar.setContentCompressionResistancePriority(.required, for: .vertical)

        groupPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        groupPopup.controlSize = .small
        groupPopup.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        groupPopup.target = self
        groupPopup.action = #selector(onFilterChanged)
        filterBar.addArrangedSubview(groupPopup)

        kindSeg = NSSegmentedControl(
            labels: [
                L10n.t("All", "Tout"),
                L10n.t("Read", "Lecture"),
                L10n.t("Mutating / Exec", "Action / Exec")
            ],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onFilterChanged)
        )
        kindSeg.controlSize = .small
        kindSeg.selectedSegment = 0
        filterBar.addArrangedSubview(kindSeg)

        searchField = NSSearchField()
        searchField.controlSize = .small
        searchField.placeholderString = L10n.t("Search @@action, alias, description…", "Rechercher @@action, alias, description…")
        searchField.delegate = self
        searchField.setContentHuggingPriority(.init(1), for: .horizontal)
        searchField.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        filterBar.addArrangedSubview(searchField)

        tableScroll = NSScrollView()
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableScroll.hasVerticalScroller = true
        tableScroll.drawsBackground = false
        tableScroll.borderType = .noBorder
        tableScroll.wantsLayer = true
        tableScroll.contentView.wantsLayer = true

        tableView = NSTableView()
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 10)
        tableView.usesAutomaticRowHeights = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self

        tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("actionRow"))
        tableColumn.resizingMask = .autoresizingMask
        tableView.addTableColumn(tableColumn)

        tableScroll.documentView = tableView

        view.addSubview(headerRow)
        view.addSubview(filterBar)
        view.addSubview(tableScroll)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            filterBar.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 12),
            filterBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            filterBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            tableScroll.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 12),
            tableScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        reloadGroupPopup()
    }

    private func reloadGroupPopup() {
        let prev = groupPopup.selectedItem?.representedObject as? String
        groupPopup.removeAllItems()
        let allItem = NSMenuItem(
            title: L10n.t("All Categories (\(ActionRegistry.all.count))", "Toutes (\(ActionRegistry.all.count))"),
            action: nil,
            keyEquivalent: ""
        )
        allItem.representedObject = ""
        groupPopup.menu?.addItem(allItem)

        let byGroup = Dictionary(grouping: ActionRegistry.all, by: { $0.group })
        for gm in ActionCatalog.groups {
            let cnt = byGroup[gm.id]?.count ?? 0
            guard cnt > 0 else { continue }
            let item = NSMenuItem(title: "\(gm.displayTitle) (\(cnt))", action: nil, keyEquivalent: "")
            item.representedObject = gm.id
            groupPopup.menu?.addItem(item)
        }
        if let p = prev,
           let idx = (0..<groupPopup.numberOfItems).first(where: { (groupPopup.item(at: $0)?.representedObject as? String) == p }) {
            groupPopup.selectItem(at: idx)
        } else {
            groupPopup.selectItem(at: 0)
        }
    }

    func reload(force: Bool = false) {
        if lastPopupLang != L10n.isFrench || groupPopup.numberOfItems == 0 {
            lastPopupLang = L10n.isFrench
            titleLbl.stringValue = L10n.t("Actions Gallery", "Galerie des actions")
            copyRefBtn.title = L10n.t("Copy Reference for AI", "Copier la référence IA")
            searchField.placeholderString = L10n.t("Search @@action, alias, description…", "Rechercher @@action, alias, description…")
            kindSeg.setLabel(L10n.t("All", "Tout"), forSegment: 0)
            kindSeg.setLabel(L10n.t("Read", "Lecture"), forSegment: 1)
            kindSeg.setLabel(L10n.t("Mutating / Exec", "Action / Exec"), forSegment: 2)
            reloadGroupPopup()
        }

        let selectedGroup = (groupPopup.selectedItem?.representedObject as? String) ?? ""
        let kindFilter = kindSeg.selectedSegment
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let availW = max(680, view.bounds.width)
        let twoCol = availW >= 640
        let widthBucket = Int(availW / 24)
        let permSig = CommandSettingsStore.shared.settings.aiPermissions.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.rawValue)" }.joined(separator: ",")
        let renderKey = "\(selectedGroup)|\(kindFilter)|\(query)|\(twoCol)|\(widthBucket)|\(isLightThemeActive())|\(L10n.isFrench)|\(permSig)"
        if !force && renderKey == lastRenderKey && !rows.isEmpty {
            return
        }
        lastRenderKey = renderKey
        lastTwoColState = twoCol
        lastLayoutWidth = availW

        let filtered = ActionRegistry.all.filter { act in
            if !selectedGroup.isEmpty && act.group != selectedGroup { return false }
            if kindFilter == 1 && !act.isReadAction { return false }
            if kindFilter == 2 && act.isReadAction { return false }
            if !query.isEmpty {
                let hay = "\(act.kind) \(act.aliases.joined(separator: " ")) \(act.usage) \(act.description) \(act.group)".lowercased()
                if !hay.contains(query) { return false }
            }
            return true
        }

        let groupCount = Set(filtered.map { $0.group }).count
        subLbl.stringValue = L10n.t(
            "\(filtered.count) of \(ActionRegistry.all.count) @@ actions across \(groupCount) categories — click any card to copy.",
            "\(filtered.count) sur \(ActionRegistry.all.count) actions @@ dans \(groupCount) catégories — cliquez pour copier."
        )

        var newRows: [RowItem] = []
        if filtered.isEmpty {
            newRows.append(.empty)
        } else {
            let byGroup = Dictionary(grouping: filtered, by: { $0.group })
            for gm in ActionCatalog.groups {
                guard let items = byGroup[gm.id], !items.isEmpty else { continue }
                newRows.append(.sectionHeader(meta: gm, count: items.count))
                if twoCol {
                    var i = 0
                    while i < items.count {
                        let second = (i + 1 < items.count) ? items[i + 1] : nil
                        newRows.append(.actionPair(first: items[i], second: second))
                        i += 2
                    }
                } else {
                    for act in items {
                        newRows.append(.actionPair(first: act, second: nil))
                    }
                }
            }
        }
        rows = newRows
        rowHeights = computeRowHeights(for: newRows, tableWidth: availW, twoCol: twoCol)
        cellCache.removeAll(keepingCapacity: true)
        tableView.reloadData()
    }

    private func measureCardHeight(_ action: ClipDumpAction.Type, cardWidth: CGFloat) -> CGFloat {
        let innerW = max(140, cardWidth - 28)
        let descFont = NSFont.systemFont(ofSize: 12)
        let usageFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let descH = (action.description as NSString).boundingRect(
            with: NSSize(width: innerW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: descFont]
        ).height
        let usageH = (action.usage as NSString).boundingRect(
            with: NSSize(width: max(120, innerW - 16), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: usageFont]
        ).height
        // padding (24) + topRow (22) + spacing (21) + usagePad (12) + footer (22) + safety (8)
        return ceil(109 + descH + usageH)
    }

    private func computeRowHeights(for items: [RowItem], tableWidth: CGFloat, twoCol: Bool) -> [CGFloat] {
        let contentW = max(240, tableWidth - 56)
        let cardW = twoCol ? max(180, (contentW - 12) / 2.0) : contentW
        return items.enumerated().map { idx, item in
            switch item {
            case .empty:
                return 100
            case .sectionHeader:
                return idx == 0 ? 28 : 36
            case .actionPair(let a, let b):
                let h1 = measureCardHeight(a, cardWidth: cardW)
                let h2 = b.map { measureCardHeight($0, cardWidth: cardW) } ?? 0
                return max(h1, h2)
            }
        }
    }

    func handleResizeIfNeeded() {
        let w = view.bounds.width
        guard w > 100 else { return }
        let twoCol = w >= 640
        if twoCol != lastTwoColState || abs(w - lastLayoutWidth) > 24 {
            reload()
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0 && row < rowHeights.count else { return 120 }
        return rowHeights[row]
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < rows.count else { return nil }
        if let cached = cellCache[row] {
            return cached
        }
        let container = NSTableCellView()
        let content: NSView

        switch rows[row] {
        case .empty:
            let empty = NSStackView()
            empty.orientation = .vertical
            empty.alignment = .centerX
            empty.spacing = 8
            empty.edgeInsets = NSEdgeInsets(top: 32, left: 24, bottom: 32, right: 24)
            let lbl = NSTextField(labelWithString: L10n.t("No matching @@ actions", "Aucune action @@ correspondante"))
            lbl.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
            empty.addArrangedSubview(lbl)
            content = makeGlassCardBox(highlighted: false, innerStack: empty)

        case .sectionHeader(let gm, let count):
            let hdr = NSStackView()
            hdr.orientation = .horizontal
            hdr.alignment = .centerY
            hdr.spacing = 8
            hdr.edgeInsets = NSEdgeInsets(top: row == 0 ? 4 : 12, left: 0, bottom: 2, right: 0)
            if let sym = makeSymbol(gm.symbol, pointSize: 14, weight: .semibold, color: .controlAccentColor) {
                hdr.addArrangedSubview(NSImageView(image: sym))
            }
            let secLbl = NSTextField(labelWithString: "\(gm.displayTitle) (\(count))")
            secLbl.font = NSFont.systemFont(ofSize: 14, weight: .bold)
            hdr.addArrangedSubview(secLbl)
            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            hdr.addArrangedSubview(sp)
            content = hdr

        case .actionPair(let first, let second):
            if lastTwoColState {
                let rowStack = NSStackView()
                rowStack.orientation = .horizontal
                rowStack.alignment = .top
                rowStack.distribution = .fillEqually
                rowStack.spacing = 12
                rowStack.addArrangedSubview(makeActionCard(for: first))
                if let sec = second {
                    rowStack.addArrangedSubview(makeActionCard(for: sec))
                } else {
                    rowStack.addArrangedSubview(NSView())
                }
                content = rowStack
            } else {
                content = makeActionCard(for: first)
            }
        }

        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 28),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        cellCache[row] = container
        return container
    }

    private func badgeStyle(for action: ClipDumpAction.Type) -> (text: String, color: NSColor) {
        if action.isReadAction {
            return ("READ", .systemPurple)
        }
        guard let perm = action.permission else {
            return ("EXEC", .systemTeal)
        }
        switch CommandSettingsStore.shared.permissionMode(for: perm) {
        case .allow:  return ("ALLOW", .systemGreen)
        case .notify: return ("NOTIFY", .systemBlue)
        case .ask:    return ("ASK", .systemOrange)
        case .block:  return ("BLOCK", .systemRed)
        }
    }

    private func makeActionCard(for action: ClipDumpAction.Type) -> NSBox {
        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 7
        cardStack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8

        let kindLbl = NSTextField(labelWithString: "@@\(action.kind)")
        kindLbl.font = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .bold)
        kindLbl.textColor = .labelColor
        kindLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(kindLbl)

        let sp = NSView()
        sp.setContentHuggingPriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(sp)

        let bInfo = badgeStyle(for: action)
        let bStack = NSStackView()
        bStack.orientation = .horizontal
        bStack.alignment = .centerY
        bStack.edgeInsets = NSEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)
        let bLbl = NSTextField(labelWithString: bInfo.text)
        bLbl.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        bLbl.textColor = bInfo.color
        bStack.addArrangedSubview(bLbl)

        let badgeBox = NSBox()
        badgeBox.boxType = .custom
        badgeBox.cornerRadius = 5
        badgeBox.borderWidth = 0
        badgeBox.contentViewMargins = .zero
        badgeBox.fillColor = bInfo.color.withAlphaComponent(0.14)
        bStack.translatesAutoresizingMaskIntoConstraints = false
        if let bc = badgeBox.contentView {
            bc.addSubview(bStack)
            NSLayoutConstraint.activate([
                bStack.topAnchor.constraint(equalTo: bc.topAnchor),
                bStack.leadingAnchor.constraint(equalTo: bc.leadingAnchor),
                bStack.trailingAnchor.constraint(equalTo: bc.trailingAnchor),
                bStack.bottomAnchor.constraint(equalTo: bc.bottomAnchor)
            ])
        }
        topRow.addArrangedSubview(badgeBox)
        cardStack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -28).isActive = true

        let descLbl = NSTextField(wrappingLabelWithString: action.description)
        descLbl.font = NSFont.systemFont(ofSize: 12)
        descLbl.textColor = .secondaryLabelColor
        descLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        cardStack.addArrangedSubview(descLbl)
        descLbl.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -28).isActive = true

        let usageBox = NSBox()
        usageBox.boxType = .custom
        usageBox.cornerRadius = 6
        usageBox.borderWidth = 0.5
        usageBox.borderColor = NSColor.separatorColor.withAlphaComponent(0.5)
        usageBox.contentViewMargins = .zero
        usageBox.fillColor = NSColor.labelColor.withAlphaComponent(isLightThemeActive() ? 0.04 : 0.08)

        let usageLbl = NSTextField(wrappingLabelWithString: action.usage)
        usageLbl.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        usageLbl.textColor = .labelColor
        usageLbl.isSelectable = true
        usageLbl.translatesAutoresizingMaskIntoConstraints = false
        usageLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        if let uc = usageBox.contentView {
            uc.addSubview(usageLbl)
            NSLayoutConstraint.activate([
                usageLbl.topAnchor.constraint(equalTo: uc.topAnchor, constant: 6),
                usageLbl.leadingAnchor.constraint(equalTo: uc.leadingAnchor, constant: 8),
                usageLbl.trailingAnchor.constraint(equalTo: uc.trailingAnchor, constant: -8),
                usageLbl.bottomAnchor.constraint(equalTo: uc.bottomAnchor, constant: -6)
            ])
        }
        cardStack.addArrangedSubview(usageBox)
        usageBox.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -28).isActive = true

        let footRow = NSStackView()
        footRow.orientation = .horizontal
        footRow.alignment = .centerY
        footRow.spacing = 6

        let aliasText = action.aliases.isEmpty
            ? L10n.t("No aliases", "Aucun alias")
            : action.aliases.prefix(3).map { "@@\($0)" }.joined(separator: ", ")
        let aliasLbl = NSTextField(labelWithString: aliasText)
        aliasLbl.font = NSFont.systemFont(ofSize: 10.5)
        aliasLbl.textColor = .tertiaryLabelColor
        aliasLbl.lineBreakMode = .byTruncatingTail
        aliasLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        footRow.addArrangedSubview(aliasLbl)

        let fSp = NSView(); fSp.setContentHuggingPriority(.init(1), for: .horizontal)
        footRow.addArrangedSubview(fSp)

        let copyFrameBtn = makeActionButton(L10n.t("Copy @@", "Copier @@"), symbol: "doc.on.doc", controlSize: .small) { [weak self] in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString("## \(action.usage)", forType: .string)
            self?.menuController?.setRouterState(.copied, holdDuration: 1.0)
        }
        footRow.addArrangedSubview(copyFrameBtn)

        let copyDocBtn = makeActionButton(L10n.t("Doc", "Doc"), controlSize: .small) { [weak self] in
            let res = ActionCatalog.exportCatalogMarkdown(query: action.kind)
            if res.ok {
                writeDumpToPasteboard(text: res.payload, imageURLs: [])
                self?.menuController?.setRouterState(.copied, holdDuration: 1.0)
            }
        }
        copyDocBtn.toolTip = L10n.t("Copy action documentation for AI", "Copier la doc de cette action pour l'IA")
        footRow.addArrangedSubview(copyDocBtn)

        cardStack.addArrangedSubview(footRow)
        footRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -28).isActive = true

        return makeGlassCardBox(highlighted: false, innerStack: cardStack)
    }

    private func copyFilteredReference() {
        let selectedGroup = (groupPopup.selectedItem?.representedObject as? String) ?? ""
        let queryText = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = !queryText.isEmpty ? queryText : selectedGroup
        let res = ActionCatalog.exportCatalogMarkdown(query: q)
        guard res.ok else { return }
        writeDumpToPasteboard(text: res.payload, imageURLs: [])
        menuController?.setRouterState(.copied, holdDuration: 1.2)
    }

    @objc private func onFilterChanged() {
        reload(force: true)
    }

    func controlTextDidChange(_ obj: Notification) {
        searchWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.reload(force: true)
        }
        searchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }
}
