import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

extension MainAppWindowController {
    // MARK: Tab 1 - Projects (Gallery & List Cards + Onboarding)

    func makeActiveBadgePill() -> NSBox {
        let bStack = NSStackView()
        bStack.orientation = .horizontal
        bStack.alignment = .centerY
        bStack.edgeInsets = NSEdgeInsets(top: 0, left: 9, bottom: 0, right: 9)
        bStack.setContentHuggingPriority(.required, for: .horizontal)
        bStack.setContentHuggingPriority(.required, for: .vertical)

        let badgeLbl = NSTextField(labelWithString: L10n.t("● Active", "● Actif"))
        badgeLbl.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        badgeLbl.textColor = .systemGreen
        badgeLbl.setContentHuggingPriority(.required, for: .horizontal)
        badgeLbl.setContentHuggingPriority(.required, for: .vertical)
        badgeLbl.setContentCompressionResistancePriority(.required, for: .horizontal)
        bStack.addArrangedSubview(badgeLbl)

        let badgeBox = NSBox()
        badgeBox.boxType = .custom
        badgeBox.cornerRadius = 6
        badgeBox.borderWidth = 0
        badgeBox.contentViewMargins = .zero
        badgeBox.fillColor = NSColor.systemGreen.withAlphaComponent(0.15)
        badgeBox.setContentHuggingPriority(.required, for: .horizontal)
        badgeBox.setContentHuggingPriority(.required, for: .vertical)
        badgeBox.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeBox.heightAnchor.constraint(equalToConstant: 22).isActive = true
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
        return badgeBox
    }

    func makeProjectCard(ws: ProjectWorkspace, isActive: Bool, gallery: Bool) -> NSBox {
        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = gallery ? 12 : 11
        cardStack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.spacing = 12
        topRow.alignment = .centerY

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        let iconSize: CGFloat = gallery ? 40 : 34
        iconView.widthAnchor.constraint(equalToConstant: iconSize).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: iconSize).isActive = true
        iconView.image = cachedFileIcon(forPath: ws.path)
        topRow.addArrangedSubview(iconView)

        let infoStack = NSStackView()
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 3

        let nameLbl = NSTextField(labelWithString: ws.name)
        nameLbl.font = NSFont.systemFont(ofSize: gallery ? 15.5 : 16, weight: .semibold)
        nameLbl.lineBreakMode = .byTruncatingTail
        infoStack.addArrangedSubview(nameLbl)

        let pathLbl = NSTextField(labelWithString: abbreviateHomePath(ws.path))
        pathLbl.font = NSFont.systemFont(ofSize: 11.5)
        pathLbl.textColor = .secondaryLabelColor
        pathLbl.lineBreakMode = .byTruncatingMiddle
        infoStack.addArrangedSubview(pathLbl)

        topRow.addArrangedSubview(infoStack)

        let tSpacer = NSView()
        tSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(tSpacer)

        if isActive {
            topRow.addArrangedSubview(makeActiveBadgePill())
        } else {
            let useBtn = makeActionButton(
                gallery ? L10n.t("Use", "Activer") : L10n.t("Use This Folder", "Utiliser ce dossier"),
                symbol: "checkmark.circle",
                controlSize: gallery ? .small : .regular
            ) { [weak self] in
                DispatchQueue.main.async {
                    self?.controller?.switchWorkspace(id: ws.id)
                }
            }
            topRow.addArrangedSubview(useBtn)
        }

        cardStack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        cardStack.addArrangedSubview(sep)
        sep.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 8
        bottomRow.alignment = .centerY

        let shareFilesBtn = makeActionButton(
            gallery ? L10n.t("Share", "Partager") : L10n.t("Share Files", "Partager"),
            symbol: "doc.on.clipboard",
            controlSize: .small
        ) { [weak self] in
            self?.controller?.switchWorkspace(id: ws.id)
            self?.controller?.onDumpSrc()
        }
        bottomRow.addArrangedSubview(shareFilesBtn)

        let finderBtn = makeActionButton(
            gallery ? "Finder" : L10n.t("Open in Finder", "Ouvrir dans le Finder"),
            symbol: "folder",
            controlSize: .small
        ) {
            NSWorkspace.shared.activateFileViewerSelecting([ws.url])
        }
        bottomRow.addArrangedSubview(finderBtn)

        if FileManager.default.fileExists(atPath: ws.url.appendingPathComponent(".git").path) {
            let gitBtn = makeActionButton("Git", symbol: "arrow.triangle.branch", controlSize: .small) { [weak self] in
                self?.controller?.switchWorkspace(id: ws.id)
                self?.switchTab(.git)
            }
            bottomRow.addArrangedSubview(gitBtn)
        }

        let safeToggle = ActionButton(
            checkboxWithTitle: gallery ? L10n.t("Preview", "Aperçu") : L10n.t("Safe Preview", "Mode aperçu"),
            target: nil,
            action: nil
        )
        safeToggle.controlSize = .small
        safeToggle.font = NSFont.systemFont(ofSize: 11.5)
        safeToggle.toolTip = L10n.t("Preview changes without touching files on disk", "Tester sans modifier vos fichiers")
        safeToggle.state = ws.dryRun ? .on : .off
        safeToggle.onAction = { [weak self] in
            let nextDry = (safeToggle.state == .on)
            WorkspaceStore.shared.setDryRun(for: ws.id, nextDry)
            if ws.id == WorkspaceStore.shared.activeWorkspaceId {
                self?.controller?.syncWithActiveWorkspace()
            }
        }
        safeToggle.target = safeToggle
        safeToggle.action = #selector(ActionButton.triggerAction)
        bottomRow.addArrangedSubview(safeToggle)

        let bSpacer = NSView()
        bSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        bottomRow.addArrangedSubview(bSpacer)

        let removeBtn = makeActionButton(
            gallery ? "" : L10n.t("Remove", "Retirer"),
            symbol: "xmark.circle",
            controlSize: .small
        ) { [weak self] in
            DispatchQueue.main.async {
                WorkspaceStore.shared.remove(id: ws.id)
                self?.controller?.syncWithActiveWorkspace()
            }
        }
        removeBtn.toolTip = L10n.t("Remove from list (files stay on disk)", "Retirer de la liste (fichiers conservés)")
        bottomRow.addArrangedSubview(removeBtn)

        cardStack.addArrangedSubview(bottomRow)
        bottomRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        return makeGlassCardBox(highlighted: isActive, innerStack: cardStack)
    }

    func reloadProjectsView() {
        let stack = projectsStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let galleryMode = CommandSettingsStore.shared.settings.projectsGalleryMode

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 10

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 4

        let titleLbl = NSTextField(labelWithString: L10n.t("Folders", "Dossiers"))
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        let subLbl = NSTextField(labelWithString: L10n.t(
            "Choose the folder or Obsidian vault where your files live (⌘⇧F to switch anytime).",
            "Choisissez le dossier ou le coffre Obsidian où vivent vos fichiers (⌘⇧F pour changer)."
        ))
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(spacer)

        let layoutSeg = NSSegmentedControl(labels: ["", ""], trackingMode: .selectOne, target: self, action: #selector(onProjectsLayoutChanged(_:)))
        if let gImg = makeSymbol("square.grid.2x2", pointSize: 12, weight: .medium) {
            layoutSeg.setImage(gImg, forSegment: 0)
        } else {
            layoutSeg.setLabel(L10n.t("Gallery", "Galerie"), forSegment: 0)
        }
        if let lImg = makeSymbol("list.bullet", pointSize: 12, weight: .medium) {
            layoutSeg.setImage(lImg, forSegment: 1)
        } else {
            layoutSeg.setLabel(L10n.t("List", "Liste"), forSegment: 1)
        }
        layoutSeg.setToolTip(L10n.t("Gallery View", "Vue Galerie"), forSegment: 0)
        layoutSeg.setToolTip(L10n.t("List View", "Vue Liste"), forSegment: 1)
        layoutSeg.selectedSegment = galleryMode ? 0 : 1
        headerRow.addArrangedSubview(layoutSeg)

        let addBtn = makeActionButton(L10n.t("Add Folder…", "Ajouter un dossier…"), symbol: "folder.badge.plus", accent: true) { [weak self] in
            self?.controller?.promptAddProject()
        }
        headerRow.addArrangedSubview(addBtn)

        stack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        let workspaces = WorkspaceStore.shared.workspaces
        if workspaces.isEmpty {
            let wStack = NSStackView()
            wStack.orientation = .vertical
            wStack.alignment = .centerX
            wStack.spacing = 14
            wStack.edgeInsets = NSEdgeInsets(top: 34, left: 30, bottom: 34, right: 30)

            if let heroIcon = makeSymbol("folder.badge.plus", pointSize: 42, weight: .regular, color: .controlAccentColor) {
                wStack.addArrangedSubview(NSImageView(image: heroIcon))
            }

            let wTitle = NSTextField(labelWithString: L10n.t(
                "Welcome! Connect your first folder or Obsidian vault",
                "Bienvenue ! Connectez votre premier dossier ou coffre Obsidian"
            ))
            wTitle.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
            wStack.addArrangedSubview(wTitle)

            let steps = NSTextField(labelWithString: L10n.t(
                "1. Pick a folder below   →   2. Copy text from any AI   →   3. Files update automatically",
                "1. Choisissez un dossier   →   2. Copiez depuis n'importe quelle IA   →   3. Vos fichiers se mettent à jour"
            ))
            steps.font = NSFont.systemFont(ofSize: 13)
            steps.textColor = .secondaryLabelColor
            wStack.addArrangedSubview(steps)

            let pickBtn = makeActionButton(L10n.t("Choose a Folder…", "Choisir un dossier…"), symbol: "plus", accent: true) { [weak self] in
                self?.controller?.promptAddProject()
            }
            wStack.addArrangedSubview(pickBtn)

            let welcomeCard = makeGlassCardBox(highlighted: true, innerStack: wStack)
            stack.addArrangedSubview(welcomeCard)
            welcomeCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        let activeId = WorkspaceStore.shared.activeWorkspaceId
        let useTwoColumns = galleryMode && (contentHost.bounds.width == 0 || contentHost.bounds.width >= 520)
        lastProjectsTwoColState = useTwoColumns
        if useTwoColumns {
            var idx = 0
            while idx < workspaces.count {
                let rowStack = NSStackView()
                rowStack.orientation = .horizontal
                rowStack.distribution = .fillEqually
                rowStack.spacing = 14
                rowStack.alignment = .top

                let ws1 = workspaces[idx]
                rowStack.addArrangedSubview(makeProjectCard(ws: ws1, isActive: ws1.id == activeId, gallery: true))

                if idx + 1 < workspaces.count {
                    let ws2 = workspaces[idx + 1]
                    rowStack.addArrangedSubview(makeProjectCard(ws: ws2, isActive: ws2.id == activeId, gallery: true))
                } else {
                    let placeholder = NSView()
                    placeholder.translatesAutoresizingMaskIntoConstraints = false
                    rowStack.addArrangedSubview(placeholder)
                }

                stack.addArrangedSubview(rowStack)
                rowStack.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
                idx += 2
            }
        } else {
            for ws in workspaces {
                let card = makeProjectCard(ws: ws, isActive: ws.id == activeId, gallery: false)
                stack.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            }
        }
    }
}
