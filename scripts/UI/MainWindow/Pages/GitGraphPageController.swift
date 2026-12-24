import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

final class GitRailCanvasView: NSView {
    var node: GitCommitNode? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    private static let palette: [NSColor] = [
        .systemBlue, .systemPurple, .systemGreen, .systemOrange, .systemPink, .systemTeal
    ]

    private func colorForLane(_ lane: Int) -> NSColor {
        return Self.palette[abs(lane) % Self.palette.count]
    }

    private func xForLane(_ lane: Int) -> CGFloat {
        return 18.0 + CGFloat(min(lane, 9)) * 18.0
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let n = node else { return }

        let midY = bounds.height / 2.0
        let bottomY = bounds.height
        let nodeX = xForLane(n.lane)
        let nodeColor = colorForLane(n.lane)

        for l in n.passingThroughLanes {
            let x = xForLane(l)
            colorForLane(l).withAlphaComponent(0.75).setStroke()
            let p = NSBezierPath()
            p.lineWidth = 2.4
            p.move(to: NSPoint(x: x, y: 0))
            p.line(to: NSPoint(x: x, y: bottomY))
            p.stroke()
        }

        for l in n.incomingTopLanes {
            let topX = xForLane(l)
            colorForLane(l).withAlphaComponent(0.88).setStroke()
            let p = NSBezierPath()
            p.lineWidth = 2.4
            p.move(to: NSPoint(x: topX, y: 0))
            if l == n.lane {
                p.line(to: NSPoint(x: nodeX, y: midY))
            } else {
                p.curve(
                    to: NSPoint(x: nodeX, y: midY),
                    controlPoint1: NSPoint(x: topX, y: midY * 0.55),
                    controlPoint2: NSPoint(x: nodeX, y: midY * 0.45)
                )
            }
            p.stroke()
        }

        for l in n.outgoingBottomLanes {
            let botX = xForLane(l)
            let strokeColor = (l == n.lane) ? nodeColor : colorForLane(l)
            strokeColor.withAlphaComponent(0.88).setStroke()
            let p = NSBezierPath()
            p.lineWidth = 2.4
            p.move(to: NSPoint(x: nodeX, y: midY))
            if l == n.lane {
                p.line(to: NSPoint(x: botX, y: bottomY))
            } else {
                p.curve(
                    to: NSPoint(x: botX, y: bottomY),
                    controlPoint1: NSPoint(x: nodeX, y: midY + (bottomY - midY) * 0.45),
                    controlPoint2: NSPoint(x: botX, y: midY + (bottomY - midY) * 0.55)
                )
            }
            p.stroke()
        }

        if n.isHead {
            let haloR: CGFloat = 9.5
            let haloRect = NSRect(x: nodeX - haloR, y: midY - haloR, width: haloR * 2, height: haloR * 2)
            nodeColor.withAlphaComponent(0.22).setFill()
            NSBezierPath(ovalIn: haloRect).fill()
        }

        let r: CGFloat = n.isHead ? 6.2 : 4.8
        let circleRect = NSRect(x: nodeX - r, y: midY - r, width: r * 2, height: r * 2)
        let dotPath = NSBezierPath(ovalIn: circleRect)
        nodeColor.setFill()
        dotPath.fill()
        NSColor.windowBackgroundColor.setStroke()
        dotPath.lineWidth = n.isHead ? 2.2 : 1.5
        dotPath.stroke()
    }
}

final class GitGraphPageController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let view = NSView()
    weak var menuController: MenuBarController?

    private var titleLbl: NSTextField!
    private var subLbl: NSTextField!
    private var workspacePopup: NSPopUpButton!
    private var checkpointBtn: ActionButton!
    private var refreshBtn: ActionButton!
    private var branchBox: NSBox!
    private var stateBox: NSBox!
    private var branchBadgeLbl: NSTextField!
    private var statusBadgeLbl: NSTextField!
    private var commitCountLbl: NSTextField!
    private var statusBarRow: NSStackView!
    private var didSetInitialSplit = false

    private var toggleDiffBtn: ActionButton!
    private var unifiedBox: NSBox!
    private var splitView: NSSplitView!
    private var diffPaneView: NSView!
    private var gitTable: NSTableView!
    private var diffHeaderLbl: NSTextField!
    private var copyDiffBtn: ActionButton!
    private var diffTextView: NSTextView!
    private var isDiffVisible = true

    private var emptyCard: NSBox!
    private var emptyTitleLbl: NSTextField!
    private var emptySubLbl: NSTextField!
    private var initGitBtn: ActionButton!

    private var snapshot = GitGraphSnapshot(isGitRepo: false, currentBranch: "", dirtyCount: 0, commits: [])
    private var selectedCommit: GitCommitNode?
    private var currentDiffText: String = ""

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
        headerRow.spacing = 10
        headerRow.setContentHuggingPriority(.required, for: .vertical)
        headerRow.setContentCompressionResistancePriority(.required, for: .vertical)
        headerRow.heightAnchor.constraint(equalToConstant: 46).isActive = true

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        titleLbl = NSTextField(labelWithString: "Git")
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

        workspacePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        workspacePopup.controlSize = .small
        workspacePopup.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        workspacePopup.target = self
        workspacePopup.action = #selector(onProjectChanged(_:))
        headerRow.addArrangedSubview(workspacePopup)

        toggleDiffBtn = makeActionButton("Diff", symbol: "sidebar.right", accent: false) { [weak self] in
            self?.toggleDiffPane()
        }
        headerRow.addArrangedSubview(toggleDiffBtn)

        checkpointBtn = makeActionButton("Checkpoint", symbol: "checkmark.seal", accent: false) { [weak self] in
            self?.promptCheckpoint()
        }
        headerRow.addArrangedSubview(checkpointBtn)

        refreshBtn = makeActionButton("", symbol: "arrow.clockwise", controlSize: .regular) { [weak self] in
            self?.reload()
        }
        headerRow.addArrangedSubview(refreshBtn)

        // Compact fixed-height status strip
        statusBarRow = NSStackView()
        statusBarRow.translatesAutoresizingMaskIntoConstraints = false
        statusBarRow.orientation = .horizontal
        statusBarRow.spacing = 8
        statusBarRow.alignment = .centerY
        statusBarRow.setContentHuggingPriority(.required, for: .vertical)
        statusBarRow.setContentCompressionResistancePriority(.required, for: .vertical)
        statusBarRow.heightAnchor.constraint(equalToConstant: 26).isActive = true

        branchBox = makePillBox(tint: .systemBlue)
        branchBox.setContentHuggingPriority(.required, for: .vertical)
        branchBox.setContentHuggingPriority(.required, for: .horizontal)
        branchBadgeLbl = NSTextField(labelWithString: "main")
        branchBadgeLbl.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        branchBadgeLbl.textColor = .systemBlue
        attachLabel(branchBadgeLbl, to: branchBox)
        statusBarRow.addArrangedSubview(branchBox)

        stateBox = makePillBox(tint: .systemGreen)
        stateBox.setContentHuggingPriority(.required, for: .vertical)
        stateBox.setContentHuggingPriority(.required, for: .horizontal)
        statusBadgeLbl = NSTextField(labelWithString: "")
        statusBadgeLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        attachLabel(statusBadgeLbl, to: stateBox)
        statusBarRow.addArrangedSubview(stateBox)

        let sSpacer = NSView()
        sSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        statusBarRow.addArrangedSubview(sSpacer)

        commitCountLbl = NSTextField(labelWithString: "")
        commitCountLbl.font = NSFont.systemFont(ofSize: 11.5)
        commitCountLbl.textColor = .tertiaryLabelColor
        statusBarRow.addArrangedSubview(commitCountLbl)

        // Horizontal Side-by-Side Split View (Full-height Commit Graph left + Diff Inspector right)
        splitView = NSSplitView()
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.setContentHuggingPriority(.init(1), for: .vertical)
        splitView.setContentHuggingPriority(.init(1), for: .horizontal)

        let tableScroll = NSScrollView()
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableScroll.hasVerticalScroller = true
        tableScroll.drawsBackground = false
        tableScroll.borderType = .noBorder

        gitTable = NSTableView()
        gitTable.headerView = nil
        gitTable.backgroundColor = .clear
        gitTable.rowHeight = 52
        gitTable.intercellSpacing = NSSize(width: 0, height: 0)
        gitTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        gitTable.delegate = self
        gitTable.dataSource = self

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("gitRow"))
        col.resizingMask = .autoresizingMask
        col.width = 420
        gitTable.addTableColumn(col)
        tableScroll.documentView = gitTable

        let graphPane = NSView()
        graphPane.addSubview(tableScroll)
        NSLayoutConstraint.activate([
            tableScroll.topAnchor.constraint(equalTo: graphPane.topAnchor, constant: 4),
            tableScroll.leadingAnchor.constraint(equalTo: graphPane.leadingAnchor, constant: 4),
            tableScroll.trailingAnchor.constraint(equalTo: graphPane.trailingAnchor, constant: -4),
            tableScroll.bottomAnchor.constraint(equalTo: graphPane.bottomAnchor, constant: -4)
        ])

        diffPaneView = NSView()
        let diffPane = diffPaneView!
        diffPane.wantsLayer = true
        diffPane.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.025).cgColor

        let dBar = NSStackView()
        dBar.translatesAutoresizingMaskIntoConstraints = false
        dBar.orientation = .horizontal
        dBar.alignment = .centerY

        diffHeaderLbl = NSTextField(labelWithString: "")
        diffHeaderLbl.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        diffHeaderLbl.lineBreakMode = .byTruncatingTail
        diffHeaderLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        dBar.addArrangedSubview(diffHeaderLbl)

        let dSpacer = NSView()
        dSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        dBar.addArrangedSubview(dSpacer)

        copyDiffBtn = makeActionButton("Copy Diff for AI", symbol: "doc.on.doc", controlSize: .small) { [weak self] in
            self?.copyCurrentDiff()
        }
        dBar.addArrangedSubview(copyDiffBtn)

        let dSep = NSBox()
        dSep.boxType = .separator
        dSep.translatesAutoresizingMaskIntoConstraints = false

        let dScroll = NSScrollView()
        dScroll.translatesAutoresizingMaskIntoConstraints = false
        dScroll.hasVerticalScroller = true
        dScroll.drawsBackground = false
        dScroll.borderType = .noBorder

        diffTextView = NSTextView()
        diffTextView.isEditable = false
        diffTextView.isSelectable = true
        diffTextView.drawsBackground = false
        diffTextView.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        diffTextView.textColor = .labelColor
        diffTextView.textContainerInset = NSSize(width: 14, height: 10)
        diffTextView.isVerticallyResizable = true
        diffTextView.isHorizontallyResizable = false
        diffTextView.autoresizingMask = [.width]
        diffTextView.textContainer?.widthTracksTextView = true
        dScroll.documentView = diffTextView

        diffPane.addSubview(dBar)
        diffPane.addSubview(dSep)
        diffPane.addSubview(dScroll)
        NSLayoutConstraint.activate([
            dBar.topAnchor.constraint(equalTo: diffPane.topAnchor, constant: 10),
            dBar.leadingAnchor.constraint(equalTo: diffPane.leadingAnchor, constant: 14),
            dBar.trailingAnchor.constraint(equalTo: diffPane.trailingAnchor, constant: -14),

            dSep.topAnchor.constraint(equalTo: dBar.bottomAnchor, constant: 8),
            dSep.leadingAnchor.constraint(equalTo: diffPane.leadingAnchor),
            dSep.trailingAnchor.constraint(equalTo: diffPane.trailingAnchor),

            dScroll.topAnchor.constraint(equalTo: dSep.bottomAnchor),
            dScroll.leadingAnchor.constraint(equalTo: diffPane.leadingAnchor),
            dScroll.trailingAnchor.constraint(equalTo: diffPane.trailingAnchor),
            dScroll.bottomAnchor.constraint(equalTo: diffPane.bottomAnchor, constant: -4)
        ])

        let gWidth = graphPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
        gWidth.priority = .defaultLow
        gWidth.isActive = true

        let dWidth = diffPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
        dWidth.priority = .defaultLow
        dWidth.isActive = true

        splitView.addArrangedSubview(graphPane)
        splitView.addArrangedSubview(diffPane)

        unifiedBox = NSBox()
        unifiedBox.boxType = .custom
        unifiedBox.cornerRadius = 13
        unifiedBox.contentViewMargins = .zero
        unifiedBox.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.55)
        unifiedBox.borderColor = NSColor.labelColor.withAlphaComponent(0.09)
        unifiedBox.borderWidth = 0.75
        unifiedBox.translatesAutoresizingMaskIntoConstraints = false
        unifiedBox.setContentHuggingPriority(.init(1), for: .vertical)
        unifiedBox.setContentHuggingPriority(.init(1), for: .horizontal)
        if let content = unifiedBox.contentView {
            content.addSubview(splitView)
            NSLayoutConstraint.activate([
                splitView.topAnchor.constraint(equalTo: content.topAnchor),
                splitView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                splitView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                splitView.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }

        // Empty / Non-Git State Card
        let eStack = NSStackView()
        eStack.orientation = .vertical
        eStack.alignment = .centerX
        eStack.spacing = 12
        eStack.edgeInsets = NSEdgeInsets(top: 34, left: 30, bottom: 34, right: 30)
        if let icon = makeSymbol("arrow.triangle.branch", pointSize: 38, weight: .regular, color: .secondaryLabelColor) {
            eStack.addArrangedSubview(NSImageView(image: icon))
        }
        emptyTitleLbl = NSTextField(labelWithString: "")
        emptyTitleLbl.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        emptySubLbl = NSTextField(labelWithString: "")
        emptySubLbl.font = NSFont.systemFont(ofSize: 12.5)
        emptySubLbl.textColor = .secondaryLabelColor
        initGitBtn = makeActionButton("", symbol: "plus", accent: true) { [weak self] in
            self?.initializeGitForActiveProject()
        }
        eStack.addArrangedSubview(emptyTitleLbl)
        eStack.addArrangedSubview(emptySubLbl)
        eStack.addArrangedSubview(initGitBtn)
        emptyCard = makeGlassCardBox(highlighted: false, innerStack: eStack)

        view.addSubview(headerRow)
        view.addSubview(statusBarRow)
        view.addSubview(unifiedBox)
        view.addSubview(emptyCard)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            statusBarRow.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 10),
            statusBarRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            statusBarRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            unifiedBox.topAnchor.constraint(equalTo: statusBarRow.bottomAnchor, constant: 12),
            unifiedBox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            unifiedBox.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            unifiedBox.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -22),

            emptyCard.topAnchor.constraint(equalTo: statusBarRow.bottomAnchor, constant: 14),
            emptyCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            emptyCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28)
        ])

        updateLocalization()
    }

    private func makePillBox(tint: NSColor) -> NSBox {
        let b = NSBox()
        b.boxType = .custom
        b.cornerRadius = 8
        b.borderWidth = 0
        b.contentViewMargins = .zero
        b.fillColor = tint.withAlphaComponent(0.13)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }

    private func attachLabel(_ label: NSTextField, to box: NSBox) {
        let s = NSStackView()
        s.edgeInsets = NSEdgeInsets(top: 3, left: 10, bottom: 3, right: 10)
        s.addArrangedSubview(label)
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
    }

    func updateLocalization() {
        titleLbl.stringValue = L10n.t("Git History", "Historique Git")
        subLbl.stringValue = L10n.t(
            "Visual branch graph, commits, and diffs for your project.",
            "Graphe des branches, commits et modifications de votre projet."
        )
        toggleDiffBtn?.title = isDiffVisible
            ? L10n.t("Hide Diff", "Masquer diff")
            : L10n.t("Show Diff", "Afficher diff")
        checkpointBtn.title = L10n.t("Checkpoint", "Sauvegarder")
        copyDiffBtn.title = L10n.t("Copy Diff for AI", "Copier le diff pour l'IA")
        emptyTitleLbl.stringValue = L10n.t("This folder doesn't use Git yet", "Ce dossier n'utilise pas encore Git")
        emptySubLbl.stringValue = L10n.t(
            "Non-git folders like Obsidian vaults work normally without Git, or you can enable Git history here.",
            "Les dossiers sans Git (comme Obsidian) fonctionnent normalement, ou vous pouvez activer l'historique ici."
        )
        initGitBtn.title = L10n.t("Initialize Git Here", "Initialiser Git ici")
    }

    func reload() {
        updateLocalization()
        reloadWorkspacePopup()

        guard let root = menuController?.root else {
            unifiedBox.isHidden = true
            statusBarRow.isHidden = true
            checkpointBtn.isEnabled = false
            emptyCard.isHidden = false
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snap = GitGraphService.loadSnapshot(root: root)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.snapshot = snap
                if !snap.isGitRepo {
                    self.unifiedBox.isHidden = true
                    self.statusBarRow.isHidden = true
                    self.checkpointBtn.isEnabled = false
                    self.emptyCard.isHidden = false
                    return
                }

                self.emptyCard.isHidden = true
                self.statusBarRow.isHidden = false
                self.unifiedBox.isHidden = false
                self.checkpointBtn.isEnabled = true

                self.branchBadgeLbl.stringValue = "⎇ \(snap.currentBranch)"
                if snap.dirtyCount == 0 {
                    self.stateBox.fillColor = NSColor.systemGreen.withAlphaComponent(0.13)
                    self.statusBadgeLbl.stringValue = L10n.t("Working tree clean", "Aucune modification en attente")
                    self.statusBadgeLbl.textColor = .systemGreen
                } else {
                    self.stateBox.fillColor = NSColor.systemOrange.withAlphaComponent(0.14)
                    self.statusBadgeLbl.stringValue = L10n.t(
                        "\(snap.dirtyCount) uncommitted change(s)",
                        "\(snap.dirtyCount) modification(s) en attente"
                    )
                    self.statusBadgeLbl.textColor = .systemOrange
                }
                self.commitCountLbl.stringValue = "\(snap.commits.count) commits"

                self.gitTable.reloadData()
                if !self.didSetInitialSplit {
                    self.didSetInitialSplit = true
                    DispatchQueue.main.async {
                        let w = self.splitView.bounds.width
                        if w > 240 {
                            self.splitView.setPosition(w * 0.58, ofDividerAt: 0)
                        }
                    }
                }
                if !snap.commits.isEmpty {
                    self.gitTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                    self.loadDiff(for: snap.commits[0], root: root)
                } else {
                    self.selectedCommit = nil
                    self.currentDiffText = ""
                    self.diffHeaderLbl.stringValue = L10n.t("No commits yet", "Aucun commit pour l'instant")
                    self.diffTextView.string = ""
                }
            }
        }
    }

    private func reloadWorkspacePopup() {
        workspacePopup.removeAllItems()
        let workspaces = WorkspaceStore.shared.workspaces
        if workspaces.isEmpty {
            workspacePopup.addItem(withTitle: L10n.t("No Workspace", "Aucun espace"))
            workspacePopup.isEnabled = false
            return
        }
        workspacePopup.isEnabled = true
        for ws in workspaces {
            let item = NSMenuItem(title: ws.name, action: nil, keyEquivalent: "")
            item.representedObject = ws.id
            workspacePopup.menu?.addItem(item)
        }
        if let activeId = WorkspaceStore.shared.activeWorkspaceId,
           let idx = workspaces.firstIndex(where: { $0.id == activeId }) {
            workspacePopup.selectItem(at: idx)
        }
    }

    private func buildColoredDiff(_ raw: String) -> NSAttributedString {
        let baseFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        let result = NSMutableAttributedString()
        let lines = raw.components(separatedBy: "\n")

        for (idx, line) in lines.enumerated() {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: NSColor.labelColor
            ]
            if line.hasPrefix("+") && !line.hasPrefix("+++") {
                attrs[.foregroundColor] = NSColor.systemGreen
                attrs[.backgroundColor] = NSColor.systemGreen.withAlphaComponent(0.08)
            } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                attrs[.foregroundColor] = NSColor.systemRed
                attrs[.backgroundColor] = NSColor.systemRed.withAlphaComponent(0.08)
            } else if line.hasPrefix("@@") {
                attrs[.foregroundColor] = NSColor.systemBlue
                attrs[.font] = boldFont
            } else if line.hasPrefix("diff --git") || line.hasPrefix("commit ") {
                attrs[.foregroundColor] = NSColor.labelColor
                attrs[.font] = boldFont
            } else if line.hasPrefix("Author:") || line.hasPrefix("Date:") || line.hasPrefix("index ") {
                attrs[.foregroundColor] = NSColor.secondaryLabelColor
            }
            let suffix = idx < lines.count - 1 ? "\n" : ""
            result.append(NSAttributedString(string: line + suffix, attributes: attrs))
        }
        return result
    }

    private func loadDiff(for commit: GitCommitNode, root: URL) {
        self.selectedCommit = commit
        self.diffHeaderLbl.stringValue = "\(commit.shortHash) - \(commit.subject)"
        self.diffTextView.string = L10n.t("Loading commit diff…", "Chargement du diff…")
        let targetHash = commit.hash

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let diff = GitGraphService.loadCommitDetails(root: root, hash: targetHash)
            let colored = self?.buildColoredDiff(diff)
            DispatchQueue.main.async {
                guard let self = self, self.selectedCommit?.hash == targetHash else { return }
                self.currentDiffText = diff
                if let attr = colored {
                    self.diffTextView.textStorage?.setAttributedString(attr)
                } else {
                    self.diffTextView.string = diff
                }
            }
        }
    }

    private func copyCurrentDiff() {
        guard let commit = selectedCommit, !currentDiffText.isEmpty else { return }
        let payload = """
        # GIT COMMIT: \(commit.shortHash) (\(commit.subject))
        Source: dump-src

        ```diff
        \(currentDiffText)
        ```
        """
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(payload, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        menuController?.setRouterState(.copied, holdDuration: 1.2)
    }

    private func promptCheckpoint() {
        guard let root = menuController?.root else { return }
        let alert = NSAlert()
        alert.messageText = L10n.t("Save Git Checkpoint", "Créer un point de sauvegarde Git")
        alert.informativeText = L10n.t(
            "Stages all changes and creates a commit in \(root.lastPathComponent).",
            "Enregistre toutes les modifications dans \(root.lastPathComponent)."
        )
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        input.placeholderString = L10n.t("Checkpoint message…", "Message de sauvegarde…")
        alert.accessoryView = input
        alert.addButton(withTitle: L10n.t("Save Commit", "Enregistrer"))
        alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))

        if alert.runModal() == .alertFirstButtonReturn {
            let msg = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let commitMsg = msg.isEmpty ? "chore: checkpoint" : msg
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                _ = runGit(root: root, args: ["add", "-A"])
                _ = runGit(root: root, args: ["commit", "-m", commitMsg])
                DispatchQueue.main.async {
                    self?.reload()
                    self?.menuController?.setRouterState(.success, holdDuration: 1.2)
                }
            }
        }
    }

    private func initializeGitForActiveProject() {
        guard let root = menuController?.root else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = runGit(root: root, args: ["init"])
            DispatchQueue.main.async {
                self?.reload()
            }
        }
    }

    private func toggleDiffPane() {
        isDiffVisible.toggle()
        diffPaneView.isHidden = !isDiffVisible
        splitView.adjustSubviews()
        if isDiffVisible {
            let w = splitView.bounds.width
            if w > 240 {
                splitView.setPosition(w * 0.58, ofDividerAt: 0)
            }
        }
        updateLocalization()
    }

    @objc private func onProjectChanged(_ sender: NSPopUpButton) {
        guard let id = sender.selectedItem?.representedObject as? String else { return }
        menuController?.switchWorkspace(id: id)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return snapshot.commits.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < snapshot.commits.count else { return nil }
        let c = snapshot.commits[row]

        let rowView = NSStackView()
        rowView.orientation = .horizontal
        rowView.spacing = 8
        rowView.alignment = .centerY
        rowView.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 12)

        let maxVisibleLane = max(c.lane, max(c.incomingTopLanes.max() ?? 0, max(c.passingThroughLanes.max() ?? 0, c.outgoingBottomLanes.max() ?? 0)))
        let railWidth = max(40, 26 + CGFloat(min(maxVisibleLane + 1, 9)) * 18)

        let rail = GitRailCanvasView()
        rail.node = c
        rail.translatesAutoresizingMaskIntoConstraints = false
        rail.widthAnchor.constraint(equalToConstant: railWidth).isActive = true
        rail.heightAnchor.constraint(equalToConstant: 52).isActive = true
        rowView.addArrangedSubview(rail)

        let commitStack = NSStackView()
        commitStack.orientation = .vertical
        commitStack.alignment = .leading
        commitStack.spacing = 2
        commitStack.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let line1 = NSStackView()
        line1.orientation = .horizontal
        line1.spacing = 6
        line1.alignment = .centerY

        for ref in c.refs.prefix(2) {
            let isHeadRef = ref.contains("HEAD")
            let tint: NSColor = isHeadRef ? .systemBlue : (ref.hasPrefix("tag:") ? .systemOrange : .systemPurple)
            let pBox = makePillBox(tint: tint)
            pBox.cornerRadius = 5
            let lbl = NSTextField(labelWithString: ref.replacingOccurrences(of: "HEAD -> ", with: ""))
            lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            lbl.textColor = tint
            let pStack = NSStackView()
            pStack.edgeInsets = NSEdgeInsets(top: 1.5, left: 6, bottom: 1.5, right: 6)
            pStack.addArrangedSubview(lbl)
            pStack.translatesAutoresizingMaskIntoConstraints = false
            if let pc = pBox.contentView {
                pc.addSubview(pStack)
                NSLayoutConstraint.activate([
                    pStack.topAnchor.constraint(equalTo: pc.topAnchor),
                    pStack.leadingAnchor.constraint(equalTo: pc.leadingAnchor),
                    pStack.trailingAnchor.constraint(equalTo: pc.trailingAnchor),
                    pStack.bottomAnchor.constraint(equalTo: pc.bottomAnchor)
                ])
            }
            line1.addArrangedSubview(pBox)
        }

        let subjLbl = NSTextField(labelWithString: c.subject)
        subjLbl.font = NSFont.systemFont(ofSize: 13, weight: c.isHead ? .semibold : .medium)
        subjLbl.lineBreakMode = .byTruncatingTail
        subjLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        line1.addArrangedSubview(subjLbl)

        let line2 = NSTextField(labelWithString: "\(c.shortHash) · \(c.author) · \(c.relDate)")
        line2.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        line2.textColor = .secondaryLabelColor
        line2.lineBreakMode = .byTruncatingTail

        commitStack.addArrangedSubview(line1)
        commitStack.addArrangedSubview(line2)
        rowView.addArrangedSubview(commitStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        rowView.addArrangedSubview(spacer)

        return rowView
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = gitTable.selectedRow
        if row >= 0 && row < snapshot.commits.count, let root = menuController?.root {
            loadDiff(for: snapshot.commits[row], root: root)
        }
    }
}
