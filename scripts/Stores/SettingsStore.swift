import Foundation

enum CommandSecurityMode: String, Codable {
    case prompt = "prompt"
    case allowlist = "allowlist"
    case auto = "auto"

    var displayTitle: String {
        switch self {
        case .prompt:    return L10n.t("Ask me every time (Safest)", "Toujours me demander (Recommandé)")
        case .allowlist: return L10n.t("Only allow my trusted list", "Uniquement ma liste autorisée")
        case .auto:      return L10n.t("Run automatically", "Exécuter automatiquement")
        }
    }
}

enum CommandCopyMode: String, Codable {
    case standalone = "standalone"
    case explicit = "explicit"
    case always = "always"

    var displayTitle: String {
        switch self {
        case .standalone: return L10n.t("Automatically when standalone", "Automatique si commande seule")
        case .explicit:   return L10n.t("Only when #copy is requested", "Seulement avec #copy / #copier")
        case .always:     return L10n.t("Always copy output", "Toujours copier le résultat")
        }
    }
}

enum TerminalAppChoice: String, Codable {
    case auto = "auto"
    case terminal = "Terminal"
    case ghostty = "Ghostty"
    case iterm = "iTerm"
    case warp = "Warp"

    var displayTitle: String {
        switch self {
        case .auto:     return L10n.t("Auto-Detect Running Terminal", "Détection automatique")
        case .terminal: return "Terminal.app"
        case .ghostty:  return "Ghostty"
        case .iterm:    return "iTerm2"
        case .warp:     return "Warp"
        }
    }
}

struct AppSettings: Codable {
    var theme: AppTheme
    var language: AppLanguage
    var actionColor: ActionColorChoice
    var soundEnabled: Bool
    var projectsGalleryMode: Bool
    var activitySideBySide: Bool
    var commandSecurityMode: CommandSecurityMode
    var allowedCommandPrefixes: [String]
    var commandCopyMode: CommandCopyMode
    var terminalApp: TerminalAppChoice
    var commandTimeoutSeconds: Double
    var gitCheckpointMode: GitCheckpointMode
    var aiPermissions: [String: AIPermissionMode]
    var batchConfirmEnabled: Bool
    var notifyOnAutoActions: Bool

    static func defaultAIPermissionsMap() -> [String: AIPermissionMode] {
        var map: [String: AIPermissionMode] = [:]
        for cat in AIPermissionCategory.allCases {
            map[cat.rawValue] = cat.defaultMode
        }
        return map
    }

    static let defaultSettings = AppSettings(
        theme: .light,
        language: .auto,
        actionColor: .cyan,
        soundEnabled: true,
        projectsGalleryMode: true,
        activitySideBySide: false,
        commandSecurityMode: .prompt,
        allowedCommandPrefixes: [],
        commandCopyMode: .standalone,
        terminalApp: .auto,
        commandTimeoutSeconds: 30.0,
        gitCheckpointMode: .turn,
        aiPermissions: defaultAIPermissionsMap(),
        batchConfirmEnabled: true,
        notifyOnAutoActions: true
    )

    init(
        theme: AppTheme = .light,
        language: AppLanguage,
        actionColor: ActionColorChoice = .cyan,
        soundEnabled: Bool,
        projectsGalleryMode: Bool,
        activitySideBySide: Bool,
        commandSecurityMode: CommandSecurityMode,
        allowedCommandPrefixes: [String],
        commandCopyMode: CommandCopyMode,
        terminalApp: TerminalAppChoice,
        commandTimeoutSeconds: Double,
        gitCheckpointMode: GitCheckpointMode = .turn,
        aiPermissions: [String: AIPermissionMode] = AppSettings.defaultAIPermissionsMap(),
        batchConfirmEnabled: Bool = true,
        notifyOnAutoActions: Bool = true
    ) {
        self.theme = theme
        self.language = language
        self.actionColor = actionColor
        self.soundEnabled = soundEnabled
        self.projectsGalleryMode = projectsGalleryMode
        self.activitySideBySide = activitySideBySide
        self.commandSecurityMode = commandSecurityMode
        self.allowedCommandPrefixes = allowedCommandPrefixes
        self.commandCopyMode = commandCopyMode
        self.terminalApp = terminalApp
        self.commandTimeoutSeconds = commandTimeoutSeconds
        self.gitCheckpointMode = gitCheckpointMode
        self.aiPermissions = aiPermissions
        self.batchConfirmEnabled = batchConfirmEnabled
        self.notifyOnAutoActions = notifyOnAutoActions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = AppSettings.defaultSettings
        self.theme = try c.decodeIfPresent(AppTheme.self, forKey: .theme) ?? def.theme
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? def.language
        self.actionColor = try c.decodeIfPresent(ActionColorChoice.self, forKey: .actionColor) ?? def.actionColor
        self.soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? def.soundEnabled
        self.projectsGalleryMode = try c.decodeIfPresent(Bool.self, forKey: .projectsGalleryMode) ?? def.projectsGalleryMode
        self.activitySideBySide = try c.decodeIfPresent(Bool.self, forKey: .activitySideBySide) ?? def.activitySideBySide
        self.commandSecurityMode = try c.decodeIfPresent(CommandSecurityMode.self, forKey: .commandSecurityMode) ?? def.commandSecurityMode
        self.allowedCommandPrefixes = try c.decodeIfPresent([String].self, forKey: .allowedCommandPrefixes) ?? def.allowedCommandPrefixes
        self.commandCopyMode = try c.decodeIfPresent(CommandCopyMode.self, forKey: .commandCopyMode) ?? def.commandCopyMode
        self.terminalApp = try c.decodeIfPresent(TerminalAppChoice.self, forKey: .terminalApp) ?? def.terminalApp
        self.commandTimeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .commandTimeoutSeconds) ?? def.commandTimeoutSeconds
        self.gitCheckpointMode = try c.decodeIfPresent(GitCheckpointMode.self, forKey: .gitCheckpointMode) ?? def.gitCheckpointMode
        self.aiPermissions = try c.decodeIfPresent([String: AIPermissionMode].self, forKey: .aiPermissions) ?? def.aiPermissions
        self.batchConfirmEnabled = try c.decodeIfPresent(Bool.self, forKey: .batchConfirmEnabled) ?? def.batchConfirmEnabled
        self.notifyOnAutoActions = try c.decodeIfPresent(Bool.self, forKey: .notifyOnAutoActions) ?? def.notifyOnAutoActions
    }
}

final class CommandSettingsStore {
    static let shared = CommandSettingsStore()

    private let fileURL: URL
    private let queue = DispatchQueue(label: "clipboard-router.settings")
    private(set) var settings: AppSettings = .defaultSettings

    init() {
        self.fileURL = appSupportDirectory().appendingPathComponent("settings.json")
        load()
    }

    func load() {
        queue.sync {
            guard FileManager.default.fileExists(atPath: fileURL.path),
                  let data = try? Data(contentsOf: fileURL),
                  let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
                settings = .defaultSettings
                return
            }
            settings = decoded
        }
    }

    func update(notify: Bool = true, _ mutate: (inout AppSettings) -> Void) {
        queue.sync {
            mutate(&settings)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(settings) {
                try? data.write(to: fileURL)
            }
        }
        if notify {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .routerSettingsDidChange, object: nil)
            }
        }
    }

    func addAllowedPrefix(_ prefix: String) {
        let clean = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        update { s in
            if !s.allowedCommandPrefixes.contains(clean) {
                s.allowedCommandPrefixes.append(clean)
                s.allowedCommandPrefixes.sort { $0.lowercased() < $1.lowercased() }
            }
        }
    }

    func removeAllowedPrefix(at index: Int) {
        update { s in
            guard index >= 0 && index < s.allowedCommandPrefixes.count else { return }
            s.allowedCommandPrefixes.remove(at: index)
        }
    }

    func permissionMode(for category: AIPermissionCategory) -> AIPermissionMode {
        return queue.sync {
            settings.aiPermissions[category.rawValue] ?? category.defaultMode
        }
    }

    func setPermissionMode(_ mode: AIPermissionMode, for category: AIPermissionCategory) {
        update { s in
            s.aiPermissions[category.rawValue] = mode
        }
    }

    func applyPermissionPreset(_ preset: String) {
        update { s in
            var map: [String: AIPermissionMode] = [:]
            for cat in AIPermissionCategory.allCases {
                switch preset {
                case "fluid":
                    map[cat.rawValue] = .notify
                case "strict":
                    map[cat.rawValue] = .ask
                default:
                    map[cat.rawValue] = cat.defaultMode
                }
            }
            s.aiPermissions = map
            if preset == "fluid" {
                s.notifyOnAutoActions = true
                s.batchConfirmEnabled = true
            }
        }
    }
}
