import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

final class SkillsPageController: NSObject, NSSearchFieldDelegate {
    let view = NSView()
    weak var menuController: MenuBarController?

    private var titleLbl: NSTextField!
    private var subLbl: NSTextField!
    private var managerBtn: ActionButton!
    private var shareSkillsBtn: ActionButton!
    private var newFolderBtn: ActionButton!
    private var newSkillBtn: ActionButton!

    private var folderPopup: NSPopUpButton!
    private var searchField: NSSearchField!
    private var folderToggleRow: NSStackView!
    private var skillsScroll: NSScrollView!
    private var skillsStack: NSStackView!
    private var lastRenderKey: String = ""
    private var lastPopupSig: String = ""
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

        titleLbl = NSTextField(labelWithString: "Skills")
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

        managerBtn = makeActionButton(L10n.t("Manager Prompt", "Gestionnaire"), symbol: "doc.on.clipboard", accent: true) { [weak self] in
            self?.menuController?.onCopyManagerPrompt()
        }
        headerRow.addArrangedSubview(managerBtn)

        shareSkillsBtn = makeActionButton(L10n.t("Share (⌘⇧S)", "Partager (⌘⇧S)"), symbol: "sparkles") { [weak self] in
            self?.menuController?.onDumpSkills()
        }
        headerRow.addArrangedSubview(shareSkillsBtn)

        let filterBar = NSStackView()
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.orientation = .horizontal
        filterBar.spacing = 8
        filterBar.alignment = .centerY
        filterBar.setContentHuggingPriority(.required, for: .vertical)
        filterBar.setContentCompressionResistancePriority(.required, for: .vertical)

        folderPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        folderPopup.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        folderPopup.target = self
        folderPopup.action = #selector(onFilterChanged)
        filterBar.addArrangedSubview(folderPopup)

        folderToggleRow = NSStackView()
        folderToggleRow.orientation = .horizontal
        folderToggleRow.spacing = 6
        filterBar.addArrangedSubview(folderToggleRow)

        searchField = NSSearchField()
        searchField.delegate = self
        searchField.setContentHuggingPriority(.init(1), for: .horizontal)
        searchField.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        filterBar.addArrangedSubview(searchField)

        newFolderBtn = makeActionButton(L10n.t("Folder", "Dossier"), symbol: "folder.badge.plus", controlSize: .small) { [weak self] in
            self?.promptNewFolder()
        }
        filterBar.addArrangedSubview(newFolderBtn)

        newSkillBtn = makeActionButton(L10n.t("New Skill", "Nouvelle"), symbol: "plus", controlSize: .small) { [weak self] in
            let folder = self?.selectedFolderName() ?? "custom"
            SkillEditorWindowManager.shared.show(editing: nil, defaultFolder: folder)
        }
        filterBar.addArrangedSubview(newSkillBtn)

        let finderBtn = makeActionButton("", symbol: "folder", controlSize: .small) {
            NSWorkspace.shared.activateFileViewerSelecting([SkillStore.shared.skillsRoot])
        }
        finderBtn.toolTip = L10n.t("Open Skills Folder in Finder", "Ouvrir le dossier des compétences")
        filterBar.addArrangedSubview(finderBtn)

        let pane = makeScrollableStackPane()
        skillsScroll = pane.scroll
        skillsScroll.translatesAutoresizingMaskIntoConstraints = false
        skillsStack = pane.stack
        skillsStack.edgeInsets = NSEdgeInsets(top: 6, left: 28, bottom: 28, right: 28)
        skillsStack.spacing = 10

        view.addSubview(headerRow)
        view.addSubview(filterBar)
        view.addSubview(skillsScroll)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            filterBar.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            filterBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            filterBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            skillsScroll.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 12),
            skillsScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skillsScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            skillsScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func selectedFolderName() -> String? {
        let rep = folderPopup.selectedItem?.representedObject as? String
        if rep == "__all__" || rep == "__active__" { return nil }
        return rep
    }

    func reload() {
        let foldersSig = "\(L10n.isFrench)|\(SkillStore.shared.folders.joined(separator: ","))"
        if foldersSig != lastPopupSig {
            lastPopupSig = foldersSig
            titleLbl.stringValue = L10n.t("Skills & Prompts", "Compétences & Prompts")
            subLbl.stringValue = L10n.t(
                "Organize prompts in folders, toggle active ones, and copy the Manager Prompt.",
                "Organisez vos prompts par dossiers, activez ceux utiles et copiez le Gestionnaire."
            )
            managerBtn.title = L10n.t("Manager Prompt", "Copier Gestionnaire")
            shareSkillsBtn.title = L10n.t("Share (⌘⇧S)", "Partager (⌘⇧S)")
            newFolderBtn.title = L10n.t("Folder", "Dossier")
            newSkillBtn.title = L10n.t("New Skill", "Nouvelle")
            searchField.placeholderString = L10n.t("Search skills…", "Rechercher…")

            let prevRep = (folderPopup.selectedItem?.representedObject as? String) ?? "__all__"
            folderPopup.removeAllItems()

            let allItem = NSMenuItem(title: L10n.t("All Folders", "Tous les dossiers"), action: nil, keyEquivalent: "")
            allItem.representedObject = "__all__"
            folderPopup.menu?.addItem(allItem)

            let actItem = NSMenuItem(title: L10n.t("Active Only", "Actives uniquement"), action: nil, keyEquivalent: "")
            actItem.representedObject = "__active__"
            folderPopup.menu?.addItem(actItem)

            for f in SkillStore.shared.folders {
                let item = NSMenuItem(title: "\(f)/", action: nil, keyEquivalent: "")
                item.representedObject = f
                folderPopup.menu?.addItem(item)
            }

            if let idx = (0..<folderPopup.numberOfItems).first(where: { (folderPopup.item(at: $0)?.representedObject as? String) == prevRep }) {
                folderPopup.selectItem(at: idx)
            } else {
                folderPopup.selectItem(at: 0)
            }
        }

        reloadCards()
    }

    private func reloadCards() {
        let rep = (folderPopup.selectedItem?.representedObject as? String) ?? "__all__"
        let q = searchField.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let skillsSig = SkillStore.shared.skills.map { "\($0.relPath):\($0.isActive):\($0.name)" }.joined(separator: "|")
        let renderKey = "\(rep)|\(q)|\(skillsSig)|\(isLightThemeActive())|\(L10n.isFrench)"
        if renderKey == lastRenderKey && !skillsStack.arrangedSubviews.isEmpty {
            return
        }
        lastRenderKey = renderKey

        folderToggleRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let folder = selectedFolderName() {
            let enableFolderBtn = makeActionButton(L10n.t("Enable All", "Tout activer"), controlSize: .small) {
                SkillStore.shared.setFolderActive(folder, true)
            }
            let disableFolderBtn = makeActionButton(L10n.t("Disable All", "Tout désactiver"), controlSize: .small) {
                SkillStore.shared.setFolderActive(folder, false)
            }
            folderToggleRow.addArrangedSubview(enableFolderBtn)
            folderToggleRow.addArrangedSubview(disableFolderBtn)
        }

        let stack = skillsStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let filtered = SkillStore.shared.skills.filter { s in
            if rep == "__active__" && !s.isActive { return false }
            if rep != "__all__" && rep != "__active__" && s.folder != rep { return false }
            if !q.isEmpty {
                let hay = "\(s.name) \(s.description) \(s.relPath) \(s.tags.joined(separator: " "))".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }

        if filtered.isEmpty {
            let emptyStack = NSStackView()
            emptyStack.orientation = .vertical
            emptyStack.alignment = .centerX
            emptyStack.spacing = 12
            emptyStack.edgeInsets = NSEdgeInsets(top: 34, left: 30, bottom: 34, right: 30)

            if let ico = makeSymbol("sparkles", pointSize: 36, weight: .regular, color: .controlAccentColor) {
                emptyStack.addArrangedSubview(NSImageView(image: ico))
            }
            let eTitle = NSTextField(labelWithString: L10n.t("No skills yet", "Aucune compétence pour l'instant"))
            eTitle.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
            let eSub = NSTextField(labelWithString: L10n.t(
                "Create a folder and add your first skill, or ask an AI using @@skill-create.",
                "Créez un dossier et votre première compétence, ou utilisez @@skill-create avec l'IA."
            ))
            eSub.font = NSFont.systemFont(ofSize: 12.5)
            eSub.textColor = .secondaryLabelColor
            let createBtn = makeActionButton(L10n.t("Create First Skill", "Créer une compétence"), symbol: "plus", accent: true) { [weak self] in
                let folder = self?.selectedFolderName() ?? "custom"
                SkillEditorWindowManager.shared.show(editing: nil, defaultFolder: folder)
            }
            emptyStack.addArrangedSubview(eTitle)
            emptyStack.addArrangedSubview(eSub)
            emptyStack.addArrangedSubview(createBtn)

            let card = makeGlassCardBox(highlighted: false, innerStack: emptyStack)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        for s in filtered {
            let card = makeSkillCard(s)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
        }
    }

    private func makeSkillCard(_ skill: SkillItem) -> NSBox {
        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 10
        cardStack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.spacing = 10
        topRow.alignment = .centerY

        let infoStack = NSStackView()
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 3
        infoStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let titleRow = NSStackView()
        titleRow.orientation = .horizontal
        titleRow.spacing = 8
        titleRow.alignment = .centerY

        let nameLbl = NSTextField(labelWithString: skill.name)
        nameLbl.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        titleRow.addArrangedSubview(nameLbl)

        let folderLbl = NSTextField(labelWithString: "\(skill.folder)/")
        folderLbl.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        folderLbl.textColor = .systemBlue
        titleRow.addArrangedSubview(folderLbl)

        let langLbl = NSTextField(labelWithString: skill.language.uppercased())
        langLbl.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        langLbl.textColor = .secondaryLabelColor
        titleRow.addArrangedSubview(langLbl)

        let tokLbl = NSTextField(labelWithString: "~\(formatTokenCount(skill.estimatedTokens)) tok")
        tokLbl.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        tokLbl.textColor = .tertiaryLabelColor
        titleRow.addArrangedSubview(tokLbl)

        infoStack.addArrangedSubview(titleRow)

        let descText = skill.description.isEmpty ? skill.relPath : skill.description
        let descLbl = NSTextField(labelWithString: descText)
        descLbl.font = NSFont.systemFont(ofSize: 12)
        descLbl.textColor = .secondaryLabelColor
        descLbl.lineBreakMode = .byTruncatingTail
        infoStack.addArrangedSubview(descLbl)

        topRow.addArrangedSubview(infoStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        topRow.addArrangedSubview(spacer)

        let sw = makeActionSwitch(isOn: skill.isActive) { isOn in
            SkillStore.shared.setActive(skill.relPath, isOn)
        }
        topRow.addArrangedSubview(sw)

        cardStack.addArrangedSubview(topRow)
        topRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
        cardStack.addArrangedSubview(sep)
        sep.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        btnRow.alignment = .centerY

        let copyBtn = makeActionButton(L10n.t("Copy Prompt", "Copier"), symbol: "doc.on.clipboard", controlSize: .small) { [weak self] in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(skill.body.isEmpty ? skill.rawContent : skill.body, forType: .string)
            pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            self?.menuController?.setRouterState(.copied, holdDuration: 1.2)
        }
        btnRow.addArrangedSubview(copyBtn)

        let editBtn = makeActionButton(L10n.t("Edit", "Modifier"), symbol: "pencil", controlSize: .small) {
            SkillEditorWindowManager.shared.show(editing: skill)
        }
        btnRow.addArrangedSubview(editBtn)

        let improveBtn = makeActionButton(L10n.t("Improve with AI", "Améliorer avec l'IA"), symbol: "wand.and.stars", controlSize: .small) { [weak self] in
            let prompt = SkillStore.shared.buildSkillImprovementPrompt(for: skill)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(prompt, forType: .string)
            pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            self?.menuController?.setRouterState(.copied, holdDuration: 1.2)
        }
        btnRow.addArrangedSubview(improveBtn)

        let bSpacer = NSView()
        bSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        btnRow.addArrangedSubview(bSpacer)

        let trashBtn = makeActionButton("", symbol: "trash", controlSize: .small) {
            try? FileManager.default.trashItem(at: skill.fileURL, resultingItemURL: nil)
            SkillStore.shared.reload()
        }
        trashBtn.toolTip = L10n.t("Move Skill to Trash", "Mettre à la corbeille")
        btnRow.addArrangedSubview(trashBtn)

        cardStack.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        return makeGlassCardBox(highlighted: false, innerStack: cardStack)
    }

    private func promptNewFolder() {
        let alert = NSAlert()
        alert.messageText = L10n.t("New Skill Folder", "Nouveau dossier de compétences")
        alert.informativeText = L10n.t("Group related prompts (e.g. coding, law-obsidian).", "Regroupez vos prompts par thème (ex: coding, droit).")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "custom"
        alert.accessoryView = input
        alert.addButton(withTitle: L10n.t("Create", "Créer"))
        alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))
        if alert.runModal() == .alertFirstButtonReturn {
            _ = SkillStore.shared.createFolder(input.stringValue)
        }
    }

    @objc private func onFilterChanged() {
        reloadCards()
    }

    func controlTextDidChange(_ obj: Notification) {
        reloadCards()
    }
}
