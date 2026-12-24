import Foundation

func sanitizeDocsFolder(_ raw: String) -> String {
    var clean = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ \t\n\"'"))
    if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
    let parts = clean.components(separatedBy: "/").filter { !$0.isEmpty }
    guard !parts.isEmpty,
          !parts.contains(".."),
          !parts.contains("."),
          !parts.contains(where: { excludedParts.contains($0) }) else {
        return "docs"
    }
    return parts.joined(separator: "/")
}

func sanitizePlansFolderSetting(_ raw: String) -> String {
    var clean = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
    if clean.isEmpty { return "" }
    if clean == "~" || clean == "/" { return "" }

    if clean.hasPrefix("~/") || clean.hasPrefix("/") {
        let expanded = (clean as NSString).expandingTildeInPath
        let std = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL.path
        if std == "/" || std.components(separatedBy: "/").contains("..") {
            return ""
        }
        return abbreviateHomePath(std)
    }

    if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
    clean = clean.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
    let parts = clean.components(separatedBy: "/").filter { !$0.isEmpty }
    guard !parts.isEmpty,
          !parts.contains(".."),
          !parts.contains("."),
          !parts.contains(where: { excludedParts.contains($0) }) else {
        return ""
    }
    return parts.joined(separator: "/")
}

enum GitCheckpointMode: String, Codable, CaseIterable {
    case turn = "turn"
    case manual = "manual"
    case off = "off"

    var displayTitle: String {
        switch self {
        case .turn:   return L10n.t("Automatic per AI Turn", "Automatique par réponse IA")
        case .manual: return L10n.t("Manual / On Command", "Manuel / Sur commande")
        case .off:    return L10n.t("Disabled", "Désactivé")
        }
    }
}

struct ProjectSettings: Codable, Equatable {
    var docsFolderName: String
    var plansFolderPath: String
    var commandSecurityMode: CommandSecurityMode
    var allowedCommandPrefixes: [String]
    var commandCopyMode: CommandCopyMode
    var terminalApp: TerminalAppChoice
    var commandTimeoutSeconds: Double
    var gitCheckpointMode: GitCheckpointMode

    static func fromGlobalDefaults(_ g: AppSettings) -> ProjectSettings {
        return ProjectSettings(
            docsFolderName: "docs",
            plansFolderPath: "",
            commandSecurityMode: g.commandSecurityMode,
            allowedCommandPrefixes: g.allowedCommandPrefixes,
            commandCopyMode: g.commandCopyMode,
            terminalApp: g.terminalApp,
            commandTimeoutSeconds: g.commandTimeoutSeconds,
            gitCheckpointMode: g.gitCheckpointMode
        )
    }

    init(
        docsFolderName: String,
        plansFolderPath: String = "",
        commandSecurityMode: CommandSecurityMode,
        allowedCommandPrefixes: [String],
        commandCopyMode: CommandCopyMode,
        terminalApp: TerminalAppChoice,
        commandTimeoutSeconds: Double,
        gitCheckpointMode: GitCheckpointMode = .turn
    ) {
        self.docsFolderName = sanitizeDocsFolder(docsFolderName)
        self.plansFolderPath = sanitizePlansFolderSetting(plansFolderPath)
        self.commandSecurityMode = commandSecurityMode
        self.allowedCommandPrefixes = allowedCommandPrefixes
        self.commandCopyMode = commandCopyMode
        self.terminalApp = terminalApp
        self.commandTimeoutSeconds = commandTimeoutSeconds
        self.gitCheckpointMode = gitCheckpointMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let g = AppSettings.defaultSettings
        self.docsFolderName = sanitizeDocsFolder(try c.decodeIfPresent(String.self, forKey: .docsFolderName) ?? "docs")
        self.plansFolderPath = sanitizePlansFolderSetting(try c.decodeIfPresent(String.self, forKey: .plansFolderPath) ?? "")
        self.commandSecurityMode = try c.decodeIfPresent(CommandSecurityMode.self, forKey: .commandSecurityMode) ?? g.commandSecurityMode
        self.allowedCommandPrefixes = try c.decodeIfPresent([String].self, forKey: .allowedCommandPrefixes) ?? g.allowedCommandPrefixes
        self.commandCopyMode = try c.decodeIfPresent(CommandCopyMode.self, forKey: .commandCopyMode) ?? g.commandCopyMode
        self.terminalApp = try c.decodeIfPresent(TerminalAppChoice.self, forKey: .terminalApp) ?? g.terminalApp
        self.commandTimeoutSeconds = try c.decodeIfPresent(Double.self, forKey: .commandTimeoutSeconds) ?? g.commandTimeoutSeconds
        self.gitCheckpointMode = try c.decodeIfPresent(GitCheckpointMode.self, forKey: .gitCheckpointMode) ?? g.gitCheckpointMode
    }
}

struct ProjectWorkspace: Codable, Equatable {
    let id: String
    var name: String
    var path: String
    var dryRun: Bool
    var lastActiveAt: Date
    var settings: ProjectSettings

    var url: URL { URL(fileURLWithPath: path).standardizedFileURL }

    init(id: String, name: String, path: String, dryRun: Bool, lastActiveAt: Date, settings: ProjectSettings) {
        self.id = id
        self.name = name
        self.path = path
        self.dryRun = dryRun
        self.lastActiveAt = lastActiveAt
        self.settings = settings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.path = try c.decode(String.self, forKey: .path)
        self.dryRun = try c.decodeIfPresent(Bool.self, forKey: .dryRun) ?? false
        self.lastActiveAt = try c.decodeIfPresent(Date.self, forKey: .lastActiveAt) ?? Date()
        let fallback = ProjectSettings.fromGlobalDefaults(CommandSettingsStore.shared.settings)
        self.settings = try c.decodeIfPresent(ProjectSettings.self, forKey: .settings) ?? fallback
    }
}

final class WorkspaceStore {
    static let shared = WorkspaceStore()

    private let fileURL: URL
    private(set) var workspaces: [ProjectWorkspace] = []
    private(set) var activeWorkspaceId: String?

    private struct DiskPayload: Codable {
        var activeWorkspaceId: String?
        var workspaces: [ProjectWorkspace]
    }

    init() {
        self.fileURL = appSupportDirectory().appendingPathComponent("workspaces.json")
        load()
    }

    var activeWorkspace: ProjectWorkspace? {
        if let id = activeWorkspaceId, let found = workspaces.first(where: { $0.id == id }) {
            return found
        }
        return workspaces.first
    }

    func effectiveSettings(for root: URL) -> ProjectSettings {
        let stdPath = root.standardizedFileURL.path
        if let ws = workspaces.first(where: { $0.path == stdPath }) {
            return ws.settings
        }
        return ProjectSettings.fromGlobalDefaults(CommandSettingsStore.shared.settings)
    }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            workspaces = []
            activeWorkspaceId = nil
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let payload = try? decoder.decode(DiskPayload.self, from: data) {
            workspaces = payload.workspaces.filter { FileManager.default.fileExists(atPath: $0.path) }
            activeWorkspaceId = payload.activeWorkspaceId
            if activeWorkspaceId == nil || !workspaces.contains(where: { $0.id == activeWorkspaceId }) {
                activeWorkspaceId = workspaces.first?.id
            }
        }
    }

    func save() {
        let payload = DiskPayload(activeWorkspaceId: activeWorkspaceId, workspaces: workspaces)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(payload) {
            try? data.write(to: fileURL)
        }
    }

    @discardableResult
    func registerOrSelect(url: URL, dryRun: Bool? = nil) -> ProjectWorkspace {
        let stdPath = url.standardizedFileURL.path
        if let idx = workspaces.firstIndex(where: { $0.path == stdPath }) {
            workspaces[idx].lastActiveAt = Date()
            if let dry = dryRun { workspaces[idx].dryRun = dry }
            activeWorkspaceId = workspaces[idx].id
            save()
            return workspaces[idx]
        }

        let name = url.lastPathComponent.isEmpty ? stdPath : url.lastPathComponent
        let ws = ProjectWorkspace(
            id: UUID().uuidString,
            name: name,
            path: stdPath,
            dryRun: dryRun ?? false,
            lastActiveAt: Date(),
            settings: ProjectSettings.fromGlobalDefaults(CommandSettingsStore.shared.settings)
        )
        workspaces.insert(ws, at: 0)
        activeWorkspaceId = ws.id
        save()
        return ws
    }

    func select(id: String) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[idx].lastActiveAt = Date()
        activeWorkspaceId = id
        save()
    }

    func setDryRun(for id: String, _ dryRun: Bool) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[idx].dryRun = dryRun
        save()
    }

    func workspace(for projectPath: String) -> ProjectWorkspace? {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        return workspaces.first(where: { $0.path == stdPath })
    }

    func updateSettings(for id: String, notify: Bool = true, _ mutate: (inout ProjectSettings) -> Void) {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        mutate(&workspaces[idx].settings)
        workspaces[idx].settings.docsFolderName = sanitizeDocsFolder(workspaces[idx].settings.docsFolderName)
        workspaces[idx].settings.plansFolderPath = sanitizePlansFolderSetting(workspaces[idx].settings.plansFolderPath)
        save()
        if notify {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .routerSettingsDidChange, object: nil)
            }
        }
    }

    func addAllowedPrefix(_ prefix: String, for root: URL) {
        let clean = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let stdPath = root.standardizedFileURL.path
        if let ws = workspaces.first(where: { $0.path == stdPath }) {
            updateSettings(for: ws.id) { ps in
                if !ps.allowedCommandPrefixes.contains(clean) {
                    ps.allowedCommandPrefixes.append(clean)
                    ps.allowedCommandPrefixes.sort { $0.lowercased() < $1.lowercased() }
                }
            }
        } else {
            CommandSettingsStore.shared.addAllowedPrefix(clean)
        }
    }

    func removeAllowedPrefix(at index: Int, for id: String) {
        updateSettings(for: id) { ps in
            guard index >= 0 && index < ps.allowedCommandPrefixes.count else { return }
            ps.allowedCommandPrefixes.remove(at: index)
        }
    }

    func remove(id: String) {
        workspaces.removeAll { $0.id == id }
        if activeWorkspaceId == id {
            activeWorkspaceId = workspaces.first?.id
        }
        save()
    }
}
