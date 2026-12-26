import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

extension MainAppWindowController {
    // MARK: Tab 3 - Trusted Apps

    func reloadSourcesView() {
        let stack = sourcesStack!
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        appendTrustedAppsSection(to: stack, includeHeader: true) { [weak self] in
            self?.reloadSourcesView()
        }
    }

    func appendTrustedAppsSection(to stack: NSStackView, includeHeader: Bool, onReload: @escaping () -> Void) {
        if includeHeader {
            let headerRow = NSStackView()
            headerRow.orientation = .horizontal
            headerRow.alignment = .centerY

            let titleStack = NSStackView()
            titleStack.orientation = .vertical
            titleStack.alignment = .leading
            titleStack.spacing = 4

            let titleLbl = NSTextField(labelWithString: L10n.t("Trusted Apps", "Applications autorisées"))
            titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
            let subLbl = NSTextField(labelWithString: L10n.t(
                "Choose which apps can trigger actions when you copy text.",
                "Choisissez quelles applications peuvent déclencher des actions lors d'une copie."
            ))
            subLbl.font = NSFont.systemFont(ofSize: 13)
            subLbl.textColor = .secondaryLabelColor
            titleStack.addArrangedSubview(titleLbl)
            titleStack.addArrangedSubview(subLbl)
            headerRow.addArrangedSubview(titleStack)

            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            headerRow.addArrangedSubview(spacer)

            if let st = controller?.store {
                let enableAll = makeActionButton(L10n.t("Allow All", "Tout autoriser"), controlSize: .small) {
                    for item in st.sources { st.setEnabled(item.key, true) }
                    onReload()
                }
                let disableAll = makeActionButton(L10n.t("Pause All", "Tout bloquer"), controlSize: .small) {
                    for item in st.sources { st.setEnabled(item.key, false) }
                    onReload()
                }
                headerRow.addArrangedSubview(enableAll)
                headerRow.addArrangedSubview(disableAll)
            }

            stack.addArrangedSubview(headerRow)
            headerRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
        }

        guard let st = controller?.store else {
            let eStack = NSStackView()
            eStack.edgeInsets = NSEdgeInsets(top: 24, left: 20, bottom: 24, right: 20)
            let lbl = NSTextField(labelWithString: L10n.t(
                "Add or select a workspace in Projects first to manage trusted apps for that folder.",
                "Ajoutez ou sélectionnez d'abord un dossier dans Projets pour gérer ses applications."
            ))
            lbl.font = NSFont.systemFont(ofSize: 13)
            lbl.textColor = .secondaryLabelColor
            eStack.addArrangedSubview(lbl)
            let emptyCard = makeGlassCardBox(highlighted: false, innerStack: eStack)
            stack.addArrangedSubview(emptyCard)
            emptyCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        st.load()
        let items = st.sortedSources()
        if items.isEmpty {
            let eStack = NSStackView()
            eStack.edgeInsets = NSEdgeInsets(top: 24, left: 20, bottom: 24, right: 20)
            let lbl = NSTextField(labelWithString: L10n.t(
                "No apps recorded yet. Copy from Safari, Obsidian, Cursor, or any AI app and it will appear here automatically.",
                "Aucune application détectée pour l'instant. Copiez du texte depuis Safari, Obsidian ou une IA pour la voir apparaître ici."
            ))
            lbl.font = NSFont.systemFont(ofSize: 13)
            lbl.textColor = .secondaryLabelColor
            lbl.lineBreakMode = .byWordWrapping
            eStack.addArrangedSubview(lbl)
            let emptyCard = makeGlassCardBox(highlighted: false, innerStack: eStack)
            stack.addArrangedSubview(emptyCard)
            emptyCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
            return
        }

        let groupStack = NSStackView()
        groupStack.orientation = .vertical
        groupStack.alignment = .leading
        groupStack.spacing = 0
        groupStack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)

        for (idx, item) in items.enumerated() {
            let appName = item.0
            let enabled = (item.1["enabled"] as? Bool) ?? true
            let count = (item.1["count"] as? Int) ?? 0

            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)

            let iconView = NSImageView()
            iconView.translatesAutoresizingMaskIntoConstraints = false
            iconView.widthAnchor.constraint(equalToConstant: 30).isActive = true
            iconView.heightAnchor.constraint(equalToConstant: 30).isActive = true
            iconView.image = findAppIcon(named: appName)
            row.addArrangedSubview(iconView)

            let txtStack = NSStackView()
            txtStack.orientation = .vertical
            txtStack.alignment = .leading
            txtStack.spacing = 2

            let nameLbl = NSTextField(labelWithString: appName)
            nameLbl.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
            let statusWord = enabled ? L10n.t("Allowed", "Autorisée") : L10n.t("Paused", "En pause")
            let countLbl = NSTextField(labelWithString: "\(statusWord) · \(count) \(L10n.t("actions captured", "actions reçues"))")
            countLbl.font = NSFont.systemFont(ofSize: 11.5)
            countLbl.textColor = .secondaryLabelColor
            txtStack.addArrangedSubview(nameLbl)
            txtStack.addArrangedSubview(countLbl)
            row.addArrangedSubview(txtStack)

            let rSpacer = NSView()
            rSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(rSpacer)

            let sw = makeActionSwitch(isOn: enabled) { newVal in
                st.setEnabled(appName, newVal)
                onReload()
            }
            row.addArrangedSubview(sw)

            groupStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: groupStack.widthAnchor, constant: -32).isActive = true

            if idx < items.count - 1 {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                groupStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: groupStack.widthAnchor, constant: -32).isActive = true
            }
        }

        let groupCard = makeGlassCardBox(highlighted: false, innerStack: groupStack)
        stack.addArrangedSubview(groupCard)
        groupCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    }
}
