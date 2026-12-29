import Foundation
import AppKit
import Carbon
import QuartzCore

final class MenuBarController: NSObject, NSApplicationDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var root: URL?
    var dryRun: Bool = false
    var active: Bool = true
    var store: ClipboardSourceStore?
    var indexer: ProjectIndexer?

    var lastChangeCount: Int = -1
    var lastHash: String = ""
    var timer: Timer?

    var searchController: RealtimeSearchController?
    var dumpSkillsController: DumpSkillsController?
    var dumpPlansController: DumpPlansController?
    var dumpFoldersController: DumpFoldersController?
    var dumpActivityController: DumpActivityController?
    var mainWindowController: MainAppWindowController?
    var openWindowOnLaunch: Bool = false
    private var hotKeyRefs: [EventHotKeyRef?] = []

    var currentState: RouterState = .normal
    var lastActionState: RouterState = .normal
    var runningSummary: String = ""
    var blobState: RouterState { return active ? lastActionState : .paused }
    var currentTint: NSColor = colorForState(.normal)
    var trayIconView: TrayIconView?
    var animTimer: Timer?
    var revertTimer: Timer?

    init(initialRoot: URL?, dryRun: Bool, openWindowOnLaunch: Bool = false) {
        self.dryRun = dryRun
        self.openWindowOnLaunch = openWindowOnLaunch
        super.init()

        if let r = initialRoot, r.path != "/" {
            WorkspaceStore.shared.registerOrSelect(url: r, dryRun: dryRun)
        } else {
            WorkspaceStore.shared.load()
        }
        syncWithActiveWorkspace(rebuildUI: false)
    }

    func syncWithActiveWorkspace(rebuildUI: Bool = true) {
        if let ws = WorkspaceStore.shared.activeWorkspace {
            self.root = ws.url
            self.dryRun = ws.dryRun
            self.store = ClipboardSourceStore(root: ws.url)
            if let idx = self.indexer {
                idx.updateRootAsync(ws.url) { [weak self] in
                    if let sc = self?.searchController, sc.window.isVisible {
                        sc.updateFilter(query: sc.searchField.stringValue)
                    }
                }
                if let sc = self.searchController {
                    sc.indexer = idx
                    sc.stagedPaths.removeAll()
                }
            } else {
                let idx = ProjectIndexer(root: ws.url, deferIndex: true)
                self.indexer = idx
                idx.reindexAsync { [weak self] in
                    if let sc = self?.searchController, sc.window.isVisible {
                        sc.updateFilter(query: sc.searchField.stringValue)
                    }
                }
            }
        } else {
            self.root = nil
            self.store = nil
            self.indexer = nil
            self.searchController = nil
        }
        if rebuildUI {
            rebuildMenu()
            mainWindowController?.invalidateTabs([.dashboard, .projects, .activity, .git, .permissions])
        }
    }

    func switchWorkspace(id: String) {
        lastActionState = .normal
        WorkspaceStore.shared.select(id: id)
        syncWithActiveWorkspace()
    }

    func promptAddProject() {
        let panel = NSOpenPanel()
        panel.title = "Select Project or Obsidian Vault Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            WorkspaceStore.shared.registerOrSelect(url: url, dryRun: false)
            syncWithActiveWorkspace()
        }
    }

    func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Open Clip Dump", action: #selector(openDashboard), keyEquivalent: "o")
        appMenu.addItem(withTitle: "Security & Access…", action: #selector(openPermissions), keyEquivalent: "")
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide Clip Dump", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit Clip Dump", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Add Workspace Folder…", action: #selector(addProjectFromMenu), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "Share Files with AI…", action: #selector(onDumpSrc), keyEquivalent: "")
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private func setupTrayIconView() {
        guard let button = statusItem.button, trayIconView == nil else { return }
        button.image = NSImage(size: NSSize(width: 18, height: 18))
        button.imagePosition = .imageOnly

        let view = TrayIconView(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        view.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(view)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 18),
            view.heightAnchor.constraint(equalToConstant: 18),
            view.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            view.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        self.trayIconView = view
    }

    private func applyTrayIcon(for state: RouterState, animated: Bool = true, duration: TimeInterval? = nil) {
        setupTrayIconView()
        if state == .running {
            trayIconView?.setThinkingPulse(canvasEdge: 18)
            return
        }
        let entry = TrayIconCache.shared.entry(for: state, canvasEdge: 18)
        let fadeDuration = duration ?? ((state == .normal || state == .paused) ? 0.45 : 0.26)
        trayIconView?.setIcon(entry.image, cacheKey: entry.key, animated: animated, duration: fadeDuration)
    }

    func syncStateAppearance() {
        let state = currentState
        currentTint = colorForState(state)
        applyTrayIcon(for: state, animated: true)
        NotificationCenter.default.post(name: .routerStateDidChange, object: state)
    }

    func easeToColor(_ target: NSColor, duration: TimeInterval = 0.28, completion: (() -> Void)? = nil) {
        currentTint = target
        applyTrayIcon(for: currentState, animated: true, duration: duration)
        completion?()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !Bundle.main.bundlePath.hasSuffix(".app") {
            let candidates: [String] = [
                root?.appendingPathComponent("build/ClipDump.app/Contents/Resources/AppIcon.icns").path,
                root?.appendingPathComponent("assets/AppIcon.png").path,
                "/Applications/ClipDump.app/Contents/Resources/AppIcon.icns",
                FileManager.default.currentDirectoryPath + "/build/ClipDump.app/Contents/Resources/AppIcon.icns",
                FileManager.default.currentDirectoryPath + "/assets/AppIcon.png"
            ].compactMap { $0 }
            for p in candidates where FileManager.default.fileExists(atPath: p) {
                if let img = NSImage(contentsOfFile: p) {
                    NSApp.applicationIconImage = img
                    break
                }
            }
        }
        applyAppTheme()
        setupMainMenu()
        lastChangeCount = NSPasteboard.general.changeCount
        lastHash = sha256Hex(NSPasteboard.general.string(forType: .string) ?? "")

        currentState = active ? .normal : .paused
        currentTint = colorForState(currentState)
        applyTrayIcon(for: currentState, animated: false)

        // Zero-idle: pickers and main window are created lazily only on first open/shortcut
        NotificationCenter.default.addObserver(forName: .routerSkillsDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildMenu()
        }

        setupGlobalShortcut()

        let t = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.pollPasteboard()
        }
        RunLoop.main.add(t, forMode: .common)
        self.timer = t

        if openWindowOnLaunch {
            openDashboard()
        }

        DispatchQueue.main.async { [weak self] in
            self?.rebuildMenu()
        }
        DispatchQueue.global(qos: .utility).async {
            _ = CLIShellInstaller.installSilentIfNeeded()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDashboard()
        return true
    }

    func setRouterState(_ state: RouterState, holdDuration: TimeInterval = 1.3) {
        let applyBlock = { [weak self] in
            guard let self = self else { return }
            let wasAlreadyRunning = (self.currentState == .running && state == .running)
            self.revertTimer?.invalidate()
            self.currentState = state
            if self.active && state != .paused {
                self.lastActionState = state
            }
            if state != .running {
                self.runningSummary = ""
            }

            // Trigger GPU-composited fade synchronously before audio chime for 0ms desync and 0% per-frame CPU
            let targetColor = colorForState(state)
            self.currentTint = targetColor
            self.applyTrayIcon(for: state, animated: true, duration: (state == .normal || state == .paused) ? 0.45 : 0.26)
            NotificationCenter.default.post(name: .routerStateDidChange, object: state)

            if !wasAlreadyRunning {
                RouterSoundPlayer.shared.play(for: state)
            }

            let baseState: RouterState = self.active ? .normal : .paused
            if state != baseState && state != .running {
                let t = Timer(timeInterval: holdDuration, repeats: false) { [weak self] _ in
                    guard let self = self else { return }
                    let revertState: RouterState = self.active ? .normal : .paused
                    self.currentState = revertState
                    self.currentTint = colorForState(revertState)
                    self.applyTrayIcon(for: revertState, animated: true, duration: 0.48)
                    NotificationCenter.default.post(name: .routerStateDidChange, object: revertState)
                }
                self.revertTimer = t
                RunLoop.main.add(t, forMode: .common)
            }
        }

        if Thread.isMainThread {
            applyBlock()
        } else {
            DispatchQueue.main.async(execute: applyBlock)
        }
    }

    func setupGlobalShortcut() {
        let modifiers = UInt32(cmdKey | shiftKey)
        var refD: EventHotKeyRef?
        var refS: EventHotKeyRef?
        var refG: EventHotKeyRef?
        var refA: EventHotKeyRef?
        var refF: EventHotKeyRef?
        let idD = EventHotKeyID(signature: OSType(0x444D5053), id: 1)
        let idS = EventHotKeyID(signature: OSType(0x444D5053), id: 2)
        let idG = EventHotKeyID(signature: OSType(0x444D5053), id: 3)
        let idA = EventHotKeyID(signature: OSType(0x444D5053), id: 4)
        let idF = EventHotKeyID(signature: OSType(0x444D5053), id: 5)

        let stD = RegisterEventHotKey(UInt32(kVK_ANSI_D), modifiers, idD, GetEventDispatcherTarget(), 0, &refD)
        let stS = RegisterEventHotKey(UInt32(kVK_ANSI_S), modifiers, idS, GetEventDispatcherTarget(), 0, &refS)
        let stG = RegisterEventHotKey(UInt32(kVK_ANSI_G), modifiers, idG, GetEventDispatcherTarget(), 0, &refG)
        let stA = RegisterEventHotKey(UInt32(kVK_ANSI_A), modifiers, idA, GetEventDispatcherTarget(), 0, &refA)
        let stF = RegisterEventHotKey(UInt32(kVK_ANSI_F), modifiers, idF, GetEventDispatcherTarget(), 0, &refF)
        hotKeyRefs = [refD, refS, refG, refA, refF]

        if stD == noErr || stS == noErr || stG == noErr || stA == noErr || stF == noErr {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { (_, event, userData) -> OSStatus in
                let controller = Unmanaged<MenuBarController>.fromOpaque(userData!).takeUnretainedValue()
                var hkID = EventHotKeyID()
                if let ev = event {
                    GetEventParameter(
                        ev,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &hkID
                    )
                }
                DispatchQueue.main.async {
                    switch hkID.id {
                    case 2: controller.onDumpSkills()
                    case 3: controller.onDumpPlans()
                    case 4: controller.onDumpActivity()
                    case 5: controller.onDumpFolders()
                    default: controller.onDumpSrc()
                    }
                }
                return noErr
            }, 1, &eventType, UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()), nil)
            print("\(ui.bold(ui.cyan("◆ router active:"))) \(ui.green("⌘⇧A")) Activity · \(ui.green("⌘⇧S")) Skills · \(ui.green("⌘⇧D")) Files · \(ui.green("⌘⇧F")) Folders · \(ui.green("⌘⇧G")) Goals")
        }
    }

    func rebuildMenu() {
        let menu = NSMenu()

        let dashItem = NSMenuItem(title: L10n.t("Open Clip Dump…", "Ouvrir Clip Dump…"), action: #selector(openDashboard), keyEquivalent: "o")
        dashItem.target = self
        menu.addItem(dashItem)

        let projectsItem = NSMenuItem(title: L10n.t("Folders", "Dossiers"), action: nil, keyEquivalent: "")
        let projectsSubmenu = NSMenu()
        let workspaces = WorkspaceStore.shared.workspaces
        if workspaces.isEmpty {
            let emptyItem = NSMenuItem(title: L10n.t("No Folders Added", "Aucun dossier ajouté"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            projectsSubmenu.addItem(emptyItem)
        } else {
            for ws in workspaces {
                let item = NSMenuItem(title: ws.name, action: #selector(selectProjectFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = ws.id
                item.toolTip = ws.path
                item.state = (ws.id == WorkspaceStore.shared.activeWorkspaceId) ? .on : .off
                projectsSubmenu.addItem(item)
            }
        }
        projectsSubmenu.addItem(NSMenuItem.separator())
        let addProjItem = NSMenuItem(title: L10n.t("Add Folder…", "Ajouter un dossier…"), action: #selector(addProjectFromMenu), keyEquivalent: "")
        addProjItem.target = self
        projectsSubmenu.addItem(addProjItem)
        projectsItem.submenu = projectsSubmenu
        menu.addItem(projectsItem)

        menu.addItem(NSMenuItem.separator())

        let watchItem = NSMenuItem(title: L10n.t("Watch Clipboard", "Surveillance auto"), action: #selector(toggleActive), keyEquivalent: "")
        watchItem.target = self
        watchItem.state = active ? .on : .off
        menu.addItem(watchItem)

        let dryItem = NSMenuItem(title: L10n.t("Safe Preview Mode", "Mode aperçu sécurisé"), action: #selector(toggleDryRun), keyEquivalent: "")
        dryItem.target = self
        dryItem.state = dryRun ? .on : .off
        menu.addItem(dryItem)

        menu.addItem(NSMenuItem.separator())

        let sourcesItem = NSMenuItem(title: L10n.t("Trusted Apps…", "Apps autorisées…"), action: #selector(openSources), keyEquivalent: "s")
        sourcesItem.target = self
        menu.addItem(sourcesItem)

        let dumpItem = NSMenuItem(title: L10n.t("Share Files with AI (⌘⇧D)…", "Partager des fichiers (⌘⇧D)…"), action: #selector(onDumpSrc), keyEquivalent: "d")
        dumpItem.target = self
        dumpItem.isEnabled = (indexer != nil)
        menu.addItem(dumpItem)

        let dumpSkillsItem = NSMenuItem(title: L10n.t("Share Skills (⌘⇧S)…", "Partager des compétences (⌘⇧S)…"), action: #selector(onDumpSkills), keyEquivalent: "")
        dumpSkillsItem.target = self
        menu.addItem(dumpSkillsItem)

        let dumpFoldersItem = NSMenuItem(title: L10n.t("Switch Folder (⌘⇧F)…", "Changer de dossier (⌘⇧F)…"), action: #selector(onDumpFolders), keyEquivalent: "")
        dumpFoldersItem.target = self
        menu.addItem(dumpFoldersItem)

        let dumpPlansItem = NSMenuItem(title: L10n.t("Share Goals (⌘⇧G)…", "Partager des objectifs (⌘⇧G)…"), action: #selector(onDumpPlans), keyEquivalent: "")
        dumpPlansItem.target = self
        dumpPlansItem.isEnabled = (root != nil)
        menu.addItem(dumpPlansItem)

        let dumpActivityItem = NSMenuItem(title: L10n.t("Activity Picker (⌘⇧A)…", "Activité rapide (⌘⇧A)…"), action: #selector(onDumpActivity), keyEquivalent: "")
        dumpActivityItem.target = self
        menu.addItem(dumpActivityItem)

        let mgrItem = NSMenuItem(title: L10n.t("Copy Manager Prompt", "Copier le Gestionnaire"), action: #selector(onCopyManagerPrompt), keyEquivalent: "")
        mgrItem.target = self
        menu.addItem(mgrItem)

        let skillsMenuItem = NSMenuItem(title: L10n.t("Skills", "Compétences"), action: nil, keyEquivalent: "")
        let skillsSubmenu = NSMenu()
        let activeSkills = SkillStore.shared.activeSkills
        if activeSkills.isEmpty {
            let emptySkillItem = NSMenuItem(title: L10n.t("No Active Skills", "Aucune compétence active"), action: nil, keyEquivalent: "")
            emptySkillItem.isEnabled = false
            skillsSubmenu.addItem(emptySkillItem)
        } else {
            for s in activeSkills {
                let item = NSMenuItem(title: "\(s.name) (\(s.folder))", action: #selector(copySkillFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = s.relPath
                skillsSubmenu.addItem(item)
            }
        }
        skillsMenuItem.submenu = skillsSubmenu
        menu.addItem(skillsMenuItem)

        let processItem = NSMenuItem(title: L10n.t("Process Clipboard Now", "Traiter le presse-papiers"), action: #selector(processNow), keyEquivalent: "p")
        processItem.target = self
        processItem.isEnabled = (root != nil)
        menu.addItem(processItem)

        let permsItem = NSMenuItem(title: L10n.t("Security & Access…", "Sécurité et accès…"), action: #selector(openPermissions), keyEquivalent: "")
        permsItem.target = self
        menu.addItem(permsItem)

        let settingsItem = NSMenuItem(title: L10n.t("Settings…", "Réglages…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: L10n.t("Quit", "Quitter"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc func openDashboard() {
        if mainWindowController == nil {
            mainWindowController = MainAppWindowController(controller: self)
        }
        mainWindowController?.show(tab: nil)
    }

    func openDashboardTab(_ tab: MainAppWindowController.NavTab) {
        if mainWindowController == nil {
            mainWindowController = MainAppWindowController(controller: self)
        }
        mainWindowController?.show(tab: tab)
    }

    @objc func installCLICommand() {
        do {
            let res = try CLIShellInstaller.install()
            rebuildMenu()
            mainWindowController?.invalidateTabs([.settings])
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L10n.t(
                "Shell command 'clipdump' installed in PATH",
                "Commande Terminal 'clipdump' installée dans PATH"
            )
            var info = L10n.t(
                "Installed at:\n\(res.path)\n\nYou can now run `clipdump` from Terminal.",
                "Installée dans :\n\(res.path)\n\nVous pouvez maintenant lancer `clipdump` depuis le Terminal."
            )
            if res.addedToZshrc {
                info += L10n.t(
                    "\n\nAdded ~/.local/bin to ~/.zshrc (open a new Terminal tab to use it).",
                    "\n\n~/.local/bin a été ajouté à ~/.zshrc (ouvrez un nouvel onglet Terminal)."
                )
            }
            alert.informativeText = info
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.t("Failed to install 'clipdump' command", "Échec de l'installation de 'clipdump'")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc func uninstallCLICommand() {
        _ = CLIShellInstaller.uninstall()
        rebuildMenu()
        mainWindowController?.invalidateTabs([.settings])
    }

    @objc func selectProjectFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        switchWorkspace(id: id)
    }

    @objc func addProjectFromMenu() {
        promptAddProject()
    }

    @objc func toggleActive() {
        active.toggle()
        if active {
            lastChangeCount = NSPasteboard.general.changeCount
            lastHash = sha256Hex(NSPasteboard.general.string(forType: .string) ?? "")
        }
        if active {
            lastActionState = .normal
        }
        let nextState: RouterState = active ? .normal : .paused
        currentState = nextState
        syncStateAppearance()
        rebuildMenu()
        mainWindowController?.refreshAll()
    }

    @objc func toggleDryRun() {
        dryRun.toggle()
        if let activeId = WorkspaceStore.shared.activeWorkspaceId {
            WorkspaceStore.shared.setDryRun(for: activeId, dryRun)
        }
        rebuildMenu()
        mainWindowController?.refreshAll()
    }

    @objc func openSources() {
        openDashboardTab(.sources)
    }

    @objc func openPermissions() {
        mainWindowController?.securitySegmentIndex = 0
        mainWindowController?.dirtyTabs.insert(.permissions)
        openDashboardTab(.permissions)
    }

    @objc func openSettings() {
        openDashboardTab(.settings)
    }

    func syncPasteboardSnapshot() {
        lastChangeCount = NSPasteboard.general.changeCount
        lastHash = sha256Hex(NSPasteboard.general.string(forType: .string) ?? "")
    }

    @objc func onCopyManagerPrompt() {
        let prompt = SkillStore.shared.buildManagerPrompt()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(prompt, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        syncPasteboardSnapshot()
        setRouterState(.copied, holdDuration: 1.3)
    }

    @objc func copySkillFromMenu(_ sender: NSMenuItem) {
        guard let rel = sender.representedObject as? String,
              let skill = SkillStore.shared.skills.first(where: { $0.relPath == rel }) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(skill.body.isEmpty ? skill.rawContent : skill.body, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        setRouterState(.copied, holdDuration: 1.3)
    }

    @objc func onDumpSkills() {
        if dumpSkillsController == nil {
            dumpSkillsController = DumpSkillsController()
        }
        setRouterState(.normal)
        dumpSkillsController?.show(onCopied: { [weak self] _, _ in
            self?.syncPasteboardSnapshot()
            self?.setRouterState(.copied, holdDuration: 1.4)
        }, onDismiss: { [weak self] in
            guard let self = self else { return }
            let baseState: RouterState = self.active ? .normal : .paused
            self.currentState = baseState
            self.syncStateAppearance()
        })
    }

    @objc func onDumpActivity() {
        if dumpActivityController == nil {
            dumpActivityController = DumpActivityController()
        }
        setRouterState(.normal)
        dumpActivityController?.show(onCopied: { [weak self] _, _ in
            self?.syncPasteboardSnapshot()
            self?.setRouterState(.copied, holdDuration: 1.4)
        }, onDismiss: { [weak self] in
            guard let self = self else { return }
            let baseState: RouterState = self.active ? .normal : .paused
            self.currentState = baseState
            self.syncStateAppearance()
        })
    }

    @objc func onDumpFolders() {
        if dumpFoldersController == nil {
            dumpFoldersController = DumpFoldersController()
        }
        setRouterState(.normal)
        dumpFoldersController?.show(onSelected: { [weak self] ws in
            self?.switchWorkspace(id: ws.id)
            let baseState: RouterState = (self?.active ?? true) ? .normal : .paused
            self?.currentState = baseState
            self?.syncStateAppearance()
        }, onAddFolder: { [weak self] in
            self?.promptAddProject()
        }, onDismiss: { [weak self] in
            guard let self = self else { return }
            let baseState: RouterState = self.active ? .normal : .paused
            self.currentState = baseState
            self.syncStateAppearance()
        })
    }

    @objc func onDumpPlans() {
        guard let root = root else {
            openDashboard()
            promptAddProject()
            return
        }
        if dumpPlansController == nil {
            dumpPlansController = DumpPlansController()
        }
        setRouterState(.normal)
        dumpPlansController?.show(root: root, onCopied: { [weak self] chosenPlans, tokens in
            guard let self = self else { return }
            self.syncPasteboardSnapshot()
            let projectName = root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent
            EventHistoryStore.shared.append(RouterEvent(
                id: UUID().uuidString,
                timestamp: Date(),
                projectName: projectName,
                projectPath: root.path,
                sourceApp: "Dump Goals",
                status: "copied",
                summary: "GOAL DUMP \(chosenPlans.count) goal(s) (~\(formatTokenCount(tokens)) tokens)",
                actions: chosenPlans.map {
                    RouterEventAction(badge: "DUMP", kind: "dump-goal", target: $0.title, detail: "copied to clipboard", ok: true)
                },
                rawPreview: chosenPlans.map { $0.title }.joined(separator: "\n")
            ))
            self.setRouterState(.copied, holdDuration: 1.4)
        }, onDismiss: { [weak self] in
            guard let self = self else { return }
            let baseState: RouterState = self.active ? .normal : .paused
            self.currentState = baseState
            self.syncStateAppearance()
        })
    }

    @objc func onDumpSrc() {
        guard let root = root, let indexer = indexer else {
            openDashboard()
            promptAddProject()
            return
        }
        if searchController == nil {
            searchController = RealtimeSearchController(indexer: indexer)
        }
        setRouterState(.normal)
        searchController?.show(onSelected: { [weak self] selectedPaths in
            guard let self = self else { return }
            let tokens = buildAndCopyPayload(paths: selectedPaths, root: root)
            self.lastChangeCount = NSPasteboard.general.changeCount
            self.lastHash = sha256Hex(NSPasteboard.general.string(forType: .string) ?? "")
            let projectName = root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent
            let summaryText = tokens > 0
                ? "DUMP \(selectedPaths.count) item(s) (~\(formatTokenCount(tokens)) tokens)"
                : "DUMP \(selectedPaths.count) photo(s)"
            EventHistoryStore.shared.append(RouterEvent(
                id: UUID().uuidString,
                timestamp: Date(),
                projectName: projectName,
                projectPath: root.path,
                sourceApp: "Dump Src",
                status: "copied",
                summary: summaryText,
                actions: selectedPaths.sorted().map {
                    RouterEventAction(badge: "DUMP", kind: "dump", target: $0, detail: "copied to clipboard", ok: true)
                },
                rawPreview: selectedPaths.sorted().joined(separator: "\n")
            ))
            self.setRouterState(.copied, holdDuration: 1.4)
        }, onDismiss: { [weak self] in
            guard let self = self else { return }
            let baseState: RouterState = self.active ? .normal : .paused
            self.currentState = baseState
            self.syncStateAppearance()
        })
        indexer.reindexAsync { [weak self] in
            if let query = self?.searchController?.searchField.stringValue {
                self?.searchController?.updateFilter(query: query)
            }
        }
    }

    @objc func processNow() {
        guard let root = root else { return }
        if let text = NSPasteboard.general.string(forType: .string) {
            lastHash = sha256Hex(text)
            runPayload(
                root: root,
                text: text,
                dryRun: dryRun,
                store: store,
                asyncCommands: true,
                allowInteractivePrompt: true,
                onState: { [weak self] state in
                    self?.setRouterState(state, holdDuration: 1.3)
                },
                onRunningSummary: { [weak self] sum in
                    if Thread.isMainThread { self?.runningSummary = sum }
                    else { DispatchQueue.main.async { self?.runningSummary = sum } }
                },
                completion: { [weak self] success in
                    if success {
                        self?.indexer?.reindexAsync()
                    }
                }
            )
        }
    }

    @objc func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    private let pollerQueue = DispatchQueue(label: "clipdump.pasteboard.poller", qos: .userInteractive)
    private var isPollingActive = false

    func pollPasteboard() {
        guard active, root != nil else { return }
        let pb = NSPasteboard.general
        let count = pb.changeCount
        if count == lastChangeCount { return }
        lastChangeCount = count

        guard !isPollingActive else { return }
        isPollingActive = true

        guard let text = pb.string(forType: .string), !text.isEmpty else {
            isPollingActive = false
            return
        }

        // Heavy SHA-256 payload digest calculation offloaded from main thread to background queue
        pollerQueue.async { [weak self] in
            guard let self = self else { return }
            let h = sha256Hex(text)
            if h == self.lastHash {
                DispatchQueue.main.async { self.isPollingActive = false }
                return
            }
            self.lastHash = h

            DispatchQueue.main.async {
                self.isPollingActive = false
                guard let activeRoot = self.root else { return }
                runPayload(
                    root: activeRoot,
                    text: text,
                    dryRun: self.dryRun,
                    store: self.store,
                    asyncCommands: true,
                    allowInteractivePrompt: true,
                    onState: { [weak self] state in
                        self?.setRouterState(state, holdDuration: 1.3)
                    },
                    onRunningSummary: { [weak self] sum in
                        if Thread.isMainThread { self?.runningSummary = sum }
                        else { DispatchQueue.main.async { self?.runningSummary = sum } }
                    },
                    completion: { [weak self] success in
                        if success {
                            self?.indexer?.reindexAsync()
                        }
                    }
                )
            }
        }
    }
}
