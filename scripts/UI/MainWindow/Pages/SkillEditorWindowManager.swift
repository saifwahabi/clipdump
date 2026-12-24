import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

final class SkillEditorWindowManager: NSObject {
    static let shared = SkillEditorWindowManager()

    private var window: NSWindow?
    private var editingOldRelPath: String?

    private var nameField: NSTextField!
    private var folderField: NSTextField!
    private var fileField: NSTextField!
    private var descField: NSTextField!
    private var tagsField: NSTextField!
    private var langPopup: NSPopUpButton!
    private var bodyTextView: NSTextView!

    func show(editing skill: SkillItem? = nil, defaultFolder: String = "custom") {
        self.editingOldRelPath = skill?.relPath
        if window == nil {
            setupWindow()
        }
        if let s = skill {
            window?.title = L10n.t("Edit Skill", "Modifier la compétence")
            nameField.stringValue = s.name
            folderField.stringValue = s.folder
            fileField.stringValue = s.fileName
            descField.stringValue = s.description
            tagsField.stringValue = s.tags.joined(separator: ", ")
            let langIdx = s.language == "fr" ? 1 : (s.language == "en" ? 0 : 2)
            langPopup.selectItem(at: langIdx)
            bodyTextView.string = s.body
        } else {
            window?.title = L10n.t("New Skill", "Nouvelle compétence")
            nameField.stringValue = ""
            folderField.stringValue = defaultFolder
            fileField.stringValue = ""
            descField.stringValue = ""
            tagsField.stringValue = ""
            langPopup.selectItem(at: L10n.isFrench ? 1 : 0)
            bodyTextView.string = ""
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupWindow() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.minSize = NSSize(width: 500, height: 420)
        w.isReleasedWhenClosed = false
        w.center()

        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)

        func makeRow(_ label: String, _ control: NSView) -> NSStackView {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 10
            row.alignment = .centerY
            let lbl = NSTextField(labelWithString: label)
            lbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            lbl.alignment = .right
            lbl.widthAnchor.constraint(equalToConstant: 105).isActive = true
            row.addArrangedSubview(lbl)
            row.addArrangedSubview(control)
            return row
        }

        nameField = NSTextField()
        nameField.placeholderString = L10n.t("Skill name (e.g. Case Brief)", "Nom (ex: Fiche d'arrêt)")
        let r1 = makeRow(L10n.t("Name:", "Nom :"), nameField)
        root.addArrangedSubview(r1)
        r1.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        folderField = NSTextField()
        folderField.placeholderString = "coding / law-obsidian / custom"
        let r2 = makeRow(L10n.t("Folder:", "Dossier :"), folderField)
        root.addArrangedSubview(r2)
        r2.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        fileField = NSTextField()
        fileField.placeholderString = L10n.t("Optional filename (e.g. bug-audit.md)", "Nom du fichier (ex: fiche-arret.md)")
        let r3 = makeRow(L10n.t("File:", "Fichier :"), fileField)
        root.addArrangedSubview(r3)
        r3.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        descField = NSTextField()
        descField.placeholderString = L10n.t("1-line summary shown in Manager Prompt", "Description courte vue par le Gestionnaire")
        let r4 = makeRow(L10n.t("Summary:", "Résumé :"), descField)
        root.addArrangedSubview(r4)
        r4.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        tagsField = NSTextField()
        tagsField.placeholderString = "droit, obsidian, swift"
        let r5 = makeRow("Tags:", tagsField)
        root.addArrangedSubview(r5)
        r5.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        langPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        langPopup.addItems(withTitles: ["English (en)", "Français (fr)", "All (all)"])
        let r6 = makeRow(L10n.t("Language:", "Langue :"), langPopup)
        root.addArrangedSubview(r6)

        let bodyLbl = NSTextField(labelWithString: L10n.t("Prompt Instructions (Markdown):", "Instructions du prompt (Markdown) :"))
        bodyLbl.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        root.addArrangedSubview(bodyLbl)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        bodyTextView = NSTextView()
        bodyTextView.isRichText = false
        bodyTextView.isAutomaticQuoteSubstitutionEnabled = false
        bodyTextView.isAutomaticDashSubstitutionEnabled = false
        bodyTextView.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        bodyTextView.textContainerInset = NSSize(width: 10, height: 10)
        bodyTextView.isVerticallyResizable = true
        bodyTextView.isHorizontallyResizable = false
        bodyTextView.autoresizingMask = [.width]
        bodyTextView.textContainer?.widthTracksTextView = true
        scroll.documentView = bodyTextView

        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let cancelBtn = NSButton(title: L10n.t("Cancel", "Annuler"), target: self, action: #selector(onCancel))
        let saveBtn = NSButton(title: L10n.t("Save Skill", "Enregistrer"), target: self, action: #selector(onSave))
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"
        btnRow.addArrangedSubview(spacer)
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(saveBtn)
        root.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        let host = NSView(frame: w.contentView!.bounds)
        host.autoresizingMask = [.width, .height]
        host.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: host.topAnchor),
            root.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        w.contentView = host
        self.window = w
    }

    @objc private func onCancel() {
        window?.close()
    }

    @objc private func onSave() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let folderClean = folderField.stringValue.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ \t\n"))
        let folder = folderClean.isEmpty ? "custom" : folderClean

        let slugFallback = name.lowercased()
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let rawFile = fileField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileBase = rawFile.isEmpty ? (slugFallback.isEmpty ? "skill" : slugFallback) : rawFile
        let combinedPath = "\(folder)/\(fileBase)"

        guard let (targetURL, newRel) = SkillStore.shared.resolveSkillPath(combinedPath) else { return }

        let langChoices = ["en", "fr", "all"]
        let langIdx = max(0, min(langPopup.indexOfSelectedItem, langChoices.count - 1))
        let tags = tagsField.stringValue
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " #")) }
            .filter { !$0.isEmpty }

        let serialized = SkillStore.shared.serializeSkill(
            name: name,
            description: descField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            language: langChoices[langIdx],
            tags: tags,
            body: bodyTextView.string
        )

        try? FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? serialized.write(to: targetURL, atomically: true, encoding: .utf8)

        if let oldRel = editingOldRelPath, oldRel != newRel,
           let (oldURL, _) = SkillStore.shared.resolveSkillPath(oldRel) {
            try? FileManager.default.trashItem(at: oldURL, resultingItemURL: nil)
            SkillStore.shared.renameStateKey(from: oldRel, to: newRel)
        }

        SkillStore.shared.reload()
        window?.close()
    }
}
