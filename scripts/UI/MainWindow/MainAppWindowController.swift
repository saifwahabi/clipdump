import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

final class MainWindowRootView: NSView {
    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if local.y >= bounds.height - 40 {
            if event.clickCount == 2 {
                window?.performZoom(nil)
                return
            } else if event.clickCount == 1 {
                window?.performDrag(with: event)
                return
            }
        }
        super.mouseDown(with: event)
    }
}

final class MainAppWindowController: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    enum NavTab: Int {
        case dashboard = 0
        case projects = 1
        case activity = 2
        case git = 3
        case skills = 4
        case actions = 5
        case sources = 6
        case permissions = 7
        case settings = 8
        case about = 9
    }

    weak var controller: MenuBarController?
    var window: NSWindow!
    var activeTab: NavTab = .dashboard

    var navButtons: [NavTab: SidebarNavButton] = [:]
    var statusDot: NSView!
    var statusTextLabel: NSTextField!
    var sidebarGemView: TrayIconView!
    var sidebarGlass: NSVisualEffectView!
    var sidebarDivider: NSBox!
    var sidebarWidthConstraint: NSLayoutConstraint!
    var contentHostTopConstraint: NSLayoutConstraint!
    var sidebarToggleBtn: SidebarToggleButton!
    var isSidebarCollapsed: Bool = false
    var aboutPageController: AboutPageController!

    var contentHost: NSView!
    var appTitleLabel: NSTextField!

    var projectsScroll: NSScrollView!
    var projectsStack: NSStackView!
    var lastProjectsTwoColState: Bool = true

    var activityRootView: NSView!
    var activityTitleLabel: NSTextField!
    var activitySubLabel: NSTextField!
    var activityClearBtn: ActionButton!
    var activityScopeSegmented: NSSegmentedControl!
    var activityProjectPopup: NSPopUpButton!
    var activitySearchField: NSSearchField!
    var activityScroll: NSScrollView!
    var activityStack: NSStackView!
    var expandedActionKeys = Set<String>()
    var rawExpandedEventIds = Set<String>()
    var filteredEvents: [RouterEvent] = []
    var activityVisibleLimit = 12
    var lastActivityRenderKey: String = ""
    var lastPermissionsRenderKey: String = ""
    var securitySegmentIndex: Int = 0
    var dirtyTabs: Set<NavTab> = [.dashboard, .projects, .activity, .git, .skills, .actions, .permissions, .settings, .about]
    private var pendingTabRefreshWork: DispatchWorkItem?
    private var prewarmWork: DispatchWorkItem?
    private var activitySearchWork: DispatchWorkItem?
    private let prewarmPriority: [NavTab] = [.dashboard, .actions, .activity, .skills, .permissions, .projects, .settings, .about]

    static let clockTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var dashboardPageController: DashboardPageController!
    var gitPageController: GitGraphPageController!
    var skillsPageController: SkillsPageController!
    var actionsPageController: ActionsPageController!

    var sourcesScroll: NSScrollView!
    var sourcesStack: NSStackView!

    var permissionsScroll: NSScrollView!
    var permissionsStack: NSStackView!

    var settingsScroll: NSScrollView!
    var settingsStack: NSStackView!
    var settingsTargetWorkspaceId: String?
    var docsFolderFieldRef: NSTextField?
    var apiSecretNameFieldRef: NSTextField?
    var apiSecretValueFieldRef: NSSecureTextField?
    var plansFolderFieldRef: NSTextField?
    var prefixFieldRef: NSTextField?
    var localMouseMonitor: Any?

    init(controller: MenuBarController) {
        self.controller = controller
        super.init()
        setupWindow()
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self = self, event.window == self.window else { return event }
            if event.clickCount == 2,
               let cv = self.window.contentView,
               event.locationInWindow.y >= cv.bounds.height - 38 {
                let hit = cv.hitTest(event.locationInWindow)
                if !(hit is NSControl) {
                    self.window.performZoom(nil)
                    return nil
                }
            }
            return event
        }
        NotificationCenter.default.addObserver(self, selector: #selector(onEventsChanged), name: .routerEventsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onWorkspacesChanged), name: .routerWorkspacesDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onStateChanged(_:)), name: .routerStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onSettingsChanged), name: .routerSettingsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onSkillsChanged), name: .routerSkillsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onDashboardDataChanged), name: .routerPlansDidChange, object: nil)
        refreshAll()
    }

    deinit {
        pendingTabRefreshWork?.cancel()
        prewarmWork?.cancel()
        activitySearchWork?.cancel()
        if let m = localMouseMonitor {
            NSEvent.removeMonitor(m)
        }
        NotificationCenter.default.removeObserver(self)
    }

    func setupWindow() {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultW = min(980, max(640, visible.width - 80))
        let defaultH = min(680, max(480, visible.height - 80))

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: defaultW, height: defaultH),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "Clip Dump"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = false
        w.collectionBehavior = [.fullScreenPrimary]
        w.minSize = NSSize(width: 520, height: 400)
        w.maxSize = NSSize(width: 10000, height: 10000)
        w.isReleasedWhenClosed = false

        let rootView = MainWindowRootView(frame: w.contentView!.bounds)
        rootView.autoresizingMask = [.width, .height]

        // 1. Translucent Apple Glass Sidebar
        sidebarGlass = NSVisualEffectView()
        sidebarGlass.translatesAutoresizingMaskIntoConstraints = false
        sidebarGlass.material = .sidebar
        sidebarGlass.blendingMode = .behindWindow
        sidebarGlass.state = .active

        // Clickable Brand Header (opens About & Router Docs)
        let brandClick = ClickableBrandView(frame: .zero)
        brandClick.translatesAutoresizingMaskIntoConstraints = false
        brandClick.toolTip = L10n.t("Open About Clip Dump & Command Docs", "Ouvrir À propos & Docs")
        brandClick.onClick = { [weak self] in
            self?.switchTab(.about)
        }

        let brandRow = NSStackView()
        brandRow.translatesAutoresizingMaskIntoConstraints = false
        brandRow.orientation = .horizontal
        brandRow.spacing = 10
        brandRow.alignment = .centerY
        brandRow.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)

        sidebarGemView = TrayIconView(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        sidebarGemView.translatesAutoresizingMaskIntoConstraints = false
        sidebarGemView.widthAnchor.constraint(equalToConstant: 24).isActive = true
        sidebarGemView.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let initialGem = TrayIconCache.shared.entry(for: .normal, canvasEdge: 24)
        sidebarGemView.setIcon(initialGem.image, cacheKey: initialGem.key, animated: false)
        brandRow.addArrangedSubview(sidebarGemView)

        let brandTextStack = NSStackView()
        brandTextStack.orientation = .vertical
        brandTextStack.alignment = .leading
        brandTextStack.spacing = 1

        appTitleLabel = NSTextField(labelWithString: "Clip Dump")
        appTitleLabel.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        brandTextStack.addArrangedSubview(appTitleLabel)

        let statusRow = NSStackView()
        statusRow.orientation = .horizontal
        statusRow.spacing = 5
        statusRow.alignment = .centerY

        statusDot = NSView()
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        statusDot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        statusRow.addArrangedSubview(statusDot)

        statusTextLabel = NSTextField(labelWithString: "Listening")
        statusTextLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        statusTextLabel.textColor = .secondaryLabelColor
        statusRow.addArrangedSubview(statusTextLabel)

        brandTextStack.addArrangedSubview(statusRow)
        brandRow.addArrangedSubview(brandTextStack)

        // Navigation Column
        let navCol = NSStackView()
        navCol.translatesAutoresizingMaskIntoConstraints = false
        navCol.orientation = .vertical
        navCol.alignment = .leading
        navCol.spacing = 4

        let topNavSpecs: [(NavTab, String, String)] = [
            (.dashboard, L10n.t("Dashboard", "Tableau de bord"), "square.grid.2x2.fill"),
            (.projects, L10n.t("Projects", "Projets"), "folder.fill"),
            (.activity, L10n.t("Activity", "Activité"), "clock.fill"),
            (.git, "Git", "arrow.triangle.branch"),
            (.skills, L10n.t("Skills", "Compétences"), "sparkles"),
            (.actions, L10n.t("Actions", "Actions"), "square.grid.3x3.topleft.filled")
        ]
        for (tab, title, symbol) in topNavSpecs {
            let btn = SidebarNavButton(title: title, symbol: symbol)
            btn.onSelect = { [weak self] in
                self?.switchTab(tab)
            }
            navCol.addArrangedSubview(btn)
            btn.widthAnchor.constraint(equalTo: navCol.widthAnchor).isActive = true
            navButtons[tab] = btn
        }

        let bottomDivider = NSBox()
        bottomDivider.boxType = .separator
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false

        let bottomNavCol = NSStackView()
        bottomNavCol.translatesAutoresizingMaskIntoConstraints = false
        bottomNavCol.orientation = .vertical
        bottomNavCol.alignment = .leading
        bottomNavCol.spacing = 4

        let bottomNavSpecs: [(NavTab, String, String)] = [
            (.permissions, L10n.t("Security", "Sécurité"), "lock.shield.fill"),
            (.settings, L10n.t("Settings", "Réglages"), "gearshape.fill")
        ]
        for (tab, title, symbol) in bottomNavSpecs {
            let btn = SidebarNavButton(title: title, symbol: symbol)
            btn.onSelect = { [weak self] in
                self?.switchTab(tab)
            }
            bottomNavCol.addArrangedSubview(btn)
            btn.widthAnchor.constraint(equalTo: bottomNavCol.widthAnchor).isActive = true
            navButtons[tab] = btn
        }

        brandClick.addSubview(brandRow)
        NSLayoutConstraint.activate([
            brandRow.topAnchor.constraint(equalTo: brandClick.topAnchor),
            brandRow.leadingAnchor.constraint(equalTo: brandClick.leadingAnchor),
            brandRow.trailingAnchor.constraint(equalTo: brandClick.trailingAnchor),
            brandRow.bottomAnchor.constraint(equalTo: brandClick.bottomAnchor)
        ])

        sidebarGlass.addSubview(brandClick)
        sidebarGlass.addSubview(navCol)
        sidebarGlass.addSubview(bottomDivider)
        sidebarGlass.addSubview(bottomNavCol)

        NSLayoutConstraint.activate([
            brandClick.topAnchor.constraint(equalTo: sidebarGlass.topAnchor, constant: 44),
            brandClick.leadingAnchor.constraint(equalTo: sidebarGlass.leadingAnchor, constant: 10),
            brandClick.trailingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor, constant: -10),

            navCol.topAnchor.constraint(equalTo: brandClick.bottomAnchor, constant: 16),
            navCol.leadingAnchor.constraint(equalTo: sidebarGlass.leadingAnchor, constant: 12),
            navCol.trailingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor, constant: -12),

            bottomDivider.leadingAnchor.constraint(equalTo: sidebarGlass.leadingAnchor, constant: 14),
            bottomDivider.trailingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor, constant: -14),
            bottomDivider.bottomAnchor.constraint(equalTo: bottomNavCol.topAnchor, constant: -8),
            bottomDivider.topAnchor.constraint(greaterThanOrEqualTo: navCol.bottomAnchor, constant: 12),

            bottomNavCol.leadingAnchor.constraint(equalTo: sidebarGlass.leadingAnchor, constant: 12),
            bottomNavCol.trailingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor, constant: -12),
            bottomNavCol.bottomAnchor.constraint(equalTo: sidebarGlass.bottomAnchor, constant: -14)
        ])

        // 2. Vertical Divider
        let vDivider = NSBox()
        vDivider.boxType = .separator
        vDivider.translatesAutoresizingMaskIntoConstraints = false

        // 3. Main Content Host (Crisp Native Window Surface)
        contentHost = NSView()
        contentHost.translatesAutoresizingMaskIntoConstraints = false
        contentHost.wantsLayer = true
        applyContentHostBackground()

        setupDashboardView()
        setupProjectsView()
        setupActivityView()
        setupGitView()
        setupSkillsView()
        setupActionsView()
        setupSourcesView()
        setupPermissionsView()
        setupSettingsView()
        setupAboutView()

        sidebarDivider = vDivider

        sidebarToggleBtn = SidebarToggleButton(frame: .zero)
        sidebarToggleBtn.translatesAutoresizingMaskIntoConstraints = false
        sidebarToggleBtn.toolTip = L10n.t("Hide Sidebar", "Masquer la barre latérale")
        sidebarToggleBtn.onToggle = { [weak self] in
            self?.toggleSidebar()
        }

        rootView.addSubview(sidebarGlass)
        rootView.addSubview(vDivider)
        rootView.addSubview(contentHost)
        rootView.addSubview(sidebarToggleBtn)

        sidebarWidthConstraint = sidebarGlass.widthAnchor.constraint(equalToConstant: 204)
        contentHostTopConstraint = contentHost.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 0)

        w.contentView = rootView
        var toggleLeading: CGFloat = 80
        var toggleTop: CGFloat = 8
        if let zoomBtn = w.standardWindowButton(.zoomButton) {
            let rectInRoot = zoomBtn.convert(zoomBtn.bounds, to: rootView)
            if rectInRoot.maxX > 40 {
                toggleLeading = rectInRoot.maxX + 10
                // rootView is non-flipped (origin bottom-left), compute distance from top edge
                toggleTop = max(4, (rootView.bounds.height - rectInRoot.midY) - 12)
            }
        }

        NSLayoutConstraint.activate([
            sidebarGlass.topAnchor.constraint(equalTo: rootView.topAnchor),
            sidebarGlass.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            sidebarGlass.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            sidebarWidthConstraint,

            vDivider.topAnchor.constraint(equalTo: rootView.topAnchor),
            vDivider.leadingAnchor.constraint(equalTo: sidebarGlass.trailingAnchor),
            vDivider.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            vDivider.widthAnchor.constraint(equalToConstant: 1),

            contentHostTopConstraint,
            contentHost.leadingAnchor.constraint(equalTo: vDivider.trailingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            contentHost.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            sidebarToggleBtn.topAnchor.constraint(equalTo: rootView.topAnchor, constant: toggleTop),
            sidebarToggleBtn.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: toggleLeading)
        ])

        self.window = w
        w.delegate = self
        if !w.setFrameAutosaveName("ClipDumpMainWindow") {
            w.center()
        }
        switchTab(.dashboard)
    }

    func toggleSidebar() {
        isSidebarCollapsed.toggle()
        let target: CGFloat = isSidebarCollapsed ? 0 : (window.frame.width < 700 ? 168 : 204)
        let targetTop: CGFloat = isSidebarCollapsed ? 28 : 0
        sidebarGlass.isHidden = isSidebarCollapsed
        sidebarDivider.isHidden = isSidebarCollapsed
        sidebarToggleBtn.setCollapsed(isSidebarCollapsed)
        sidebarToggleBtn.toolTip = isSidebarCollapsed
            ? L10n.t("Show Sidebar", "Afficher la barre latérale")
            : L10n.t("Hide Sidebar", "Masquer la barre latérale")
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            sidebarWidthConstraint.animator().constant = target
            contentHostTopConstraint.animator().constant = targetTop
        }
    }

    func setupAboutView() {
        aboutPageController = AboutPageController(menuController: controller)
        embedInContentHost(aboutPageController.view)
    }

    func embedInContentHost(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isHidden = true
        contentHost.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: contentHost.topAnchor, constant: 14),
            view.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)
        ])
    }

    func applyContentHostBackground() {
        if isLightThemeActive() {
            contentHost?.layer?.backgroundColor = NSColor(srgbRed: 0.955, green: 0.965, blue: 0.982, alpha: 1.0).cgColor
        } else {
            contentHost?.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    func setupDashboardView() {
        dashboardPageController = DashboardPageController(menuController: controller)
        dashboardPageController.onOpenActivity = { [weak self] in
            self?.switchTab(.activity)
        }
        dashboardPageController.onOpenProjects = { [weak self] in
            self?.switchTab(.projects)
        }
        embedInContentHost(dashboardPageController.view)
    }

    func setupProjectsView() {
        let pane = makeScrollableStackPane()
        projectsScroll = pane.scroll
        projectsStack = pane.stack
        embedInContentHost(projectsScroll)
    }

    func setupActivityView() {
        activityRootView = NSView()

        let headerRow = NSStackView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.setContentHuggingPriority(.required, for: .vertical)
        headerRow.setContentCompressionResistancePriority(.required, for: .vertical)

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 4

        activityTitleLabel = NSTextField(labelWithString: L10n.t("Recent Activity", "Activité récente"))
        activityTitleLabel.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        activitySubLabel = NSTextField(labelWithString: L10n.t(
            "Files saved, shared with AI, and recent actions.",
            "Fichiers enregistrés, partagés avec l'IA et actions récentes."
        ))
        activitySubLabel.font = NSFont.systemFont(ofSize: 13)
        activitySubLabel.textColor = .secondaryLabelColor
        titleStack.addArrangedSubview(activityTitleLabel)
        titleStack.addArrangedSubview(activitySubLabel)
        headerRow.addArrangedSubview(titleStack)

        let hSpacer = NSView()
        hSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(hSpacer)

        activityClearBtn = makeActionButton(L10n.t("Clear", "Effacer"), symbol: "trash", controlSize: .small) {
            EventHistoryStore.shared.clear()
        }
        headerRow.addArrangedSubview(activityClearBtn)

        let filterBar = NSStackView()
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.orientation = .horizontal
        filterBar.spacing = 10
        filterBar.alignment = .centerY
        filterBar.setContentHuggingPriority(.required, for: .vertical)
        filterBar.setContentCompressionResistancePriority(.required, for: .vertical)

        activityScopeSegmented = NSSegmentedControl(
            labels: [
                L10n.t("Actions", "Actions"),
                L10n.t("Updated", "Enregistrés"),
                L10n.t("Shared", "Partagés"),
                L10n.t("Issues", "Problèmes"),
                L10n.t("All", "Tout")
            ],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onActivityFilterChanged)
        )
        activityScopeSegmented.controlSize = .small
        activityScopeSegmented.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        activityScopeSegmented.selectedSegment = 0
        filterBar.addArrangedSubview(activityScopeSegmented)

        activityProjectPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        activityProjectPopup.controlSize = .small
        activityProjectPopup.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        activityProjectPopup.target = self
        activityProjectPopup.action = #selector(onActivityFilterChanged)
        filterBar.addArrangedSubview(activityProjectPopup)

        activitySearchField = NSSearchField()
        activitySearchField.controlSize = .small
        activitySearchField.placeholderString = L10n.t("Search…", "Rechercher…")
        activitySearchField.delegate = self
        activitySearchField.setContentHuggingPriority(.init(1), for: .horizontal)
        activitySearchField.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        filterBar.addArrangedSubview(activitySearchField)

        let pane = makeScrollableStackPane()
        activityScroll = pane.scroll
        activityScroll.translatesAutoresizingMaskIntoConstraints = false
        activityStack = pane.stack
        activityStack.edgeInsets = NSEdgeInsets(top: 6, left: 28, bottom: 28, right: 28)
        activityStack.spacing = 10

        activityRootView.addSubview(headerRow)
        activityRootView.addSubview(filterBar)
        activityRootView.addSubview(activityScroll)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: activityRootView.topAnchor, constant: 18),
            headerRow.leadingAnchor.constraint(equalTo: activityRootView.leadingAnchor, constant: 28),
            headerRow.trailingAnchor.constraint(equalTo: activityRootView.trailingAnchor, constant: -28),

            filterBar.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 14),
            filterBar.leadingAnchor.constraint(equalTo: activityRootView.leadingAnchor, constant: 28),
            filterBar.trailingAnchor.constraint(equalTo: activityRootView.trailingAnchor, constant: -28),

            activityScroll.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 12),
            activityScroll.leadingAnchor.constraint(equalTo: activityRootView.leadingAnchor),
            activityScroll.trailingAnchor.constraint(equalTo: activityRootView.trailingAnchor),
            activityScroll.bottomAnchor.constraint(equalTo: activityRootView.bottomAnchor)
        ])

        embedInContentHost(activityRootView)
    }

    func setupGitView() {
        gitPageController = GitGraphPageController(menuController: controller)
        embedInContentHost(gitPageController.view)
    }

    func setupSkillsView() {
        skillsPageController = SkillsPageController(menuController: controller)
        embedInContentHost(skillsPageController.view)
    }

    func setupActionsView() {
        actionsPageController = ActionsPageController(menuController: controller)
        embedInContentHost(actionsPageController.view)
    }

    func setupSourcesView() {
        let pane = makeScrollableStackPane()
        sourcesScroll = pane.scroll
        sourcesStack = pane.stack
        embedInContentHost(sourcesScroll)
    }

    func setupPermissionsView() {
        let pane = makeScrollableStackPane()
        permissionsScroll = pane.scroll
        permissionsStack = pane.stack
        embedInContentHost(permissionsScroll)
    }

    func setupSettingsView() {
        let pane = makeScrollableStackPane()
        settingsScroll = pane.scroll
        settingsStack = pane.stack
        embedInContentHost(settingsScroll)
    }

    func switchTab(_ rawTab: NavTab) {
        let tab: NavTab
        if rawTab == .sources {
            securitySegmentIndex = 1
            dirtyTabs.insert(.permissions)
            tab = .permissions
        } else {
            tab = rawTab
        }
        activeTab = tab
        for (t, btn) in navButtons {
            btn.isSelected = (t == tab)
        }
        dashboardPageController.view.isHidden = (tab != .dashboard)
        projectsScroll.isHidden = (tab != .projects)
        activityRootView.isHidden = (tab != .activity)
        gitPageController.view.isHidden = (tab != .git)
        skillsPageController.view.isHidden = (tab != .skills)
        actionsPageController.view.isHidden = (tab != .actions)
        sourcesScroll.isHidden = true
        permissionsScroll.isHidden = (tab != .permissions)
        settingsScroll.isHidden = (tab != .settings)
        aboutPageController.view.isHidden = (tab != .about)

        pendingTabRefreshWork?.cancel()
        prewarmWork?.cancel()
        if dirtyTabs.contains(tab) {
            let targetTab = tab
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.activeTab == targetTab, self.dirtyTabs.contains(targetTab) else { return }
                self.refreshCurrentTab()
                if !self.dirtyTabs.isEmpty {
                    self.schedulePrewarm(delay: 0.35)
                }
            }
            pendingTabRefreshWork = work
            DispatchQueue.main.async(execute: work)
        } else if !dirtyTabs.isEmpty {
            schedulePrewarm(delay: 0.35)
        }
    }

    func show(tab: NavTab? = nil) {
        if let t = tab {
            switchTab(t)
        } else if dirtyTabs.contains(activeTab) {
            refreshCurrentTab()
        } else {
            syncSidebarHeader()
        }
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // Auto-refresh live macOS privacy status when switching back from System Settings
        if activeTab == .permissions {
            reloadPermissionsView()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if CommandLine.arguments.contains("--cli") || !Bundle.main.bundlePath.hasSuffix(".app") {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func windowDidResize(_ notification: Notification) {
        guard let w = window, let swc = sidebarWidthConstraint else { return }
        if !isSidebarCollapsed {
            let desired: CGFloat = w.frame.width < 700 ? 168 : 204
            if abs(swc.constant - desired) > 1 {
                swc.constant = desired
            }
        }
        if activeTab == .projects,
           let host = contentHost,
           CommandSettingsStore.shared.settings.projectsGalleryMode {
            let shouldBeTwoCol = host.bounds.width >= 520
            if shouldBeTwoCol != lastProjectsTwoColState {
                reloadProjectsView()
            }
        }
        if activeTab == .actions {
            actionsPageController?.handleResizeIfNeeded()
        }
    }

    private func schedulePrewarm(delay: TimeInterval = 0.06) {
        prewarmWork?.cancel()
        guard !dirtyTabs.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.prewarmNextDirtyTab()
        }
        prewarmWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func prewarmNextDirtyTab() {
        guard let next = prewarmPriority.first(where: { dirtyTabs.contains($0) }) else { return }
        refreshTab(next)
        if !dirtyTabs.isEmpty {
            let gap = (window?.isVisible == true) ? 0.10 : 0.03
            schedulePrewarm(delay: gap)
        }
    }

    private func refreshTab(_ tab: NavTab) {
        dirtyTabs.remove(tab)
        switch tab {
        case .dashboard:   dashboardPageController?.reload()
        case .projects:    reloadProjectsView()
        case .activity:
            reloadActivityProjectFilter()
            applyActivityFilter()
        case .git:         gitPageController?.reload()
        case .skills:      skillsPageController?.reload()
        case .actions:     actionsPageController?.reload()
        case .sources:     reloadPermissionsView()
        case .permissions: reloadPermissionsView()
        case .settings:    reloadSettingsView()
        case .about:       aboutPageController?.reload()
        }
    }

    func invalidateTabs(_ tabs: Set<NavTab>) {
        var normalized = tabs
        if normalized.contains(.sources) {
            normalized.insert(.permissions)
        }
        dirtyTabs.formUnion(normalized)
        syncSidebarHeader()
        if window.isVisible && normalized.contains(activeTab) {
            refreshCurrentTab()
        }
        if !dirtyTabs.isEmpty {
            schedulePrewarm(delay: (window?.isVisible == true) ? 0.14 : 0.04)
        }
    }

    func refreshAll() {
        reloadLocalizedChrome()
        invalidateTabs([.dashboard, .projects, .activity, .git, .skills, .actions, .permissions, .settings, .about])
    }

    func refreshCurrentTab() {
        syncSidebarHeader()
        refreshTab(activeTab)
    }

    func reloadLocalizedChrome() {
        navButtons[.dashboard]?.setTitle(L10n.t("Dashboard", "Tableau de bord"))
        navButtons[.projects]?.setTitle(L10n.t("Projects", "Projets"))
        navButtons[.activity]?.setTitle(L10n.t("Activity", "Activité"))
        navButtons[.skills]?.setTitle(L10n.t("Skills", "Compétences"))
        navButtons[.actions]?.setTitle(L10n.t("Actions", "Actions"))
        navButtons[.permissions]?.setTitle(L10n.t("Security", "Sécurité"))
        navButtons[.settings]?.setTitle(L10n.t("Settings", "Réglages"))
        activityTitleLabel?.stringValue = L10n.t("Recent Activity", "Activité récente")
        activitySubLabel?.stringValue = L10n.t(
            "Files saved, shared with AI, and recent actions.",
            "Fichiers enregistrés, partagés avec l'IA et actions récentes."
        )
        activityClearBtn?.title = L10n.t("Clear", "Effacer")
        activitySearchField?.placeholderString = L10n.t("Search…", "Rechercher…")
        activityScopeSegmented?.setLabel(L10n.t("Actions", "Actions"), forSegment: 0)
        activityScopeSegmented?.setLabel(L10n.t("Updated", "Enregistrés"), forSegment: 1)
        activityScopeSegmented?.setLabel(L10n.t("Shared", "Partagés"), forSegment: 2)
        activityScopeSegmented?.setLabel(L10n.t("Issues", "Problèmes"), forSegment: 3)
        activityScopeSegmented?.setLabel(L10n.t("All", "Tout"), forSegment: 4)
            navButtons[.about]?.setTitle(L10n.t("About", "À propos"))
    }

    func syncSidebarHeader() {
        guard let ctrl = controller else { return }
        let state = ctrl.currentState
        let color = colorForState(state)
        let fadeDuration: TimeInterval = (state == .normal || state == .paused) ? 0.45 : 0.26
        if state == .running {
            if let dotLayer = statusDot.layer {
                startLayerThinkingPulse(dotLayer)
            }
            sidebarGemView.setThinkingPulse(canvasEdge: 24)
        } else {
            if let dotLayer = statusDot.layer {
                animateLayerBackground(dotLayer, to: color, duration: fadeDuration)
            }
            let gemEntry = TrayIconCache.shared.entry(for: state, canvasEdge: 24)
            sidebarGemView.setIcon(gemEntry.image, cacheKey: gemEntry.key, animated: true, duration: fadeDuration)
        }

        switch state {
        case .normal:  statusTextLabel.stringValue = L10n.t("Listening", "Écoute active")
        case .paused:  statusTextLabel.stringValue = L10n.t("Paused", "En pause")
        case .running: statusTextLabel.stringValue = L10n.t("Running…", "Exécution…")
        case .success: statusTextLabel.stringValue = L10n.t("Updated", "Enregistré")
        case .copied:  statusTextLabel.stringValue = L10n.t("Copied for AI", "Copié pour l'IA")
        case .error:   statusTextLabel.stringValue = L10n.t("Action Failed", "À vérifier")
        case .ignored: statusTextLabel.stringValue = L10n.t("Ignored Copy", "Copie ignorée")
        }

        if let rootPath = controller?.root?.path, let plan = PlanStore.shared.activePlan(for: rootPath), !plan.tasks.isEmpty {
            let remaining = plan.tasks.count - plan.doneCount
            navButtons[.dashboard]?.setBadge(remaining > 0 ? "\(remaining)" : "✓")
        } else {
            navButtons[.dashboard]?.setBadge(nil)
        }
        let wsCount = WorkspaceStore.shared.workspaces.count
        navButtons[.projects]?.setBadge(wsCount > 0 ? "\(wsCount)" : nil)
        let activeSkillCount = SkillStore.shared.activeSkills.count
        navButtons[.skills]?.setBadge(activeSkillCount > 0 ? "\(activeSkillCount)" : nil)
        navButtons[.actions]?.setBadge("\(ActionRegistry.all.count)")
    }

    // MARK: Actions & Notifications

    @objc func onEventsChanged() {
        invalidateTabs([.dashboard, .activity])
    }

    @objc func onDashboardDataChanged() {
        syncSidebarHeader()
        invalidateTabs([.dashboard])
    }

    @objc func onWorkspacesChanged() {
        settingsTargetWorkspaceId = WorkspaceStore.shared.activeWorkspaceId
        invalidateTabs([.dashboard, .projects, .activity, .git, .sources, .settings])
    }

    @objc func onStateChanged(_ note: Notification) {
        syncSidebarHeader()
        if let state = controller?.blobState {
            dashboardPageController?.updateState(state)
        }
    }

    @objc func onSettingsChanged() {
        clearSymbolCache()
        applyAppTheme()
        applyContentHostBackground()
        reloadLocalizedChrome()
        invalidateTabs([.dashboard, .projects, .activity, .git, .skills, .actions, .permissions, .settings])
        controller?.rebuildMenu()
        controller?.setupMainMenu()
    }

    @objc func onSkillsChanged() {
        invalidateTabs([.dashboard, .skills])
    }

    @objc func onProjectsLayoutChanged(_ sender: NSSegmentedControl) {
        let gallery = (sender.selectedSegment == 0)
        CommandSettingsStore.shared.update(notify: false) { $0.projectsGalleryMode = gallery }
        DispatchQueue.main.async { [weak self] in
            self?.invalidateTabs([.projects])
        }
    }



    @objc func onActivityFilterChanged() {
        applyActivityFilter()
    }

    @objc func onSettingsActionColorPopup(_ sender: NSPopUpButton) {
        let choices = ActionColorChoice.allCases
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < choices.count else { return }
        CommandSettingsStore.shared.update { $0.actionColor = choices[idx] }
        TrayIconCache.shared.clear()
        controller?.rebuildMenu()
        controller?.syncStateAppearance()
    }

    @objc func onSettingsThemePopup(_ sender: NSPopUpButton) {
        let choices: [AppTheme] = [.light, .dark, .system]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < choices.count else { return }
        CommandSettingsStore.shared.update { $0.theme = choices[idx] }
    }

    @objc func onSettingsLanguagePopup(_ sender: NSPopUpButton) {
        let choices: [AppLanguage] = [.auto, .english, .french]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < choices.count else { return }
        CommandSettingsStore.shared.update { $0.language = choices[idx] }
    }

    func choosePlansDirectory(for ws: ProjectWorkspace) {
        let panel = NSOpenPanel()
        panel.title = L10n.t("Select Plans Folder for \(ws.name)", "Choisir le dossier des Plans pour \(ws.name)")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = ws.url

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let pickedURL = panel.url {
            let pickedStd = pickedURL.standardizedFileURL.path
            let wsStd = ws.url.standardizedFileURL.path
            let settingValue: String
            if pickedStd.hasPrefix(wsStd + "/") {
                settingValue = String(pickedStd.dropFirst(wsStd.count + 1))
            } else {
                settingValue = abbreviateHomePath(pickedStd)
            }
            migratePlansDirectory(for: ws, to: settingValue)
        }
    }

    func migratePlansDirectory(for ws: ProjectWorkspace, to newSetting: String) {
        let res = PlanStore.shared.migratePlansDirectory(for: ws.id, to: newSetting)
        if !res.ok {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.t("Couldn't Move Plans", "Impossible de déplacer les plans")
            alert.informativeText = res.error ?? L10n.t("Unknown error.", "Erreur inconnue.")
            alert.runModal()
            return
        }
        if ws.id == WorkspaceStore.shared.activeWorkspaceId {
            controller?.indexer?.reindexAsync()
        }
        invalidateTabs([.dashboard, .settings])
    }

    @objc func onSettingsTargetWorkspaceChanged(_ sender: NSPopUpButton) {
        guard let id = sender.selectedItem?.representedObject as? String else { return }
        settingsTargetWorkspaceId = id
        invalidateTabs([.settings])
    }

    @objc func onSettingsGitCheckpointPopup(_ sender: NSPopUpButton) {
        let modes: [GitCheckpointMode] = [.turn, .manual, .off]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < modes.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.gitCheckpointMode = modes[idx] }
    }

    @objc func onSettingsSecurityPopup(_ sender: NSPopUpButton) {
        let modes: [CommandSecurityMode] = [.prompt, .allowlist, .auto]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < modes.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.commandSecurityMode = modes[idx] }
    }

    @objc func onSettingsCopyPopup(_ sender: NSPopUpButton) {
        let modes: [CommandCopyMode] = [.standalone, .explicit, .always]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < modes.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.commandCopyMode = modes[idx] }
    }

    @objc func onSettingsTerminalPopup(_ sender: NSPopUpButton) {
        let choices: [TerminalAppChoice] = [.auto, .terminal, .ghostty, .iterm, .warp]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < choices.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.terminalApp = choices[idx] }
    }

    @objc func onSettingsTimeoutPopup(_ sender: NSPopUpButton) {
        let timeouts: [Double] = [15, 30, 60, 120, 300]
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < timeouts.count, let tid = settingsTargetWorkspaceId else { return }
        WorkspaceStore.shared.updateSettings(for: tid) { $0.commandTimeoutSeconds = timeouts[idx] }
    }

    func controlTextDidChange(_ obj: Notification) {
        if activeTab == .activity {
            activitySearchWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.applyActivityFilter()
            }
            activitySearchWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

}
