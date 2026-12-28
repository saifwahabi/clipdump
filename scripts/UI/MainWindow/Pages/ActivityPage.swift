import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

extension MainAppWindowController {
    // MARK: Tab 2 - Activity

    func reloadActivityProjectFilter() {
        let previousObj = activityProjectPopup.selectedItem?.representedObject as? String
        activityProjectPopup.removeAllItems()
        activityProjectPopup.addItem(withTitle: L10n.t("All Workspaces", "Tous les espaces"))
        for ws in WorkspaceStore.shared.workspaces {
            let item = NSMenuItem(title: ws.name, action: nil, keyEquivalent: "")
            item.representedObject = ws.path
            activityProjectPopup.menu?.addItem(item)
        }
        if let prev = previousObj,
           let idx = (0..<activityProjectPopup.numberOfItems).first(where: { (activityProjectPopup.item(at: $0)?.representedObject as? String) == prev }) {
            activityProjectPopup.selectItem(at: idx)
        } else {
            activityProjectPopup.selectItem(at: 0)
        }
    }

    func daySectionTitle(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return L10n.t("Today", "Aujourd'hui") }
        if cal.isDateInYesterday(date) { return L10n.t("Yesterday", "Hier") }
        let f = DateFormatter()
        f.locale = Locale(identifier: L10n.isFrench ? "fr" : "en")
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: date)
    }

    func makeCircularStatusBadge(symbol: String, color: NSColor) -> NSBox {
        let badge = NSBox()
        badge.boxType = .custom
        badge.cornerRadius = 17
        badge.borderWidth = 0
        badge.contentViewMargins = .zero
        badge.fillColor = color.withAlphaComponent(0.14)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.widthAnchor.constraint(equalToConstant: 34).isActive = true
        badge.heightAnchor.constraint(equalToConstant: 34).isActive = true

        if let sym = makeSymbol(symbol, pointSize: 15, weight: .semibold, color: color), let bc = badge.contentView {
            let iv = NSImageView(image: sym)
            iv.translatesAutoresizingMaskIntoConstraints = false
            bc.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.centerXAnchor.constraint(equalTo: bc.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: bc.centerYAnchor)
            ])
        }
        return badge
    }

    func applyActivityFilter() {
        let all = EventHistoryStore.shared.events
        let seg = activityScopeSegmented.selectedSegment
        let selectedProjPath = activityProjectPopup.selectedItem?.representedObject as? String
        let query = activitySearchField.stringValue.trimmingCharacters(in: CharacterSet.whitespaces).lowercased()

        filteredEvents = all.filter { ev in
            if let projPath = selectedProjPath, ev.projectPath != projPath {
                return false
            }
            switch seg {
            case 0: if ev.status == "ignored" { return false }
            case 1: if ev.status != "written" && ev.status != "dry-run" { return false }
            case 2: if ev.status != "copied" { return false }
            case 3: if ev.status != "error" && ev.status != "ignored" { return false }
            default: break
            }
            if !query.isEmpty {
                let hay = "\(ev.projectName) \(ev.sourceApp) \(ev.summary) \(ev.rawPreview)".lowercased()
                if !hay.contains(query) { return false }
            }
            return true
        }

        reloadActivityCards()
    }

    func reloadActivityCards() {
        let stack = activityStack!
        let visible = Array(filteredEvents.prefix(activityVisibleLimit))
        let seg = activityScopeSegmented.selectedSegment
        let proj = (activityProjectPopup.selectedItem?.representedObject as? String) ?? ""
        let q = activitySearchField.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let firstId = visible.first?.id ?? ""
        let expKey = expandedActionKeys.sorted().joined(separator: ",")
        let rawKey = rawExpandedEventIds.sorted().joined(separator: ",")
        let renderKey = "\(seg)|\(proj)|\(q)|\(filteredEvents.count)|\(visible.count)|\(firstId)|\(expKey)|\(rawKey)|\(isLightThemeActive())|\(L10n.isFrench)"
        if renderKey == lastActivityRenderKey && !stack.arrangedSubviews.isEmpty {
            return
        }
        lastActivityRenderKey = renderKey

        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        if visible.isEmpty {
            let emptyStack = NSStackView()
            emptyStack.orientation = .vertical
            emptyStack.alignment = .centerX
            emptyStack.spacing = 10
            emptyStack.edgeInsets = NSEdgeInsets(top: 34, left: 28, bottom: 34, right: 28)

            if let ico = makeSymbol("clock.arrow.circlepath", pointSize: 34, weight: .regular, color: .secondaryLabelColor) {
                emptyStack.addArrangedSubview(NSImageView(image: ico))
            }
            let eTitle = NSTextField(labelWithString: L10n.t("No activity to show", "Aucune activité à afficher"))
            eTitle.font = NSFont.systemFont(ofSize: 15.5, weight: .semibold)
            let eSub = NSTextField(labelWithString: L10n.t(
                "Actions appear here automatically when you copy from an AI or share files.",
                "Les actions apparaissent ici dès que vous copiez depuis une IA ou partagez des fichiers."
            ))
            eSub.font = NSFont.systemFont(ofSize: 12.5)
            eSub.textColor = .secondaryLabelColor
            emptyStack.addArrangedSubview(eTitle)
            emptyStack.addArrangedSubview(eSub)

            let card = makeGlassCardBox(highlighted: false, innerStack: emptyStack)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        var lastSection = ""
        for ev in visible {
            let dayTitle = daySectionTitle(for: ev.timestamp)
            if dayTitle != lastSection {
                lastSection = dayTitle
                let dayLbl = NSTextField(labelWithString: dayTitle)
                dayLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
                dayLbl.textColor = .secondaryLabelColor
                stack.addArrangedSubview(dayLbl)
            }

            let card = makeActivityTimelineCard(for: ev)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
        }

        if filteredEvents.count > visible.count {
            let remaining = filteredEvents.count - visible.count
            let moreBtn = makeActionButton(
                L10n.t("Show More (\(remaining) older)", "Afficher plus (\(remaining) restants)"),
                symbol: "arrow.down.circle"
            ) { [weak self] in
                self?.activityVisibleLimit += 30
                self?.reloadActivityCards()
            }
            stack.addArrangedSubview(moreBtn)
        }
    }

    func makeDiffBlockBox(title: String, body: String, tint: NSColor) -> NSBox {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)

        let hdr = NSTextField(labelWithString: title)
        hdr.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        hdr.textColor = tint
        stack.addArrangedSubview(hdr)

        let lineCount = body.components(separatedBy: "\n").count
        if lineCount > 12 || body.count > 650 {
            let scroll = NSScrollView()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            scroll.borderType = .noBorder

            let tv = NSTextView()
            tv.isEditable = false
            tv.isSelectable = true
            tv.drawsBackground = false
            tv.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            tv.textColor = .labelColor
            tv.string = body
            tv.isVerticallyResizable = true
            tv.isHorizontallyResizable = false
            tv.autoresizingMask = [.width]
            tv.textContainer?.widthTracksTextView = true
            scroll.documentView = tv

            stack.addArrangedSubview(scroll)
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
            scroll.heightAnchor.constraint(equalToConstant: 170).isActive = true
        } else {
            let codeLbl = NSTextField(wrappingLabelWithString: body)
            codeLbl.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            codeLbl.textColor = .labelColor
            codeLbl.isSelectable = true
            codeLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            stack.addArrangedSubview(codeLbl)
        }

        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.contentViewMargins = .zero
        box.fillColor = tint.withAlphaComponent(0.08)
        box.borderColor = tint.withAlphaComponent(0.24)
        box.borderWidth = 0.75
        box.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let content = box.contentView {
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: content.topAnchor),
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                stack.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }
        return box
    }

    func makeClickableActionRow(
        action: RouterEventAction,
        isExpanded: Bool,
        hasDetails: Bool,
        onTap: @escaping () -> Void
    ) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY

        let iconName = action.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        let iconColor: NSColor = action.ok
            ? (["READ", "TREE", "GREP", "DUMP"].contains(action.badge) ? .systemPurple : .systemGreen)
            : .systemRed
        let icoView = NSImageView()
        icoView.translatesAutoresizingMaskIntoConstraints = false
        icoView.widthAnchor.constraint(equalToConstant: 15).isActive = true
        icoView.heightAnchor.constraint(equalToConstant: 15).isActive = true
        icoView.image = makeSymbol(iconName, pointSize: 13, weight: .semibold, color: iconColor)
        row.addArrangedSubview(icoView)

        let cleanTitle = friendlyActionDescription(action)
            .replacingOccurrences(of: "^[✓✖•]\\s*", with: "", options: .regularExpression)
        let titleLbl = NSTextField(labelWithString: cleanTitle)
        titleLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        titleLbl.textColor = action.ok ? .labelColor : .systemRed
        titleLbl.lineBreakMode = .byTruncatingMiddle
        titleLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        row.addArrangedSubview(titleLbl)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)

        if hasDetails {
            let countText: String = {
                if action.changes.count > 1 {
                    return L10n.t("\(action.changes.count) changes", "\(action.changes.count) modifs")
                }
                return isExpanded ? L10n.t("Hide", "Masquer") : L10n.t("Inspect", "Voir")
            }()
            let countLbl = NSTextField(labelWithString: countText)
            countLbl.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            countLbl.textColor = .secondaryLabelColor
            row.addArrangedSubview(countLbl)

            let chev = NSImageView()
            chev.translatesAutoresizingMaskIntoConstraints = false
            chev.widthAnchor.constraint(equalToConstant: 12).isActive = true
            chev.heightAnchor.constraint(equalToConstant: 12).isActive = true
            chev.image = makeSymbol(
                isExpanded ? "chevron.down" : "chevron.right",
                pointSize: 10.5,
                weight: .semibold,
                color: .secondaryLabelColor
            )
            row.addArrangedSubview(chev)
        }

        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 0
        box.contentViewMargins = .zero
        box.fillColor = isExpanded
            ? NSColor.controlAccentColor.withAlphaComponent(0.09)
            : NSColor.labelColor.withAlphaComponent(0.03)
        box.translatesAutoresizingMaskIntoConstraints = false
        row.translatesAutoresizingMaskIntoConstraints = false
        if let content = box.contentView {
            content.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: content.topAnchor, constant: 7),
                row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
                row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
                row.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -7)
            ])
        }

        let holder = ActionButton(title: "", target: nil, action: nil)
        holder.isBordered = false
        holder.isTransparent = false
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.onAction = onTap
        holder.target = holder
        holder.action = #selector(ActionButton.triggerAction)

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(box)
        container.addSubview(holder)
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: container.topAnchor),
            box.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            box.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            box.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            holder.topAnchor.constraint(equalTo: container.topAnchor),
            holder.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            holder.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            holder.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    func makeActivityTimelineCard(for ev: RouterEvent) -> NSBox {
        let meta = friendlyStatusMeta(for: ev.status)
        let showRaw = rawExpandedEventIds.contains(ev.id)

        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 8
        cardStack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)

        // 1. Time-Log Header Row (Exact Time + Status + Workspace + Source)
        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.spacing = 10
        topRow.alignment = .centerY

        let timePillStack = NSStackView()
        timePillStack.orientation = .horizontal
        timePillStack.spacing = 6
        timePillStack.alignment = .centerY
        timePillStack.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = meta.color.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        timePillStack.addArrangedSubview(dot)

        let clockLbl = NSTextField(labelWithString: Self.clockTimeFormatter.string(from: ev.timestamp))
        clockLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        clockLbl.textColor = .labelColor
        timePillStack.addArrangedSubview(clockLbl)

        let timeBox = NSBox()
        timeBox.boxType = .custom
        timeBox.cornerRadius = 7
        timeBox.borderWidth = 0
        timeBox.contentViewMargins = .zero
        timeBox.fillColor = meta.color.withAlphaComponent(0.12)
        timePillStack.translatesAutoresizingMaskIntoConstraints = false
        if let tc = timeBox.contentView {
            tc.addSubview(timePillStack)
            NSLayoutConstraint.activate([
                timePillStack.topAnchor.constraint(equalTo: tc.topAnchor),
                timePillStack.leadingAnchor.constraint(equalTo: tc.leadingAnchor),
                timePillStack.trailingAnchor.constraint(equalTo: tc.trailingAnchor),
                timePillStack.bottomAnchor.constraint(equalTo: tc.bottomAnchor)
            ])
        }
        topRow.addArrangedSubview(timeBox)

        let statusLbl = NSTextField(labelWithString: meta.title)
        statusLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        statusLbl.textColor = meta.color
        topRow.addArrangedSubview(statusLbl)

        let fromWord = L10n.t("from", "depuis")
        let metaLbl = NSTextField(labelWithString: "· \(ev.projectName) · \(fromWord) \(ev.sourceApp)")
        metaLbl.font = NSFont.systemFont(ofSize: 12)
        metaLbl.textColor = .secondaryLabelColor
        metaLbl.lineBreakMode = .byTruncatingTail
        metaLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(metaLbl)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(spacer)

        let isRestorable = ev.actions.contains { ["NEW", "UPDATE", "DELETE", "MOVE"].contains($0.badge) }
        if isRestorable {
            let restoreBtn = makeActionButton(
                L10n.t("Restore", "Restaurer"),
                symbol: "arrow.uturn.backward",
                controlSize: .small
            ) { [weak self] in
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.t("Restore this entire batch?", "Restaurer tout ce lot ?")
                alert.informativeText = L10n.t(
                    "This will restore all files modified in this event to their previous state.",
                    "Tous les fichiers modifiés dans cet événement seront rétablis à leur état précédent."
                )
                alert.addButton(withTitle: L10n.t("Restore All", "Tout restaurer"))
                alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))

                if alert.runModal() == .alertFirstButtonReturn {
                    let res = revertEventBatch(event: ev)
                    self?.controller?.syncWithActiveWorkspace()
                    self?.controller?.setRouterState(res.ok ? .success : .error, holdDuration: 1.4)
                    self?.reloadActivityCards()
                }
            }
            restoreBtn.toolTip = L10n.t("Restore all files modified in this event", "Restaurer tous les fichiers modifiés dans cet événement")
            topRow.addArrangedSubview(restoreBtn)
        }

        let expandableActionIndices = ev.actions.enumerated().compactMap { idx, a in
            (!a.changes.isEmpty || !a.detail.isEmpty) ? idx : nil
        }
        if !expandableActionIndices.isEmpty {
            let allExpanded = expandableActionIndices.allSatisfy { expandedActionKeys.contains("\(ev.id)::\($0)") }
            let expAllBtn = makeActionButton(
                allExpanded ? L10n.t("Collapse", "Réduire") : L10n.t("Expand All", "Tout voir"),
                controlSize: .small
            ) { [weak self] in
                guard let self = self else { return }
                if allExpanded {
                    for idx in expandableActionIndices { self.expandedActionKeys.remove("\(ev.id)::\(idx)") }
                } else {
                    for idx in expandableActionIndices { self.expandedActionKeys.insert("\(ev.id)::\(idx)") }
                }
                self.reloadActivityCards()
            }
            topRow.addArrangedSubview(expAllBtn)
        }

        if !ev.rawPreview.isEmpty {
            let rawBtn = makeActionButton(
                showRaw ? L10n.t("Hide AI Log", "Masquer log") : L10n.t("Full AI Log", "Log IA"),
                controlSize: .small
            ) { [weak self] in
                guard let self = self else { return }
                if self.rawExpandedEventIds.contains(ev.id) {
                    self.rawExpandedEventIds.remove(ev.id)
                } else {
                    self.rawExpandedEventIds.insert(ev.id)
                }
                self.reloadActivityCards()
            }
            topRow.addArrangedSubview(rawBtn)
        }

        let folderBtn = makeActionButton("", symbol: "folder", controlSize: .small) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: ev.projectPath)])
        }
        folderBtn.toolTip = L10n.t("Open Workspace in Finder", "Ouvrir le dossier dans le Finder")
        topRow.addArrangedSubview(folderBtn)

        let copyBtn = makeActionButton("", symbol: "doc.on.doc", controlSize: .small) { [weak self] in
            self?.copyEventDetails(ev)
        }
        copyBtn.toolTip = L10n.t("Copy Details", "Copier les détails")
        topRow.addArrangedSubview(copyBtn)

        cardStack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        // 2. List of Actions Under the Time Header (Click any action to inspect exact block changes)
        if ev.actions.isEmpty {
            let msgLbl = NSTextField(wrappingLabelWithString: friendlyEventHeadline(ev))
            msgLbl.font = NSFont.systemFont(ofSize: 12.5)
            msgLbl.textColor = .secondaryLabelColor
            cardStack.addArrangedSubview(msgLbl)
        } else {
            for (idx, action) in ev.actions.enumerated() {
                let actionKey = "\(ev.id)::\(idx)"
                let hasDetails = !action.changes.isEmpty || !action.detail.isEmpty
                let isExpanded = expandedActionKeys.contains(actionKey)

                let actionRow = makeClickableActionRow(
                    action: action,
                    isExpanded: isExpanded,
                    hasDetails: hasDetails
                ) { [weak self] in
                    guard let self = self, hasDetails else { return }
                    if self.expandedActionKeys.contains(actionKey) {
                        self.expandedActionKeys.remove(actionKey)
                    } else {
                        self.expandedActionKeys.insert(actionKey)
                    }
                    self.reloadActivityCards()
                }
                cardStack.addArrangedSubview(actionRow)
                actionRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

                if isExpanded {
                    let detailStack = NSStackView()
                    detailStack.orientation = .vertical
                    detailStack.alignment = .leading
                    detailStack.spacing = 8
                    detailStack.edgeInsets = NSEdgeInsets(top: 4, left: 20, bottom: 4, right: 0)

                    if ["NEW", "UPDATE", "DELETE", "MOVE"].contains(action.badge) {
                        let actRestoreBtn = makeActionButton(
                            L10n.t("Restore File", "Restaurer ce fichier"),
                            symbol: "arrow.uturn.backward",
                            controlSize: .small
                        ) { [weak self] in
                            let res = revertActivityAction(event: ev, action: action)
                            self?.controller?.syncWithActiveWorkspace()
                            self?.controller?.setRouterState(res.ok ? .success : .error, holdDuration: 1.4)
                            self?.reloadActivityCards()
                        }
                        detailStack.addArrangedSubview(actRestoreBtn)
                    }

                    if action.changes.isEmpty {
                        let detLbl = NSTextField(wrappingLabelWithString: action.detail)
                        detLbl.font = NSFont.systemFont(ofSize: 12)
                        detLbl.textColor = .secondaryLabelColor
                        detailStack.addArrangedSubview(detLbl)
                    } else {
                        for (cIdx, ch) in action.changes.enumerated() {
                            if action.changes.count > 1 {
                                let chTitle = NSTextField(labelWithString: L10n.t(
                                    "Change \(ch.label)",
                                    "Modification \(ch.label)"
                                ))
                                chTitle.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                                chTitle.textColor = .secondaryLabelColor
                                detailStack.addArrangedSubview(chTitle)
                            }
                            _ = cIdx

                            if !ch.before.isEmpty {
                                let beforeLabel: String = {
                                    switch action.badge {
                                    case "CMD":    return L10n.t("Command", "Commande")
                                    case "MOVE":   return L10n.t("From", "De")
                                    case "DELETE": return L10n.t("Moved to Trash", "Mis à la corbeille")
                                    case "GREP":   return L10n.t("Search Query", "Recherche")
                                    default:
                                        if action.kind == "insert" {
                                            return L10n.t("Anchor (\(ch.label))", "Repère (\(ch.label))")
                                        }
                                        return L10n.t("Changed this block", "Bloc d'origine")
                                    }
                                }()
                                let bBox = makeDiffBlockBox(title: beforeLabel, body: ch.before, tint: .systemRed)
                                detailStack.addArrangedSubview(bBox)
                                bBox.widthAnchor.constraint(equalTo: detailStack.widthAnchor, constant: -20).isActive = true
                            }

                            if !ch.after.isEmpty {
                                let afterLabel: String = {
                                    switch action.badge {
                                    case "CMD":  return L10n.t("Output (\(ch.label))", "Sortie (\(ch.label))")
                                    case "MOVE": return L10n.t("To", "Vers")
                                    case "NEW", "UPDATE":
                                        return action.kind == "replace"
                                            ? L10n.t("To this block", "Nouveau bloc")
                                            : L10n.t("Written content", "Contenu écrit")
                                    case "READ", "TREE", "GREP":
                                        return L10n.t("Shared with AI", "Partagé avec l'IA")
                                    default:
                                        return L10n.t("To this block", "Nouveau bloc")
                                    }
                                }()
                                let aBox = makeDiffBlockBox(title: afterLabel, body: ch.after, tint: .systemGreen)
                                detailStack.addArrangedSubview(aBox)
                                aBox.widthAnchor.constraint(equalTo: detailStack.widthAnchor, constant: -20).isActive = true
                            }
                        }
                    }

                    cardStack.addArrangedSubview(detailStack)
                    detailStack.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true
                }
            }
        }

        if showRaw && !ev.rawPreview.isEmpty {
            let rawStack = NSStackView()
            rawStack.orientation = .vertical
            rawStack.alignment = .leading
            rawStack.spacing = 6
            rawStack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)

            let rawTitle = NSTextField(labelWithString: L10n.t("Full AI Clipboard Log", "Log complet envoyé par l'IA"))
            rawTitle.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            rawTitle.textColor = .secondaryLabelColor
            rawStack.addArrangedSubview(rawTitle)

            let rScroll = NSScrollView()
            rScroll.translatesAutoresizingMaskIntoConstraints = false
            rScroll.hasVerticalScroller = true
            rScroll.drawsBackground = false
            rScroll.borderType = .noBorder

            let rTv = NSTextView()
            rTv.isEditable = false
            rTv.isSelectable = true
            rTv.drawsBackground = false
            rTv.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            rTv.textColor = .labelColor
            rTv.string = ev.rawPreview
            rTv.isVerticallyResizable = true
            rTv.isHorizontallyResizable = false
            rTv.autoresizingMask = [.width]
            rTv.textContainer?.widthTracksTextView = true
            rScroll.documentView = rTv

            rawStack.addArrangedSubview(rScroll)
            rScroll.widthAnchor.constraint(equalTo: rawStack.widthAnchor, constant: -24).isActive = true
            rScroll.heightAnchor.constraint(equalToConstant: 210).isActive = true

            let rawBox = makeGlassCardBox(highlighted: false, innerStack: rawStack)
            cardStack.addArrangedSubview(rawBox)
            rawBox.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true
        }

        return makeGlassCardBox(highlighted: false, innerStack: cardStack)
    }

    func friendlyStatusMeta(for status: String) -> (title: String, symbol: String, color: NSColor) {
        switch status {
        case "written": return (L10n.t("Files Updated", "Fichiers enregistrés"), "checkmark.circle.fill", .systemGreen)
        case "dry-run": return (L10n.t("Preview Only", "Aperçu simulé"), "eye.circle.fill", .systemTeal)
        case "copied":  return (L10n.t("Copied for AI", "Copié pour l'IA"), "doc.on.clipboard.fill", .systemPurple)
        case "error":   return (L10n.t("Action Failed", "Action impossible"), "exclamationmark.triangle.fill", .systemRed)
        case "ignored": return (L10n.t("Ignored Copy", "Copie ignorée"), "minus.circle.fill", .systemOrange)
        default:        return (status.capitalized, "circle.fill", .secondaryLabelColor)
        }
    }

    func friendlyEventHeadline(_ ev: RouterEvent) -> String {
        if let first = ev.actions.first, ev.actions.count == 1 {
            return friendlyActionDescription(first)
                .replacingOccurrences(of: "^[✓✖•]\\s*", with: "", options: .regularExpression)
        }
        if !ev.actions.isEmpty {
            let cmds = ev.actions.prefix(3).map { a in
                a.target.isEmpty ? "@@\(a.kind)" : "@@\(a.kind): \(a.target)"
            }.joined(separator: " · ")
            return ev.actions.count > 3 ? "\(cmds) (+\(ev.actions.count - 3))" : cmds
        }
        if ev.summary.hasPrefix("No @@<action> frames") {
            let snippet = ev.summary.replacingOccurrences(of: #"^No @@<action> frames\s*·\s*"#, with: "", options: .regularExpression)
            return L10n.t(
                "Regular clipboard copy - \(snippet)",
                "Copie normale (sans instruction IA) - \(snippet)"
            )
        }
        if ev.summary.hasPrefix("Blocked disabled source") {
            return L10n.t(
                "Paused app '\(ev.sourceApp)' - enable it in Trusted Apps",
                "Application en pause « \(ev.sourceApp) » - activez-la dans Apps autorisées"
            )
        }
        return ev.summary
    }

    func friendlyActionDescription(_ action: RouterEventAction) -> String {
        switch action.badge {
        case "NEW":    return L10n.t("✓ Created \(action.target)", "✓ Créé : \(action.target)")
        case "UPDATE": return L10n.t("✓ Updated \(action.target)", "✓ Mis à jour : \(action.target)")
        case "MOVE":   return L10n.t("✓ Moved \(action.target)", "✓ Déplacé : \(action.target)")
        case "DELETE": return L10n.t("✓ Moved to Trash: \(action.target)", "✓ Mis à la corbeille : \(action.target)")
        case "READ":   return L10n.t("✓ Shared \(action.target) with AI", "✓ Lu pour l'IA : \(action.target)")
        case "TREE":   return L10n.t("✓ Shared folder structure (\(action.target))", "✓ Arborescence partagée (\(action.target))")
        case "GREP":   return L10n.t("✓ Searched '\(action.target)' (\(action.detail))", "✓ Recherche « \(action.target) » (\(action.detail))")
        case "CMD":    return L10n.t("✓ Ran '\(action.target)' (\(action.detail))", "✓ Exécuté « \(action.target) » (\(action.detail))")
        case "TERM":   return L10n.t("✓ Opened in Terminal: \(action.target)", "✓ Ouvert dans le Terminal : \(action.target)")
        case "GIT":    return "✓ Git: \(action.target) (\(action.detail))"
        case "DUMP":   return L10n.t("✓ Shared \(action.target)", "✓ Partagé : \(action.target)")
        case "SKILLS": return L10n.t("✓ Loaded skills: \(action.target)", "✓ Compétence(s) chargée(s) : \(action.target)")
        case "SKILL+": return L10n.t("✓ Activated skill: \(action.target)", "✓ Compétence activée : \(action.target)")
        case "SKILL-": return L10n.t("✓ Deactivated skill: \(action.target)", "✓ Compétence désactivée : \(action.target)")
        case "AUDIT":  return L10n.t("✓ Saved audit note", "✓ Note de contrôle enregistrée")
        case "RESUME": return L10n.t("✓ Saved summary note", "✓ Résumé enregistré")
        case "CAL":    return "✓ @@\(action.kind): \(action.target)"
        case "REM":    return "✓ @@\(action.kind): \(action.target)"
        case "TIMER":  return "✓ @@\(action.kind): \(action.target)"
        case "MAIL":   return "✓ @@\(action.kind): \(action.target)"
        case "CONT":   return "✓ @@\(action.kind): \(action.target)"
        case "MSG":    return "✓ @@\(action.kind): \(action.target)"
        case "OPEN":   return "✓ @@open: \(action.target)"
        case "FINDER": return "✓ @@reveal: \(action.target)"
        case "APP":    return "✓ @@app-open: \(action.target)"
        case "MAPS":   return "✓ @@maps: \(action.target)"
        case "ROUTE":  return "✓ @@maps-route: \(action.target)"
        case "WEB":    return "✓ @@web-search: \(action.target)"
        case "SHORT":  return "✓ @@shortcut: \(action.target)"
        case "API":    return "✓ @@\(action.kind): \(action.target)"
        case "WS":     return "✓ @@ws: \(action.target)"
        case "GOAL", "PLAN": return "✓ @@\(action.kind): \(action.target)"
        case "RESTORE": return "✓ @@restore: \(action.target)"
        case "ERROR":  return L10n.t("✖ Couldn't complete \(action.target): \(action.detail)", "✖ Échec pour \(action.target) : \(action.detail)")
        default:       return "• \(action.badge): \(action.target)"
        }
    }

    func copyEventDetails(_ ev: RouterEvent) {
        let body = ev.rawPreview.isEmpty ? ev.summary : ev.rawPreview
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("# ACTIVITY DETAILS (\(ev.projectName))\nSource: dump-src\n\n```\n\(body)\n```", forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        controller?.setRouterState(.copied, holdDuration: 1.2)
    }
}
