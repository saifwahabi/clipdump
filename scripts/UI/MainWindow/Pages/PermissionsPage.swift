import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

extension MainAppWindowController {
    // MARK: Bottom Tab - AI Permissions & macOS Privacy

    func reloadPermissionsView() {
        let stack = permissionsStack!
        let s = CommandSettingsStore.shared.settings
        let permSig = s.aiPermissions.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.rawValue)" }.joined(separator: ",")
        let srcSig = controller?.store?.sources.sorted { $0.key < $1.key }.map { "\($0.key)=\(($0.value["enabled"] as? Bool) ?? true)" }.joined(separator: ",") ?? ""
        let renderKey = "\(securitySegmentIndex)|\(permSig)|\(srcSig)|\(s.batchConfirmEnabled)|\(s.notifyOnAutoActions)|\(s.commandSecurityMode.rawValue)|\(isLightThemeActive())|\(L10n.isFrench)"
        if renderKey == lastPermissionsRenderKey && !stack.arrangedSubviews.isEmpty {
            return
        }
        lastPermissionsRenderKey = renderKey

        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let appCount = controller?.store?.sources.count ?? 0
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
        let subText = securitySegmentIndex == 1
            ? L10n.t("Choose which apps can trigger actions when you copy text.", "Choisissez quelles applications peuvent déclencher des actions lors d'une copie.")
            : L10n.t("Manage AI action permissions, macOS privacy access, and trusted source apps.", "Gérez les permissions des actions IA, la confidentialité macOS et les apps autorisées.")
        let subLbl = NSTextField(labelWithString: subText)
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(spacer)

        if securitySegmentIndex == 1 {
            if let st = controller?.store {
                let enableAll = makeActionButton(L10n.t("Allow All", "Tout autoriser"), controlSize: .small) { [weak self] in
                    for item in st.sources { st.setEnabled(item.key, true) }
                    self?.reloadPermissionsView()
                }
                let disableAll = makeActionButton(L10n.t("Pause All", "Tout bloquer"), controlSize: .small) { [weak self] in
                    for item in st.sources { st.setEnabled(item.key, false) }
                    self?.reloadPermissionsView()
                }
                headerRow.addArrangedSubview(enableAll)
                headerRow.addArrangedSubview(disableAll)
            }
        } else {
            let fluidBtn = makeActionButton(L10n.t("Fluid (Notify)", "Fluide (Notifier)"), controlSize: .small) { [weak self] in
                CommandSettingsStore.shared.applyPermissionPreset("fluid")
                self?.reloadPermissionsView()
            }
            let balancedBtn = makeActionButton(L10n.t("Balanced", "Équilibré"), controlSize: .small) { [weak self] in
                CommandSettingsStore.shared.applyPermissionPreset("balanced")
                self?.reloadPermissionsView()
            }
            let strictBtn = makeActionButton(L10n.t("Ask All", "Tout demander"), controlSize: .small) { [weak self] in
                CommandSettingsStore.shared.applyPermissionPreset("strict")
                self?.reloadPermissionsView()
            }
            headerRow.addArrangedSubview(fluidBtn)
            headerRow.addArrangedSubview(balancedBtn)
            headerRow.addArrangedSubview(strictBtn)
        }

        stack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        // Unified Switcher: AI Permissions & Privacy | Trusted Apps
        let segRow = NSStackView()
        segRow.orientation = .horizontal
        segRow.alignment = .centerY
        let appsLabel = appCount > 0
            ? L10n.t("Trusted Apps (\(appCount))", "Apps autorisées (\(appCount))")
            : L10n.t("Trusted Apps", "Apps autorisées")
        let topSeg = ActionSegmentedControl(
            labels: [
                L10n.t("AI Permissions & Privacy", "Permissions IA & macOS"),
                appsLabel
            ],
            trackingMode: .selectOne,
            target: nil,
            action: nil
        )
        topSeg.target = topSeg
        topSeg.action = #selector(ActionSegmentedControl.triggerSegment)
        topSeg.segmentStyle = .rounded
        topSeg.selectedSegment = securitySegmentIndex
        topSeg.onSegmentChanged = { [weak self] idx in
            self?.securitySegmentIndex = idx
            self?.reloadPermissionsView()
        }
        segRow.addArrangedSubview(topSeg)
        let segSp = NSView(); segSp.setContentHuggingPriority(.init(1), for: .horizontal)
        segRow.addArrangedSubview(segSp)
        stack.addArrangedSubview(segRow)
        segRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        if securitySegmentIndex == 1 {
            appendTrustedAppsSection(to: stack, includeHeader: false) { [weak self] in
                self?.reloadPermissionsView()
            }
            return
        }

        // Behavior card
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
            subtitle: L10n.t("Adds 'Allow All (N)' (⌘Return) so 5 calendar deletes ask once instead of 5 times.", "Permet d'autoriser tout un lot avec ⌘Entrée."),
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

        // AI Categories Card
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

        // Shell & Terminal Row synced with CommandSecurityMode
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

        // macOS System Privacy Card
        let sysHeader = NSTextField(labelWithString: L10n.t("macOS System Privacy", "Confidentialité macOS"))
        sysHeader.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        sysHeader.textColor = .secondaryLabelColor
        stack.addArrangedSubview(sysHeader)

        let sysStack = NSStackView()
        sysStack.orientation = .vertical
        sysStack.alignment = .leading
        sysStack.spacing = 0
        sysStack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        let privacyRows = SystemPrivacyStatus.snapshot()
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
            ic.image = makeSymbol(p.symbol, pointSize: 14, weight: .medium, color: p.granted ? .systemGreen : .systemOrange)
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

            let statusLbl = NSTextField(labelWithString: p.granted ? L10n.t("Granted", "Autorisé") : L10n.t("Needs Access", "À autoriser"))
            statusLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
            statusLbl.textColor = p.granted ? .systemGreen : .systemOrange
            row.addArrangedSubview(statusLbl)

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
    }
}
