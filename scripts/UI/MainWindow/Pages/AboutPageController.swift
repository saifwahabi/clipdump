import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

final class AboutPageController: NSObject {
    let view = NSView()
    weak var menuController: MenuBarController?

    private var titleLbl: NSTextField!
    private var subLbl: NSTextField!
    private var segControl: NSSegmentedControl!
    private var scroll: NSScrollView!
    private var stack: NSStackView!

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
        headerRow.spacing = 12
        headerRow.setContentHuggingPriority(.required, for: .vertical)
        headerRow.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        titleLbl = NSTextField(labelWithString: "About Clip Dump")
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        subLbl = NSTextField(labelWithString: "")
        subLbl.font = NSFont.systemFont(ofSize: 13)
        subLbl.textColor = .secondaryLabelColor
        subLbl.lineBreakMode = .byTruncatingTail
        titleStack.addArrangedSubview(titleLbl)
        titleStack.addArrangedSubview(subLbl)
        headerRow.addArrangedSubview(titleStack)

        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(sp)

        segControl = NSSegmentedControl(
            labels: ["Overview", "All @@ Commands", "Shortcuts & Visuals"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onSegChanged(_:))
        )
        segControl.controlSize = .regular
        segControl.selectedSegment = 0
        headerRow.addArrangedSubview(segControl)

        let pane = makeScrollableStackPane()
        scroll = pane.scroll
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack = pane.stack
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 28, bottom: 28, right: 28)
        stack.spacing = 14

        view.addSubview(headerRow)
        view.addSubview(scroll)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            scroll.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    func reload() {
        titleLbl.stringValue = L10n.t("About Clip Dump", "À propos de Clip Dump")
        subLbl.stringValue = L10n.t(
            "Native macOS AI Clipboard Bridge · Created by Saif Wahabi",
            "Pont Presse-papiers IA natif macOS · Créé par Saif Wahabi"
        )
        segControl.setLabel(L10n.t("Overview", "Aperçu"), forSegment: 0)
        segControl.setLabel(L10n.t("All @@ Commands", "Commandes @@"), forSegment: 1)
        segControl.setLabel(L10n.t("Shortcuts & Visuals", "Raccourcis & UI"), forSegment: 2)
        renderSegment(segControl.selectedSegment)
    }

    @objc private func onSegChanged(_ sender: NSSegmentedControl) {
        renderSegment(sender.selectedSegment)
    }

    private func renderSegment(_ idx: Int) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch idx {
        case 1: buildCommandsSection()
        case 2: buildShortcutsSection()
        default: buildOverviewSection()
        }
        scroll.documentView?.scroll(.zero)
    }

    private func makePill(_ text: String, tint: NSColor) -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 6
        box.borderWidth = 0
        box.contentViewMargins = .zero
        box.fillColor = tint.withAlphaComponent(0.13)
        let lbl = NSTextField(labelWithString: text)
        lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        lbl.textColor = tint
        let s = NSStackView()
        s.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        s.addArrangedSubview(lbl)
        s.translatesAutoresizingMaskIntoConstraints = false
        if let c = box.contentView {
            c.addSubview(s)
            NSLayoutConstraint.activate([
                s.topAnchor.constraint(equalTo: c.topAnchor),
                s.leadingAnchor.constraint(equalTo: c.leadingAnchor),
                s.trailingAnchor.constraint(equalTo: c.trailingAnchor),
                s.bottomAnchor.constraint(equalTo: c.bottomAnchor)
            ])
        }
        return box
    }

    private func addSectionLabel(_ text: String) {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        lbl.textColor = .secondaryLabelColor
        stack.addArrangedSubview(lbl)
    }

    private func addGroupedRowsCard(_ rows: [(label: String, value: String)]) {
        let cStack = NSStackView()
        cStack.orientation = .vertical
        cStack.alignment = .leading
        cStack.spacing = 0
        cStack.edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)

        for (i, item) in rows.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 12
            row.edgeInsets = NSEdgeInsets(top: 10, left: 2, bottom: 10, right: 2)

            let kLbl = NSTextField(labelWithString: item.label)
            kLbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            kLbl.textColor = .secondaryLabelColor
            kLbl.setContentHuggingPriority(.required, for: .horizontal)
            row.addArrangedSubview(kLbl)

            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(sp)

            let vLbl = NSTextField(labelWithString: item.value)
            vLbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            vLbl.textColor = .labelColor
            vLbl.isSelectable = true
            vLbl.lineBreakMode = .byTruncatingTail
            vLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            row.addArrangedSubview(vLbl)

            cStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: cStack.widthAnchor, constant: -32).isActive = true

            if i < rows.count - 1 {
                let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
                cStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: cStack.widthAnchor, constant: -32).isActive = true
            }
        }

        let card = makeGlassCardBox(highlighted: false, innerStack: cStack)
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    }

    private func addInfoCard(title: String, body: String, badge: String? = nil, copySample: String? = nil) {
        let cardStack = NSStackView()
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 6
        cardStack.edgeInsets = NSEdgeInsets(top: 13, left: 16, bottom: 13, right: 16)

        let top = NSStackView()
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 8

        let tLbl = NSTextField(labelWithString: title)
        tLbl.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        top.addArrangedSubview(tLbl)

        if let b = badge {
            top.addArrangedSubview(makePill(b, tint: .controlAccentColor))
        }

        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        top.addArrangedSubview(sp)

        if let sample = copySample {
            let btn = makeActionButton(L10n.t("Copy Example", "Copier l'exemple"), symbol: "doc.on.doc", controlSize: .small) { [weak self] in
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(sample, forType: .string)
                pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
                self?.menuController?.syncPasteboardSnapshot()
                self?.menuController?.setRouterState(.copied, holdDuration: 1.1)
            }
            btn.isBordered = false
            top.addArrangedSubview(btn)
        }

        cardStack.addArrangedSubview(top)
        top.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let bodyLbl = NSTextField(wrappingLabelWithString: body)
        bodyLbl.font = NSFont.systemFont(ofSize: 12.5)
        bodyLbl.textColor = .secondaryLabelColor
        bodyLbl.isSelectable = true
        bodyLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        cardStack.addArrangedSubview(bodyLbl)
        bodyLbl.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -32).isActive = true

        let card = makeGlassCardBox(highlighted: false, innerStack: cardStack)
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    }

    private func buildOverviewSection() {
        let hero = NSStackView()
        hero.orientation = .horizontal
        hero.alignment = .centerY
        hero.spacing = 16
        hero.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)

        let gem = TrayIconView(frame: NSRect(x: 0, y: 0, width: 54, height: 54))
        gem.translatesAutoresizingMaskIntoConstraints = false
        gem.widthAnchor.constraint(equalToConstant: 54).isActive = true
        gem.heightAnchor.constraint(equalToConstant: 54).isActive = true
        let entry = TrayIconCache.shared.entry(for: .normal, canvasEdge: 54)
        gem.setIcon(entry.image, cacheKey: entry.key, animated: false)
        hero.addArrangedSubview(gem)

        let txtCol = NSStackView()
        txtCol.orientation = .vertical
        txtCol.alignment = .leading
        txtCol.spacing = 6
        txtCol.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let nameLbl = NSTextField(labelWithString: "Clip Dump")
        nameLbl.font = NSFont.systemFont(ofSize: 24, weight: .bold)
        txtCol.addArrangedSubview(nameLbl)

        let sub = NSTextField(labelWithString: L10n.t(
            "Version 2.0 · Created by Saif Wahabi",
            "Version 2.0 · Créé par Saif Wahabi"
        ))
        sub.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        sub.textColor = .secondaryLabelColor
        txtCol.addArrangedSubview(sub)

        let pills = NSStackView()
        pills.orientation = .horizontal
        pills.spacing = 6
        pills.addArrangedSubview(makePill("Swift & AppKit", tint: ChartPalette.indigo))
        pills.addArrangedSubview(makePill(L10n.t("Zero-Idle", "Zéro ralenti"), tint: ChartPalette.emerald))
        pills.addArrangedSubview(makePill(L10n.t("Local-First", "Local-First"), tint: ChartPalette.teal))
        txtCol.addArrangedSubview(pills)
        hero.addArrangedSubview(txtCol)

        let hSp = NSView(); hSp.setContentHuggingPriority(.init(1), for: .horizontal)
        hero.addArrangedSubview(hSp)

        let btnCol = NSStackView()
        btnCol.orientation = .vertical
        btnCol.alignment = .trailing
        btnCol.spacing = 8
        let masterBtn = makeActionButton(L10n.t("Copy Master Prompt", "Copier Prompt Maître"), symbol: "doc.on.clipboard", accent: true) { [weak self] in
            self?.menuController?.onCopyManagerPrompt()
        }
        btnCol.addArrangedSubview(masterBtn)

        if let root = menuController?.root {
            let docBtn = makeActionButton(L10n.t("Open How-To Guide", "Ouvrir le Guide"), symbol: "book.closed", controlSize: .small) {
                let docURL = root.appendingPathComponent("docs/how-to-use.md")
                if FileManager.default.fileExists(atPath: docURL.path) {
                    NSWorkspace.shared.open(docURL)
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent("docs")])
                }
            }
            btnCol.addArrangedSubview(docBtn)
        }
        hero.addArrangedSubview(btnCol)

        let heroCard = makeGlassCardBox(highlighted: true, innerStack: hero)
        stack.addArrangedSubview(heroCard)
        heroCard.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true

        addSectionLabel(L10n.t("What Clip Dump Is", "Présentation"))
        addInfoCard(
            title: L10n.t("Your Clipboard as a Deterministic AI Control Plane", "Votre presse-papiers devient un centre de commande IA"),
            body: L10n.t(
                "Modern AI agents spend thousands of tokens running hidden loops, re-sending giant tool schemas, and executing commands behind your back. Clip Dump flips the model: copy from any AI (Gemini Helium, Claude, ChatGPT, Grok) once and let Clip Dump route exact code edits, AI-managed visual goals, terminal scripts, Apple Calendar, Reminders, Focus Timers, Mail, Messages, Contacts, and Maps directly on your Mac.\n\nEverything stays 100% local, zero-idle (0 background servers or Electron bloat), and human-in-the-loop—you always see what the AI proposes before it runs.",
                "Les agents IA classiques gaspillent des milliers de tokens en boucles cachées et lancent parfois des actions non souhaitées. Clip Dump inverse l'approche : copiez depuis n'importe quelle IA (Gemini Helium, Claude, ChatGPT, Grok) et laissez Clip Dump exécuter éditions de code, objectifs visuels, scripts, Calendrier, Rappels, Minuteurs, Mail, Messages, Contacts et Plans directement sur votre Mac.\n\nTout reste 100 % local, sans aucune tâche inutile en arrière-plan, et sous votre contrôle visuel permanent."
            )
        )

        addSectionLabel(L10n.t("Credits & Engine", "Crédits & Architecture"))
        addGroupedRowsCard([
            (L10n.t("Developer", "Développeur"), "Saif Wahabi"),
            (L10n.t("Architecture", "Architecture"), "Native macOS Swift · AppKit · EventKit · Contacts · QuartzCore"),
            (L10n.t("Performance Model", "Performances"), L10n.t("O(1) cached icons · GPU Core Animation · On-demand zero-idle", "Icônes en cache O(1) · Animations GPU · Zéro attente")),
            (L10n.t("Safety Model", "Sécurité"), L10n.t("Scrollable command preview · Atomic undo snapshots · Git checkpoints", "Aperçu défilable · Instantanés atomiques · Checkpoints Git"))
        ])
    }

    private func buildCommandsSection() {
        let allActions = ActionRegistry.all
        addSectionLabel(L10n.t("Registered Commands (\(allActions.count) actions)", "Commandes enregistrées (\(allActions.count) actions)"))

        let groupOrder: [(id: String, titleEn: String, titleFr: String, sample: String)] = [
            ("files", "Code & Files (Read / Write / Patch / Undo)", "Code & Fichiers (Lire / Écrire / Patcher / Annuler)", "## @@read: scripts/actions/ActionRegistry.swift::outline"),
            ("plans", "Goals & Hierarchical Steps (v3)", "Objectifs & Étapes Hiérarchiques (v3)", "## @@goal: Study Sprint"),
            ("shell", "Shell, Terminal & Git", "Commandes, Terminal & Git", "## @@command: git status -s #copy"),
            ("calendar", "Apple Calendar", "Calendrier Apple", "## @@calendar-free: tomorrow | 30 | 07:00-22:00"),
            ("reminders", "Apple Reminders", "Rappels Apple", "## @@reminders-read: today"),
            ("timers", "Focus & Pomodoro Timers", "Minuteurs & Pomodoro", "## @@timer-start: 25m | Deep Work"),
            ("mail", "Mail.app (with Attachments)", "Mail.app (avec pièces jointes)", "## @@mail-draft: team@example.com | Review\nattach: docs/how-to-use.md\n\nNotes attached for review."),
            ("messages", "Messages.app (with Attachments)", "Messages.app (avec pièces jointes)", "## @@messages-draft: +21612345678\nHello from Clip Dump!"),
            ("contacts", "Apple Contacts", "Contacts Apple", "## @@contacts-find: Mom"),
            ("launcher", "Links, Maps, Web Search & Shortcuts", "Liens, Plans, Recherche Web & Raccourcis", "## @@web-search: swift appkit #github"),
            ("devtools", "API Engine & Secret Vault", "Moteur API & Coffre-fort de Clés", "## @@api-secrets"),
            ("skills", "Prompt Skills Library", "Bibliothèque de Compétences", "## @@skill-tree"),
            ("meta", "Attribution, Audits & Resumes", "Attribution, Audits & Synthèses", "## @@resume")
        ]

        for item in groupOrder {
            let actionsInGroup = allActions.filter { $0.group == item.id }
            guard !actionsInGroup.isEmpty else { continue }
            let title = L10n.t(item.titleEn, item.titleFr)
            let usageList = actionsInGroup.map { a -> String in
                let aliasStr = a.aliases.isEmpty ? "" : "  *(aliases: \(a.aliases.map { "`@@\($0)`" }.joined(separator: ", ")))*"
                let permStr = a.permission.map { "  • \($0.displayTitle)" } ?? (a.isReadAction ? "  • Read-Inflow" : "")
                return "• `\(a.usage)`\(aliasStr)\(permStr)"
            }.joined(separator: "\n")

            addInfoCard(
                title: title,
                body: usageList,
                badge: "\(actionsInGroup.count)",
                copySample: item.sample
            )
        }
    }

    private func buildShortcutsSection() {
        addSectionLabel(L10n.t("Keyboard Shortcuts", "Raccourcis clavier"))
        addGroupedRowsCard([
            ("⌘⇧A", L10n.t("Open Activity Picker", "Ouvrir le sélecteur d'activité")),
            ("⌘⇧S", L10n.t("Open Skills Picker / Copy Manager Prompt", "Ouvrir les compétences / Prompt Maître")),
            ("⌘⇧D", L10n.t("Open File & Image OCR Picker (dump-src)", "Ouvrir le sélecteur de fichiers & OCR")),
            ("⌘⇧F", L10n.t("Switch Active Folder", "Changer de dossier actif")),
            ("⌘⇧G", L10n.t("Open Goals Picker", "Ouvrir le sélecteur d'objectifs"))
        ])

        addSectionLabel(L10n.t("Icon & Dome Color States", "Couleurs d'état"))
        addGroupedRowsCard([
            (L10n.t("Electric Blue", "Bleu électrique"), L10n.t("Listening to clipboard", "À l'écoute du presse-papiers")),
            (L10n.t("Greenish-Blue Pulse", "Clignotement bleu-vert"), L10n.t("Thinking / reading / running commands", "Traitement / lecture / exécution en cours")),
            (L10n.t("Radiant Purple", "Violet rayonnant"), L10n.t("Context bundle copied for AI", "Contexte copié pour l'IA")),
            (L10n.t("Emerald Green", "Vert émeraude"), L10n.t("Saved or completed cleanly", "Enregistré / terminé avec succès")),
            (L10n.t("Ruby Red", "Rouge rubis"), L10n.t("Action failed (diagnostics copied)", "Erreur (détails copiés)")),
            (L10n.t("Amber Yellow", "Jaune ambré"), L10n.t("Normal copy ignored (no @@ frames)", "Copie normale ignorée"))
        ])

        addSectionLabel(L10n.t("Rich Goal Blocks", "Blocs visuels dans les Objectifs"))
        addInfoCard(
            title: L10n.t("Embed Charts, Mermaid, Runnable Scripts & Buttons", "Graphiques, Mermaid, Scripts exécutables & Boutons"),
            body: L10n.t(
                "• ```chart JSON charts (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`)\n• ```mermaid diagrams (`flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`)\n• ```zsh / ```python / ```node / ```swift runnable script cards with ▶ Run & collapsible output\n• ```actions button strips (`Label | cmd:...`, `term:...`, `url:...`, `copy:...`)\n• <details><summary>Title</summary>...</details> collapsible blocks & `---` dividers",
                "• ```chart graphiques JSON (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`)\n• ```mermaid diagrammes (`flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`)\n• ```zsh / ```python / ```node / ```swift scripts avec bouton ▶ et console intégrée\n• ```actions barres de boutons (`Label | cmd:...`, `term:...`, `url:...`, `copy:...`)\n• <details><summary>Titre</summary>...</details> sections repliables"
            )
        )
    }
}
