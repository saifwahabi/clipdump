import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

extension MainAppWindowController {
    // MARK: Unified Tab - Security, Trusted Apps, AI Permissions & macOS Privacy

    func reloadPermissionsView() {
        let stack = permissionsStack!
        let s = CommandSettingsStore.shared.settings
        let privacyRows = SystemPrivacyStatus.snapshot()
        let privSig = SystemPrivacyStatus.signature(privacyRows)
        let permSig = s.aiPermissions.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.rawValue)" }.joined(separator: ",")
        let srcSig = controller?.store?.sources.sorted { $0.key < $1.key }.map { "\($0.key)=\(($0.value["enabled"] as? Bool) ?? true)" }.joined(separator: ",") ?? ""
        let renderKey = "\(permSig)|\(srcSig)|\(privSig)|\(s.batchConfirmEnabled)|\(s.notifyOnAutoActions)|\(s.commandSecurityMode.rawValue)|\(isLightThemeActive())|\(L10n.isFrench)"
        if renderKey == lastPermissionsRenderKey && !stack.arrangedSubviews.isEmpty {
            return
        }
        lastPermissionsRenderKey = renderKey

        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        // 1. Header
        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 4

        let titleLbl = NSTextField(labelWithString: L10n.t("Security & Access", "Sécurité et accès"))
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        let subLbl = NSTextField(labelWithString: L10n.t(
            "Trusted apps, AI action permissions, and macOS privacy — all in one view.",
            "Applications autorisées, permissions IA et confidentialité macOS en un seul endroit."
        ))
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(spacer)

        let fluidBtn = makeActionButton(L10n.t("Fluid", "Fluide"), controlSize: .small) { [weak self] in
            CommandSettingsStore.shared.applyPermissionPreset("fluid")
            self?.lastPermissionsRenderKey = ""
            self?.reloadPermissionsView()
        }
        let balancedBtn = makeActionButton(L10n.t("Balanced", "Équilibré"), controlSize: .small) { [weak self] in
            CommandSettingsStore.shared.applyPermissionPreset("balanced")
            self?.lastPermissionsRenderKey = ""
            self?.reloadPermissionsView()
        }
        let strictBtn = makeActionButton(L10n.t("Ask All", "Tout demander"), controlSize: .small) { [weak self] in
            CommandSettingsStore.shared.applyPermissionPreset("strict")
            self?.lastPermissionsRenderKey = ""
            self?.reloadPermissionsView()
        }
        headerRow.addArrangedSubview(fluidBtn)
        headerRow.addArrangedSubview(balancedBtn)
        headerRow.addArrangedSubview(strictBtn)

        stack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // 2. Behavior Card
        let behStack = NSStackView()
        behStack.orientation = .vertical
        behStack.alignment = .leading
        behStack.spacing = 0
        behStack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        func makePermToggleRow(title: String, subtitle: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) -> NSStackView {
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
            let sub = NSTextField(labelWithString: subtitle)
            sub.font = NSFont.systemFont(ofSize: 11.5)
            sub.textColor = .secondaryLabelColor
            txt.addArrangedSubview(t)
            txt.addArrangedSubview(sub)
            row.addArrangedSubview(txt)
            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)
            row.addArrangedSubview(makeActionSwitch(isOn: isOn, onToggle: onToggle))
            return row
        }

        let batchRow = makePermToggleRow(
            title: L10n.t("Batch Approval (Stop Repeated Popups)", "Approbation par lot"),
            subtitle: L10n.t("Adds 'Allow All (N)' (⌘Return) so multiple actions ask once instead of repeating.", "Permet d'autoriser tout un lot avec ⌘Entrée."),
            isOn: s.batchConfirmEnabled
        ) { newVal in
            CommandSettingsStore.shared.update { $0.batchConfirmEnabled = newVal }
        }
        let notifyRow = makePermToggleRow(
            title: L10n.t("Notification Banners", "Bannières de notification"),
            subtitle: L10n.t("Show a non-blocking macOS banner when Notify/Auto actions run.", "Affiche une notification macOS sans bloquer l'écran."),
            isOn: s.notifyOnAutoActions
        ) { newVal in
            CommandSettingsStore.shared.update { $0.notifyOnAutoActions = newVal }
        }
        behStack.addArrangedSubview(batchRow)
        batchRow.widthAnchor.constraint(equalTo: behStack.widthAnchor, constant: -32).isActive = true
        let bSep = NSBox(); bSep.boxType = .separator; bSep.translatesAutoresizingMaskIntoConstraints = false
        behStack.addArrangedSubview(bSep)
        bSep.widthAnchor.constraint(equalTo: behStack.widthAnchor, constant: -32).isActive = true
        behStack.addArrangedSubview(notifyRow)
        notifyRow.widthAnchor.constraint(equalTo: behStack.widthAnchor, constant: -32).isActive = true

        let behCard = makeGlassCardBox(highlighted: false, innerStack: behStack)
        stack.addArrangedSubview(behCard)
        behCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // 3. Trusted Apps Section (Inline — no separate sub-tab!)
        let appCount = controller?.store?.sources.count ?? 0
        let appsHdrRow = NSStackView()
        appsHdrRow.orientation = .horizontal
        appsHdrRow.alignment = .centerY
        appsHdrRow.spacing = 8

        let appsHdr = NSTextField(labelWithString: appCount > 0
            ? L10n.t("Trusted Apps (\(appCount))", "Apps autorisées (\(appCount))")
            : L10n.t("Trusted Apps", "Apps autorisées"))
        appsHdr.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        appsHdr.textColor = .secondaryLabelColor
        appsHdrRow.addArrangedSubview(appsHdr)

        let appsSp = NSView(); appsSp.setContentHuggingPriority(.init(1), for: .horizontal)
        appsHdrRow.addArrangedSubview(appsSp)

        if let st = controller?.store {
            let allowAll = makeActionButton(L10n.t("Allow All", "Tout autoriser"), controlSize: .small) { [weak self] in
                for item in st.sources { st.setEnabled(item.key, true) }
                self?.lastPermissionsRenderKey = ""
                self?.reloadPermissionsView()
            }
            let pauseAll = makeActionButton(L10n.t("Pause All", "Tout bloquer"), controlSize: .small) { [weak self] in
                for item in st.sources { st.setEnabled(item.key, false) }
                self?.lastPermissionsRenderKey = ""
                self?.reloadPermissionsView()
            }
            appsHdrRow.addArrangedSubview(allowAll)
            appsHdrRow.addArrangedSubview(pauseAll)
        }
        stack.addArrangedSubview(appsHdrRow)
        appsHdrRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        appendTrustedAppsSection(to: stack, includeHeader: false) { [weak self] in
            self?.lastPermissionsRenderKey = ""
            self?.reloadPermissionsView()
        }

        // 4. AI Action Permissions Card
        let catHeader = NSTextField(labelWithString: L10n.t("AI Action Permissions", "Permissions des actions IA"))
        catHeader.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        catHeader.textColor = .secondaryLabelColor
        stack.addArrangedSubview(catHeader)

        let catStack = NSStackView()
        catStack.orientation = .vertical
        catStack.alignment = .leading
        catStack.spacing = 0
        catStack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        let modes: [AIPermissionMode] = [.allow, .notify, .ask, .block]
        let allCats = AIPermissionCategory.allCases
        for (idx, cat) in allCats.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 9, left: 4, bottom: 9, right: 4)

            let iconView = NSImageView()
            iconView.translatesAutoresizingMaskIntoConstraints = false
            iconView.widthAnchor.constraint(equalToConstant: 20).isActive = true
            iconView.heightAnchor.constraint(equalToConstant: 20).isActive = true
            iconView.image = makeSymbol(cat.symbolName, pointSize: 14, weight: .medium, color: .controlAccentColor)
            row.addArrangedSubview(iconView)

            let txt = NSStackView()
            txt.orientation = .vertical
            txt.alignment = .leading
            txt.spacing = 1
            let t = NSTextField(labelWithString: cat.displayTitle)
            t.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            let sub = NSTextField(labelWithString: cat.subtitle)
            sub.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
            sub.textColor = .secondaryLabelColor
            txt.addArrangedSubview(t)
            txt.addArrangedSubview(sub)
            row.addArrangedSubview(txt)

            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)

            let seg = ActionSegmentedControl(
                labels: modes.map { $0.displayTitle },
                trackingMode: .selectOne,
                target: nil,
                action: nil
            )
            seg.target = seg
            seg.action = #selector(ActionSegmentedControl.triggerSegment)
            seg.segmentStyle = .rounded
            seg.controlSize = .small
            let curMode = CommandSettingsStore.shared.permissionMode(for: cat)
            seg.selectedSegment = modes.firstIndex(of: curMode) ?? 2
            seg.onSegmentChanged = { segIdx in
                guard segIdx >= 0 && segIdx < modes.count else { return }
                CommandSettingsStore.shared.setPermissionMode(modes[segIdx], for: cat)
            }
            row.addArrangedSubview(seg)

            catStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: catStack.widthAnchor, constant: -32).isActive = true

            if idx < allCats.count {
                let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
                catStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: catStack.widthAnchor, constant: -32).isActive = true
            }
        }

        // Shell & Terminal Row
        let shellRow = NSStackView()
        shellRow.orientation = .horizontal
        shellRow.spacing = 12
        shellRow.alignment = .centerY
        shellRow.edgeInsets = NSEdgeInsets(top: 9, left: 4, bottom: 9, right: 4)
        let shellIcon = NSImageView()
        shellIcon.translatesAutoresizingMaskIntoConstraints = false
        shellIcon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        shellIcon.heightAnchor.constraint(equalToConstant: 20).isActive = true
        shellIcon.image = makeSymbol("terminal.fill", pointSize: 14, weight: .medium, color: .controlAccentColor)
        shellRow.addArrangedSubview(shellIcon)
        let shellTxt = NSStackView()
        shellTxt.orientation = .vertical
        shellTxt.alignment = .leading
        shellTxt.spacing = 1
        let stLbl = NSTextField(labelWithString: L10n.t("Shell & Terminal", "Shell et Terminal"))
        stLbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let stSub = NSTextField(labelWithString: "@@command · @@terminal (trusted prefixes in Settings)")
        stSub.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        stSub.textColor = .secondaryLabelColor
        shellTxt.addArrangedSubview(stLbl)
        shellTxt.addArrangedSubview(stSub)
        shellRow.addArrangedSubview(shellTxt)
        let shSp = NSView(); shSp.setContentHuggingPriority(.init(1), for: .horizontal)
        shellRow.addArrangedSubview(shSp)

        let shModes: [CommandSecurityMode] = [.auto, .allowlist, .prompt]
        let shSeg = ActionSegmentedControl(
            labels: [L10n.t("Auto", "Auto"), L10n.t("Allowlist", "Liste"), L10n.t("Ask", "Demander")],
            trackingMode: .selectOne,
            target: nil,
            action: nil
        )
        shSeg.target = shSeg
        shSeg.action = #selector(ActionSegmentedControl.triggerSegment)
        shSeg.segmentStyle = .rounded
        shSeg.controlSize = .small
        shSeg.selectedSegment = shModes.firstIndex(of: s.commandSecurityMode) ?? 2
        shSeg.onSegmentChanged = { idx in
            guard idx >= 0 && idx < shModes.count else { return }
            CommandSettingsStore.shared.update { $0.commandSecurityMode = shModes[idx] }
        }
        shellRow.addArrangedSubview(shSeg)
        catStack.addArrangedSubview(shellRow)
        shellRow.widthAnchor.constraint(equalTo: catStack.widthAnchor, constant: -32).isActive = true

        let catCard = makeGlassCardBox(highlighted: false, innerStack: catStack)
        stack.addArrangedSubview(catCard)
        catCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // 5. macOS System Privacy Card (live status + Grant / Open Settings + Refresh)
        let sysHdrRow = NSStackView()
        sysHdrRow.orientation = .horizontal
        sysHdrRow.alignment = .centerY
        sysHdrRow.spacing = 8

        let sysHeader = NSTextField(labelWithString: L10n.t("macOS System Privacy", "Confidentialité macOS"))
        sysHeader.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        sysHeader.textColor = .secondaryLabelColor
        sysHdrRow.addArrangedSubview(sysHeader)

        let sysSp = NSView(); sysSp.setContentHuggingPriority(.init(1), for: .horizontal)
        sysHdrRow.addArrangedSubview(sysSp)

        let refreshPrivBtn = makeActionButton(L10n.t("Refresh", "Actualiser"), symbol: "arrow.clockwise", controlSize: .small) { [weak self] in
            self?.lastPermissionsRenderKey = ""
            self?.reloadPermissionsView()
        }
        sysHdrRow.addArrangedSubview(refreshPrivBtn)

        stack.addArrangedSubview(sysHdrRow)
        sysHdrRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        let sysStack = NSStackView()
        sysStack.orientation = .vertical
        sysStack.alignment = .leading
        sysStack.spacing = 0
        sysStack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        for (idx, p) in privacyRows.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 9, left: 4, bottom: 9, right: 4)

            let ic = NSImageView()
            ic.translatesAutoresizingMaskIntoConstraints = false
            ic.widthAnchor.constraint(equalToConstant: 20).isActive = true
            ic.heightAnchor.constraint(equalToConstant: 20).isActive = true
            ic.image = makeSymbol(p.symbol, pointSize: 14, weight: .medium, color: p.state.color)
            row.addArrangedSubview(ic)

            let txt = NSStackView()
            txt.orientation = .vertical
            txt.alignment = .leading
            txt.spacing = 1
            let t = NSTextField(labelWithString: p.title)
            t.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            let sub = NSTextField(labelWithString: p.subtitle)
            sub.font = NSFont.systemFont(ofSize: 11)
            sub.textColor = .secondaryLabelColor
            txt.addArrangedSubview(t)
            txt.addArrangedSubview(sub)
            row.addArrangedSubview(txt)

            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)

            let statusLbl = NSTextField(labelWithString: p.state.displayText)
            statusLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
            statusLbl.textColor = p.state.color
            row.addArrangedSubview(statusLbl)

            if p.canRequestDirectly {
                let grantBtn = makeActionButton(L10n.t("Grant", "Autoriser"), controlSize: .small, accent: true) { [weak self] in
                    SystemPrivacyStatus.requestAccess(for: p.kind) {
                        self?.lastPermissionsRenderKey = ""
                        self?.reloadPermissionsView()
                    }
                }
                row.addArrangedSubview(grantBtn)
            }

            let openBtn = makeActionButton(L10n.t("Open Settings", "Ouvrir"), controlSize: .small) {
                if let url = URL(string: p.settingsURL) {
                    NSWorkspace.shared.open(url)
                }
            }
            row.addArrangedSubview(openBtn)

            sysStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: sysStack.widthAnchor, constant: -32).isActive = true

            if idx < privacyRows.count - 1 {
                let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
                sysStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: sysStack.widthAnchor, constant: -32).isActive = true
            }
        }

        let sysCard = makeGlassCardBox(highlighted: false, innerStack: sysStack)
        stack.addArrangedSubview(sysCard)
        sysCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        if privacyRows.contains(where: { !$0.granted }) {
            let note = NSTextField(wrappingLabelWithString: L10n.t(
                "Note: macOS tracks Calendar, Reminders, Contacts & Full Disk Access per app bundle. If you granted access to Terminal or an older Clip Dump build, re-toggle Clip Dump in System Settings and click Refresh.",
                "Note : macOS gère les accès par application. Si vous avez autorisé le Terminal ou une ancienne version, réactivez Clip Dump dans Réglages Système puis cliquez sur Actualiser."
            ))
            note.font = NSFont.systemFont(ofSize: 11)
            note.textColor = .tertiaryLabelColor
            stack.addArrangedSubview(note)
            note.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
        }
    }
}
