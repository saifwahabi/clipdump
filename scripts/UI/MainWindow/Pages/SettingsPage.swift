import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

extension MainAppWindowController {
    // MARK: Tab 4 - Friendly Apple Settings

    func reloadSettingsView() {
        let stack = settingsStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let titleLbl = NSTextField(labelWithString: L10n.t("Settings", "Réglages"))
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        let subLbl = NSTextField(labelWithString: L10n.t(
            "Simple controls to keep your Mac safe and tailored to how you work.",
            "Des réglages simples pour garder votre Mac sûr et adapté à votre façon de travailler."
        ))
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        stack.addArrangedSubview(titleLbl)
        stack.addArrangedSubview(subLbl)

        func makeSettingRow(title: String, subtitle: String, control: NSView) -> NSStackView {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)

            let txt = NSStackView()
            txt.orientation = .vertical
            txt.alignment = .leading
            txt.spacing = 2
            let t = NSTextField(labelWithString: title)
            t.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
            let s = NSTextField(labelWithString: subtitle)
            s.font = NSFont.systemFont(ofSize: 11.5)
            s.textColor = .secondaryLabelColor
            txt.addArrangedSubview(t)
            txt.addArrangedSubview(s)
            row.addArrangedSubview(txt)

            let sp = NSView()
            sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)
            row.addArrangedSubview(control)
            return row
        }

        let s = CommandSettingsStore.shared.settings

        // Group 0: Appearance & Language
        let g0Title = NSTextField(labelWithString: L10n.t("Appearance & Language", "Apparence et langue"))
        g0Title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        g0Title.textColor = .secondaryLabelColor
        stack.addArrangedSubview(g0Title)

        let c0Stack = NSStackView()
        c0Stack.orientation = .vertical
        c0Stack.alignment = .leading
        c0Stack.spacing = 0
        c0Stack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        let themeChoices: [AppTheme] = [.light, .dark, .system]
        let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for t in themeChoices { themePopup.addItem(withTitle: t.displayTitle) }
        if let idx = themeChoices.firstIndex(of: s.theme) { themePopup.selectItem(at: idx) }
        themePopup.target = self
        themePopup.action = #selector(onSettingsThemePopup(_:))

        let tr = makeSettingRow(
            title: L10n.t("Theme", "Thème"),
            subtitle: L10n.t(
                "Clean Apple Light style by default, or switch to Dark / macOS Automatic.",
                "Style Apple clair par défaut, ou passez en sombre / automatique."
            ),
            control: themePopup
        )
        c0Stack.addArrangedSubview(tr)
        tr.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let sep0 = NSBox(); sep0.boxType = .separator; sep0.translatesAutoresizingMaskIntoConstraints = false
        c0Stack.addArrangedSubview(sep0)
        sep0.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let langChoices: [AppLanguage] = [.auto, .english, .french]
        let langPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for l in langChoices { langPopup.addItem(withTitle: l.displayTitle) }
        if let idx = langChoices.firstIndex(of: s.language) { langPopup.selectItem(at: idx) }
        langPopup.target = self
        langPopup.action = #selector(onSettingsLanguagePopup(_:))

        let lr = makeSettingRow(
            title: L10n.t("App Language", "Langue de l'interface"),
            subtitle: L10n.t(
                "AI instructions work in both English and French at all times.",
                "Les instructions IA fonctionnent en français et en anglais à tout moment."
            ),
            control: langPopup
        )
        c0Stack.addArrangedSubview(lr)
        lr.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let sepCLI = NSBox(); sepCLI.boxType = .separator; sepCLI.translatesAutoresizingMaskIntoConstraints = false
        c0Stack.addArrangedSubview(sepCLI)
        sepCLI.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let cliControls = NSStackView()
        cliControls.orientation = .horizontal
        cliControls.spacing = 6
        let existingCLI = CLIShellInstaller.installedCLIPath()
        let cliBtnTitle = existingCLI == nil
            ? L10n.t("Install 'clipdump' in PATH", "Installer 'clipdump' dans PATH")
            : L10n.t("Reinstall 'clipdump'", "Réinstaller 'clipdump'")
        let cliInstallBtn = makeActionButton(cliBtnTitle, symbol: "terminal", controlSize: .small) { [weak self] in
            self?.controller?.installCLICommand()
        }
        cliControls.addArrangedSubview(cliInstallBtn)
        if existingCLI != nil {
            let cliRemoveBtn = makeActionButton(L10n.t("Uninstall", "Désinstaller"), symbol: "trash", controlSize: .small) { [weak self] in
                self?.controller?.uninstallCLICommand()
            }
            cliControls.addArrangedSubview(cliRemoveBtn)
        }
        let cliSubtitle = existingCLI.map {
            L10n.t("Installed at \($0) · Run `clipdump` from any Terminal.", "Installé dans \($0) · Exécutez `clipdump` dans le Terminal.")
        } ?? L10n.t(
            "Install the `clipdump` shell command in PATH (just like VS Code).",
            "Installe la commande Terminal `clipdump` dans votre PATH (comme VS Code)."
        )
        let cliRow = makeSettingRow(
            title: L10n.t("Terminal Command (clipdump)", "Commande Terminal (clipdump)"),
            subtitle: cliSubtitle,
            control: cliControls
        )
        c0Stack.addArrangedSubview(cliRow)
        cliRow.widthAnchor.constraint(equalTo: c0Stack.widthAnchor, constant: -32).isActive = true

        let card0 = makeGlassCardBox(highlighted: false, innerStack: c0Stack)
        stack.addArrangedSubview(card0)
        card0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Group 0B: API Secrets Vault (macOS Keychain)
        let gSecretsTitle = NSTextField(labelWithString: L10n.t("API Secrets (Keychain Vault)", "Secrets API (Trousseau macOS)"))
        gSecretsTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        gSecretsTitle.textColor = .secondaryLabelColor
        stack.addArrangedSubview(gSecretsTitle)

        let secStack = NSStackView()
        secStack.orientation = .vertical
        secStack.alignment = .leading
        secStack.spacing = 8
        secStack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

        let secInfo = NSTextField(labelWithString: L10n.t(
            "Use {{secret:NAME}} in @@api / @@ws commands. Raw values stay in Keychain and are scrubbed from AI responses.",
            "Utilisez {{secret:NAME}} dans @@api / @@ws. Les valeurs restent dans le Trousseau et sont masquées des réponses."
        ))
        secInfo.font = NSFont.systemFont(ofSize: 11.5)
        secInfo.textColor = .secondaryLabelColor
        secInfo.lineBreakMode = .byWordWrapping
        secStack.addArrangedSubview(secInfo)
        secInfo.widthAnchor.constraint(equalTo: secStack.widthAnchor, constant: -32).isActive = true

        let secAddRow = NSStackView()
        secAddRow.orientation = .horizontal
        secAddRow.spacing = 8
        let sNameField = NSTextField()
        sNameField.placeholderString = "TEST_JWT"
        sNameField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        sNameField.widthAnchor.constraint(equalToConstant: 150).isActive = true
        apiSecretNameFieldRef = sNameField
        let sValField = NSSecureTextField()
        sValField.placeholderString = L10n.t("Secret / token value…", "Valeur du secret / jeton…")
        sValField.setContentHuggingPriority(.init(1), for: .horizontal)
        apiSecretValueFieldRef = sValField
        let sSaveBtn = makeActionButton(L10n.t("Save", "Enregistrer"), symbol: "key.fill", controlSize: .small) { [weak self] in
            guard let self = self else { return }
            let n = APISecretVault.sanitizeName(self.apiSecretNameFieldRef?.stringValue ?? "")
            let v = self.apiSecretValueFieldRef?.stringValue ?? ""
            guard !n.isEmpty, !v.isEmpty else { return }
            try? APISecretVault.set(name: n, value: v)
            self.apiSecretNameFieldRef?.stringValue = ""
            self.apiSecretValueFieldRef?.stringValue = ""
            self.invalidateTabs([.settings])
        }
        secAddRow.addArrangedSubview(sNameField)
        secAddRow.addArrangedSubview(sValField)
        secAddRow.addArrangedSubview(sSaveBtn)
        secStack.addArrangedSubview(secAddRow)
        secAddRow.widthAnchor.constraint(equalTo: secStack.widthAnchor, constant: -32).isActive = true

        let secretNames = APISecretVault.listNames()
        for keyName in secretNames {
            let kRow = NSStackView()
            kRow.orientation = .horizontal
            kRow.alignment = .centerY
            kRow.spacing = 8
            let kLbl = NSTextField(labelWithString: "\(keyName)  ·  {{secret:\(keyName)}}")
            kLbl.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            let kSp = NSView(); kSp.setContentHuggingPriority(.init(1), for: .horizontal)
            let cpBtn = makeActionButton(L10n.t("Copy Tag", "Copier"), symbol: "doc.on.clipboard", controlSize: .small) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("{{secret:\(keyName)}}", forType: .string)
            }
            let delBtn = makeActionButton(L10n.t("Remove", "Retirer"), symbol: "trash", controlSize: .small) { [weak self] in
                APISecretVault.delete(name: keyName)
                self?.invalidateTabs([.settings])
            }
            kRow.addArrangedSubview(kLbl)
            kRow.addArrangedSubview(kSp)
            kRow.addArrangedSubview(cpBtn)
            kRow.addArrangedSubview(delBtn)
            secStack.addArrangedSubview(kRow)
            kRow.widthAnchor.constraint(equalTo: secStack.widthAnchor, constant: -32).isActive = true
        }

        let cardSecrets = makeGlassCardBox(highlighted: false, innerStack: secStack)
        stack.addArrangedSubview(cardSecrets)
        cardSecrets.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Group 1: Clipboard & Safety
        let g1Title = NSTextField(labelWithString: L10n.t("Clipboard & Safety", "Presse-papiers et sécurité"))
        g1Title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        g1Title.textColor = .secondaryLabelColor
        stack.addArrangedSubview(g1Title)

        let c1Stack = NSStackView()
        c1Stack.orientation = .vertical
        c1Stack.alignment = .leading
        c1Stack.spacing = 0
        c1Stack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        let watchSw = makeActionSwitch(isOn: controller?.active ?? true) { [weak self] _ in
            self?.controller?.toggleActive()
        }
        let r1 = makeSettingRow(
            title: L10n.t("Watch Clipboard Automatically", "Surveiller le presse-papiers automatiquement"),
            subtitle: L10n.t("Detects actions whenever you copy text from an AI.", "Détecte les instructions dès que vous copiez depuis une IA."),
            control: watchSw
        )
        c1Stack.addArrangedSubview(r1)
        r1.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let sepArrive = NSBox(); sepArrive.boxType = .separator; sepArrive.translatesAutoresizingMaskIntoConstraints = false
        c1Stack.addArrangedSubview(sepArrive)
        sepArrive.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let actionColorPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for choice in ActionColorChoice.allCases {
            actionColorPopup.addItem(withTitle: choice.displayTitle)
        }
        if let idx = ActionColorChoice.allCases.firstIndex(of: s.actionColor) {
            actionColorPopup.selectItem(at: idx)
        }
        actionColorPopup.target = self
        actionColorPopup.action = #selector(onSettingsActionColorPopup(_:))

        let rActionCol = makeSettingRow(
            title: L10n.t("Action State Color", "Couleur d'exécution"),
            subtitle: L10n.t(
                "Color shown on the tray icon and bot while running commands and saving files.",
                "Couleur affichée sur l'icône et le bot lors de l'exécution d'actions."
            ),
            control: actionColorPopup
        )
        c1Stack.addArrangedSubview(rActionCol)
        rActionCol.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let sep1 = NSBox(); sep1.boxType = .separator; sep1.translatesAutoresizingMaskIntoConstraints = false
        c1Stack.addArrangedSubview(sep1)
        sep1.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let drySw = makeActionSwitch(isOn: controller?.dryRun ?? false) { [weak self] _ in
            self?.controller?.toggleDryRun()
        }
        let r2 = makeSettingRow(
            title: L10n.t("Safe Preview Mode (Dry-Run)", "Mode aperçu sécurisé"),
            subtitle: L10n.t("Test what AI actions would do without changing any files.", "Teste les actions sans modifier vos fichiers sur le disque."),
            control: drySw
        )
        c1Stack.addArrangedSubview(r2)
        r2.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let sepSound = NSBox(); sepSound.boxType = .separator; sepSound.translatesAutoresizingMaskIntoConstraints = false
        c1Stack.addArrangedSubview(sepSound)
        sepSound.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let soundSw = makeActionSwitch(isOn: s.soundEnabled) { nextSound in
            CommandSettingsStore.shared.update(notify: false) { $0.soundEnabled = nextSound }
        }
        let rSound = makeSettingRow(
            title: L10n.t("Sound Effects", "Effets sonores"),
            subtitle: L10n.t("Play a subtle Apple chime when an action saves, copies, or fails.", "Joue un son discret lorsqu'une action réussit, copie ou échoue."),
            control: soundSw
        )
        c1Stack.addArrangedSubview(rSound)
        rSound.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let sep2 = NSBox(); sep2.boxType = .separator; sep2.translatesAutoresizingMaskIntoConstraints = false
        c1Stack.addArrangedSubview(sep2)
        sep2.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let shareFilesBtn = makeActionButton(L10n.t("Share Files…", "Partager…"), symbol: "doc.on.clipboard") { [weak self] in
            self?.controller?.onDumpSrc()
        }
        let r3 = makeSettingRow(
            title: L10n.t("Share Files with AI (⌘⇧D)", "Partager des fichiers (⌘⇧D)"),
            subtitle: L10n.t("Pick workspace files to copy for your AI, or press ⌘⇧D anywhere.", "Sélectionnez des fichiers à copier pour l'IA, ou utilisez ⌘⇧D."),
            control: shareFilesBtn
        )
        c1Stack.addArrangedSubview(r3)
        r3.widthAnchor.constraint(equalTo: c1Stack.widthAnchor, constant: -32).isActive = true

        let card1 = makeGlassCardBox(highlighted: false, innerStack: c1Stack)
        stack.addArrangedSubview(card1)
        card1.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Group 2: Per-Project Settings
        let allWorkspaces = WorkspaceStore.shared.workspaces
        let targetWS = allWorkspaces.first(where: { $0.id == settingsTargetWorkspaceId }) ?? WorkspaceStore.shared.activeWorkspace
        if let tws = targetWS {
            settingsTargetWorkspaceId = tws.id
        }

        let projHdrRow = NSStackView()
        projHdrRow.orientation = .horizontal
        projHdrRow.alignment = .centerY
        let g2Title = NSTextField(labelWithString: L10n.t("Per-Project Settings", "Réglages par projet"))
        g2Title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        g2Title.textColor = .secondaryLabelColor
        projHdrRow.addArrangedSubview(g2Title)

        let pHdrSpacer = NSView()
        pHdrSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        projHdrRow.addArrangedSubview(pHdrSpacer)

        if !allWorkspaces.isEmpty {
            let wsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
            for ws in allWorkspaces {
                let item = NSMenuItem(title: ws.name, action: nil, keyEquivalent: "")
                item.representedObject = ws.id
                wsPopup.menu?.addItem(item)
            }
            if let tid = settingsTargetWorkspaceId,
               let idx = allWorkspaces.firstIndex(where: { $0.id == tid }) {
                wsPopup.selectItem(at: idx)
            }
            wsPopup.target = self
            wsPopup.action = #selector(onSettingsTargetWorkspaceChanged(_:))
            projHdrRow.addArrangedSubview(wsPopup)
        }
        stack.addArrangedSubview(projHdrRow)
        projHdrRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        guard let ws = targetWS else {
            let emptyStack = NSStackView()
            emptyStack.edgeInsets = NSEdgeInsets(top: 18, left: 16, bottom: 18, right: 16)
            let lbl = NSTextField(labelWithString: L10n.t(
                "Add a folder in Folders first to configure per-folder settings.",
                "Ajoutez d'abord un dossier dans Dossiers pour le configurer ici."
            ))
            lbl.font = NSFont.systemFont(ofSize: 12.5)
            lbl.textColor = .secondaryLabelColor
            emptyStack.addArrangedSubview(lbl)
            let emptyCard = makeGlassCardBox(highlighted: false, innerStack: emptyStack)
            stack.addArrangedSubview(emptyCard)
            emptyCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        let ps = ws.settings
        let c2Stack = NSStackView()
        c2Stack.orientation = .vertical
        c2Stack.alignment = .leading
        c2Stack.spacing = 0
        c2Stack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        // Docs Folder Name row
        let docsControl = NSStackView()
        docsControl.orientation = .horizontal
        docsControl.spacing = 6
        let docsField = NSTextField()
        docsField.stringValue = ps.docsFolderName
        docsField.placeholderString = "docs"
        docsField.widthAnchor.constraint(equalToConstant: 140).isActive = true
        docsFolderFieldRef = docsField
        let docsApplyBtn = makeActionButton(L10n.t("Save", "Appliquer"), controlSize: .small) { [weak self] in
            guard let self = self else { return }
            let raw = self.docsFolderFieldRef?.stringValue ?? "docs"
            let clean = sanitizeDocsFolder(raw)
            self.docsFolderFieldRef?.stringValue = clean
            WorkspaceStore.shared.updateSettings(for: ws.id) { $0.docsFolderName = clean }
            if ws.id == WorkspaceStore.shared.activeWorkspaceId {
                self.controller?.indexer?.docsFolderName = clean
                self.controller?.indexer?.reindexAsync()
            }
        }
        docsControl.addArrangedSubview(docsField)
        docsControl.addArrangedSubview(docsApplyBtn)
        let dr0 = makeSettingRow(
            title: L10n.t("Docs Folder Name (@@docs)", "Nom du dossier de notes (@@docs)"),
            subtitle: L10n.t(
                "Folder inside \(ws.name) used by @@docs / @@notes and #tag indexing.",
                "Dossier dans \(ws.name) utilisé par @@docs / @@notes et les #tags."
            ),
            control: docsControl
        )
        c2Stack.addArrangedSubview(dr0)
        dr0.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let pSep0 = NSBox(); pSep0.boxType = .separator; pSep0.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(pSep0)
        pSep0.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        // Plans Folder Path row (Per-project file storage + live migration)
        let plansBlock = NSStackView()
        plansBlock.orientation = .vertical
        plansBlock.alignment = .leading
        plansBlock.spacing = 8
        plansBlock.edgeInsets = NSEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)

        let plansTop = NSStackView()
        plansTop.orientation = .horizontal
        plansTop.spacing = 8
        plansTop.alignment = .centerY

        let plansTxt = NSStackView()
        plansTxt.orientation = .vertical
        plansTxt.alignment = .leading
        plansTxt.spacing = 2
        plansTxt.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let plansTitleLbl = NSTextField(labelWithString: L10n.t("Goals Folder (@@goal / @@plan)", "Dossier des Objectifs (@@goal / @@plan)"))
        plansTitleLbl.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        let plansLocText = PlanStore.shared.displayLocation(for: ws.path)
        let plansSubLbl = NSTextField(labelWithString: L10n.t(
            "Currently: \(plansLocText) · Changing moves all goals of \(ws.name) automatically.",
            "Actuel : \(plansLocText) · Changer déplace automatiquement les objectifs de \(ws.name)."
        ))
        plansSubLbl.font = NSFont.systemFont(ofSize: 11.5)
        plansSubLbl.textColor = .secondaryLabelColor
        plansSubLbl.lineBreakMode = .byTruncatingMiddle
        plansTxt.addArrangedSubview(plansTitleLbl)
        plansTxt.addArrangedSubview(plansSubLbl)
        plansTop.addArrangedSubview(plansTxt)

        let pSp = NSView()
        pSp.setContentHuggingPriority(.init(1), for: .horizontal)
        plansTop.addArrangedSubview(pSp)

        let choosePlansBtn = makeActionButton(L10n.t("Choose…", "Choisir…"), symbol: "folder.badge.gearshape", controlSize: .small) { [weak self] in
            self?.choosePlansDirectory(for: ws)
        }
        plansTop.addArrangedSubview(choosePlansBtn)

        if !ps.plansFolderPath.isEmpty {
            let resetPlansBtn = makeActionButton(L10n.t("App Default", "Par défaut"), controlSize: .small) { [weak self] in
                self?.migratePlansDirectory(for: ws, to: "")
            }
            plansTop.addArrangedSubview(resetPlansBtn)
        }

        let openPlansDirBtn = makeActionButton("", symbol: "arrow.up.forward.app", controlSize: .small) {
            let dir = PlanStore.shared.plansDirectory(for: ws.path)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
        openPlansDirBtn.toolTip = L10n.t("Reveal Goals Folder in Finder", "Ouvrir le dossier des Objectifs dans le Finder")
        plansTop.addArrangedSubview(openPlansDirBtn)

        plansBlock.addArrangedSubview(plansTop)
        plansTop.widthAnchor.constraint(equalTo: plansBlock.widthAnchor, constant: -8).isActive = true

        let plansBottom = NSStackView()
        plansBottom.orientation = .horizontal
        plansBottom.spacing = 8
        plansBottom.alignment = .centerY

        let plansField = NSTextField()
        plansField.stringValue = ps.plansFolderPath
        plansField.placeholderString = L10n.t("Empty = App Files (or enter e.g. dump, docs/plans)", "Vide = Fichiers de l'app (ou ex: dump, docs/plans)")
        plansField.setContentHuggingPriority(.init(1), for: .horizontal)
        plansFolderFieldRef = plansField
        plansBottom.addArrangedSubview(plansField)

        let movePlansBtn = makeActionButton(L10n.t("Move Goals", "Déplacer"), symbol: "arrow.right.doc.on.clipboard", controlSize: .small) { [weak self] in
            let raw = self?.plansFolderFieldRef?.stringValue ?? ""
            self?.migratePlansDirectory(for: ws, to: raw)
        }
        plansBottom.addArrangedSubview(movePlansBtn)

        plansBlock.addArrangedSubview(plansBottom)
        plansBottom.widthAnchor.constraint(equalTo: plansBlock.widthAnchor, constant: -8).isActive = true

        c2Stack.addArrangedSubview(plansBlock)
        plansBlock.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let pSepPlans = NSBox(); pSepPlans.boxType = .separator; pSepPlans.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(pSepPlans)
        pSepPlans.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let wsDrySw = makeActionSwitch(isOn: ws.dryRun) { [weak self] nextDry in
            WorkspaceStore.shared.setDryRun(for: ws.id, nextDry)
            if ws.id == WorkspaceStore.shared.activeWorkspaceId {
                self?.controller?.syncWithActiveWorkspace()
            } else {
                self?.invalidateTabs([.projects, .settings])
            }
        }
        let drDry = makeSettingRow(
            title: L10n.t("Safe Preview Mode (\(ws.name))", "Mode aperçu sécurisé (\(ws.name))"),
            subtitle: L10n.t("Preview changes without modifying files in this folder.", "Teste les actions sans modifier les fichiers de ce dossier."),
            control: wsDrySw
        )
        c2Stack.addArrangedSubview(drDry)
        drDry.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let pSep1 = NSBox(); pSep1.boxType = .separator; pSep1.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(pSep1)
        pSep1.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let cpModes: [GitCheckpointMode] = [.turn, .manual, .off]
        let cpPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for m in cpModes { cpPopup.addItem(withTitle: m.displayTitle) }
        if let idx = cpModes.firstIndex(of: ps.gitCheckpointMode) { cpPopup.selectItem(at: idx) }
        cpPopup.target = self
        cpPopup.action = #selector(onSettingsGitCheckpointPopup(_:))
        let srGit = makeSettingRow(
            title: L10n.t("Git Turn Checkpoints", "Points de sauvegarde Git"),
            subtitle: L10n.t("Automatically commits mutated files after successful AI response turns.", "Enregistre automatiquement un commit propre par réponse IA réussie."),
            control: cpPopup
        )
        c2Stack.addArrangedSubview(srGit)
        srGit.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let pSepGit = NSBox(); pSepGit.boxType = .separator; pSepGit.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(pSepGit)
        pSepGit.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let secModes: [CommandSecurityMode] = [.prompt, .allowlist, .auto]
        let secPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for m in secModes { secPopup.addItem(withTitle: m.displayTitle) }
        if let idx = secModes.firstIndex(of: ps.commandSecurityMode) { secPopup.selectItem(at: idx) }
        secPopup.target = self
        secPopup.action = #selector(onSettingsSecurityPopup(_:))
        let sr1 = makeSettingRow(
            title: L10n.t("Command Permission Level", "Autorisation des commandes"),
            subtitle: L10n.t("Recommended: keep 'Ask me every time' enabled for safety.", "Recommandé : gardez « Toujours me demander » activé."),
            control: secPopup
        )
        c2Stack.addArrangedSubview(sr1)
        sr1.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let sSep1 = NSBox(); sSep1.boxType = .separator; sSep1.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(sSep1)
        sSep1.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let copyModes: [CommandCopyMode] = [.standalone, .explicit, .always]
        let copyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for c in copyModes { copyPopup.addItem(withTitle: c.displayTitle) }
        if let idx = copyModes.firstIndex(of: ps.commandCopyMode) { copyPopup.selectItem(at: idx) }
        copyPopup.target = self
        copyPopup.action = #selector(onSettingsCopyPopup(_:))
        let sr2 = makeSettingRow(
            title: L10n.t("Share Command Output Back to AI", "Copier la sortie vers l'IA"),
            subtitle: L10n.t("Keeps normal multi-step edits uninterrupted.", "Préserve votre presse-papiers pendant les modifications multiples."),
            control: copyPopup
        )
        c2Stack.addArrangedSubview(sr2)
        sr2.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let sSep2 = NSBox(); sSep2.boxType = .separator; sSep2.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(sSep2)
        sSep2.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let termChoices: [TerminalAppChoice] = [.auto, .terminal, .ghostty, .iterm, .warp]
        let termPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for t in termChoices { termPopup.addItem(withTitle: t.displayTitle) }
        if let idx = termChoices.firstIndex(of: ps.terminalApp) { termPopup.selectItem(at: idx) }
        termPopup.target = self
        termPopup.action = #selector(onSettingsTerminalPopup(_:))
        let sr3 = makeSettingRow(
            title: L10n.t("Preferred Terminal App", "Application Terminal"),
            subtitle: L10n.t("App opened when AI sends a visible terminal task.", "Application ouverte lors d'une commande visible."),
            control: termPopup
        )
        c2Stack.addArrangedSubview(sr3)
        sr3.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let sSep3 = NSBox(); sSep3.boxType = .separator; sSep3.translatesAutoresizingMaskIntoConstraints = false
        c2Stack.addArrangedSubview(sSep3)
        sSep3.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let timeouts: [Double] = [15, 30, 60, 120, 300]
        let timePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for sec in timeouts { timePopup.addItem(withTitle: "\(Int(sec)) \(L10n.t("seconds", "secondes"))") }
        if let idx = timeouts.firstIndex(of: ps.commandTimeoutSeconds) { timePopup.selectItem(at: idx) }
        timePopup.target = self
        timePopup.action = #selector(onSettingsTimeoutPopup(_:))
        let sr4 = makeSettingRow(
            title: L10n.t("Time Limit", "Délai maximal"),
            subtitle: L10n.t("Stops frozen background tasks automatically.", "Arrête automatiquement une tâche bloquée."),
            control: timePopup
        )
        c2Stack.addArrangedSubview(sr4)
        sr4.widthAnchor.constraint(equalTo: c2Stack.widthAnchor, constant: -32).isActive = true

        let card2 = makeGlassCardBox(highlighted: false, innerStack: c2Stack)
        stack.addArrangedSubview(card2)
        card2.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Group 3: Per-Project Trusted Command Prefixes
        let g3Title = NSTextField(labelWithString: L10n.t(
            "Trusted Commands for \(ws.name)",
            "Commandes autorisées pour \(ws.name)"
        ))
        g3Title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        g3Title.textColor = .secondaryLabelColor
        stack.addArrangedSubview(g3Title)

        let c3Stack = NSStackView()
        c3Stack.orientation = .vertical
        c3Stack.alignment = .leading
        c3Stack.spacing = 10
        c3Stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)

        let addRow = NSStackView()
        addRow.orientation = .horizontal
        addRow.spacing = 8
        let field = NSTextField()
        field.placeholderString = L10n.t("Add trusted command (e.g. swift test, npm test)…", "Ajouter une commande de confiance…")
        field.setContentHuggingPriority(.init(1), for: .horizontal)
        prefixFieldRef = field
        addRow.addArrangedSubview(field)

        let addBtn = makeActionButton(L10n.t("Add", "Ajouter"), symbol: "plus", controlSize: .small) { [weak self] in
            let text = self?.prefixFieldRef?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            WorkspaceStore.shared.updateSettings(for: ws.id) { p in
                if !p.allowedCommandPrefixes.contains(text) {
                    p.allowedCommandPrefixes.append(text)
                    p.allowedCommandPrefixes.sort { $0.lowercased() < $1.lowercased() }
                }
            }
            self?.prefixFieldRef?.stringValue = ""
        }
        addRow.addArrangedSubview(addBtn)
        c3Stack.addArrangedSubview(addRow)
        addRow.widthAnchor.constraint(equalTo: c3Stack.widthAnchor, constant: -32).isActive = true

        if ps.allowedCommandPrefixes.isEmpty {
            let emptyLbl = NSTextField(labelWithString: L10n.t(
                "No trusted commands saved for \(ws.name). Click 'Always Allow' when prompted to save here.",
                "Aucune commande enregistrée pour \(ws.name). Cliquez sur « Toujours autoriser » lors d'une confirmation."
            ))
            emptyLbl.font = NSFont.systemFont(ofSize: 12)
            emptyLbl.textColor = .secondaryLabelColor
            emptyLbl.lineBreakMode = .byWordWrapping
            c3Stack.addArrangedSubview(emptyLbl)
        } else {
            for (idx, prefix) in ps.allowedCommandPrefixes.enumerated() {
                let pRow = NSStackView()
                pRow.orientation = .horizontal
                pRow.alignment = .centerY
                let pLbl = NSTextField(labelWithString: prefix)
                pLbl.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
                let pSpacer = NSView()
                pSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
                let rmBtn = makeActionButton(L10n.t("Remove", "Retirer"), symbol: "trash", controlSize: .small) {
                    WorkspaceStore.shared.removeAllowedPrefix(at: idx, for: ws.id)
                }
                pRow.addArrangedSubview(pLbl)
                pRow.addArrangedSubview(pSpacer)
                pRow.addArrangedSubview(rmBtn)
                c3Stack.addArrangedSubview(pRow)
                pRow.widthAnchor.constraint(equalTo: c3Stack.widthAnchor, constant: -32).isActive = true
            }
        }

        let card3 = makeGlassCardBox(highlighted: false, innerStack: c3Stack)
        stack.addArrangedSubview(card3)
        card3.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    }
}
