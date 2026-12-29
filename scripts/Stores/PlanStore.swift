import Foundation

struct PlanTask: Codable, Equatable {
    let id: String
    var title: String
    var done: Bool
    var note: String
    var assignedAI: String
    var updatedAt: Date
    var group: String
    var lineIndex: Int
    var indentLevel: Int
    var estimatedMinutes: Int

    init(id: String, title: String, done: Bool, note: String, assignedAI: String, updatedAt: Date, group: String = "", lineIndex: Int = -1, indentLevel: Int = 0, estimatedMinutes: Int = 0) {
        self.id = id
        self.title = title
        self.done = done
        self.note = note
        self.assignedAI = assignedAI
        self.updatedAt = updatedAt
        self.group = group
        self.lineIndex = lineIndex
        self.indentLevel = indentLevel
        self.estimatedMinutes = estimatedMinutes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decode(String.self, forKey: .title)
        self.done = try c.decode(Bool.self, forKey: .done)
        self.note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        self.assignedAI = try c.decodeIfPresent(String.self, forKey: .assignedAI) ?? ""
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.group = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        self.lineIndex = try c.decodeIfPresent(Int.self, forKey: .lineIndex) ?? -1
        self.indentLevel = try c.decodeIfPresent(Int.self, forKey: .indentLevel) ?? 0
        self.estimatedMinutes = try c.decodeIfPresent(Int.self, forKey: .estimatedMinutes) ?? 0
    }
}

struct ProjectPlan: Codable, Equatable {
    let id: String
    var projectPath: String
    var relPath: String
    var parentRelPath: String
    var title: String
    var goal: String
    var content: String
    var authorAI: String
    var createdAt: Date
    var updatedAt: Date
    var tasks: [PlanTask]
    var isArchived: Bool

    var doneCount: Int { tasks.filter { $0.done }.count }
    var remainingMinutes: Int {
        var total = 0
        for idx in tasks.indices {
            let t = tasks[idx]
            if t.done { continue }
            let sub = subtreeIndices(of: idx)
            if sub.isEmpty {
                total += max(0, t.estimatedMinutes)
            } else {
                let childHasDur = sub.contains { tasks[$0].estimatedMinutes > 0 }
                if !childHasDur {
                    total += max(0, t.estimatedMinutes)
                }
            }
        }
        return total
    }

    func subtreeIndices(of index: Int) -> [Int] {
        guard index >= 0 && index < tasks.count else { return [] }
        let baseIndent = tasks[index].indentLevel
        var result: [Int] = []
        var j = index + 1
        while j < tasks.count && tasks[j].indentLevel > baseIndent {
            result.append(j)
            j += 1
        }
        return result
    }

    func isLeafTask(at index: Int) -> Bool {
        return subtreeIndices(of: index).isEmpty
    }

    func directChildStats(of index: Int) -> (done: Int, total: Int) {
        let sub = subtreeIndices(of: index)
        guard !sub.isEmpty else { return (0, 0) }
        let targetIndent = tasks[sub[0]].indentLevel
        let direct = sub.filter { tasks[$0].indentLevel == targetIndent }
        return (direct.filter { tasks[$0].done }.count, direct.count)
    }

    func effectiveRemainingMinutes(at index: Int) -> Int {
        guard index >= 0 && index < tasks.count else { return 0 }
        let t = tasks[index]
        if t.done { return 0 }
        let sub = subtreeIndices(of: index)
        if sub.isEmpty { return max(0, t.estimatedMinutes) }
        let leafSum = sub.filter { isLeafTask(at: $0) && !tasks[$0].done }.reduce(0) { $0 + max(0, tasks[$1].estimatedMinutes) }
        return leafSum > 0 ? leafSum : max(0, t.estimatedMinutes)
    }

    init(
        id: String,
        projectPath: String,
        relPath: String = "",
        parentRelPath: String = "",
        title: String,
        goal: String,
        content: String,
        authorAI: String,
        createdAt: Date,
        updatedAt: Date,
        tasks: [PlanTask],
        isArchived: Bool
    ) {
        self.id = id
        self.projectPath = projectPath
        self.relPath = relPath
        self.parentRelPath = parentRelPath
        self.title = title
        self.goal = goal
        self.content = content
        self.authorAI = authorAI
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.tasks = tasks
        self.isArchived = isArchived
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.projectPath = try c.decode(String.self, forKey: .projectPath)
        self.relPath = try c.decodeIfPresent(String.self, forKey: .relPath) ?? ""
        self.parentRelPath = try c.decodeIfPresent(String.self, forKey: .parentRelPath) ?? ""
        self.title = try c.decode(String.self, forKey: .title)
        self.goal = try c.decodeIfPresent(String.self, forKey: .goal) ?? ""
        self.authorAI = try c.decodeIfPresent(String.self, forKey: .authorAI) ?? ""
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.tasks = try c.decodeIfPresent([PlanTask].self, forKey: .tasks) ?? []
        self.isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        if let rawContent = try c.decodeIfPresent(String.self, forKey: .content) {
            self.content = rawContent
        } else {
            var lines: [String] = []
            if !self.goal.isEmpty {
                lines.append(self.goal)
                lines.append("")
            }
            for t in self.tasks {
                let box = t.done ? "[x]" : "[ ]"
                let notePart = t.note.isEmpty ? "" : " - *\(t.note)*"
                lines.append("- \(box) \(t.title)\(notePart)")
            }
            self.content = lines.joined(separator: "\n")
        }
    }
}

final class PlanStore {
    static let shared = PlanStore()

    private struct LegacyDiskPayload: Codable {
        var selectedByProject: [String: String]
        var plans: [ProjectPlan]
    }

    private struct StatePayload: Codable {
        var selectedByProject: [String: String]
    }

    private let legacyFileURL: URL
    private let stateFileURL: URL
    private let defaultPlansRoot: URL
    private let queue = DispatchQueue(label: "clipboard-router.plans")
    private var _plans: [ProjectPlan] = []
    private var _selectedByProject: [String: String] = [:]
    private var _cachedDirByProject: [String: String] = [:]
    private var _cachedDirMtimeByProject: [String: Date] = [:]

    var allPlans: [ProjectPlan] {
        return queue.sync { _plans }
    }

    init() {
        let appDir = appSupportDirectory()
        self.legacyFileURL = appDir.appendingPathComponent("plans.json")
        self.stateFileURL = appDir.appendingPathComponent("plans-state.json")
        self.defaultPlansRoot = appDir.appendingPathComponent("plans", isDirectory: true)
        try? FileManager.default.createDirectory(at: defaultPlansRoot, withIntermediateDirectories: true)
        loadStateLocked()
        migrateLegacyJSONIfNeededLocked()
    }

    private func loadStateLocked() {
        guard FileManager.default.fileExists(atPath: stateFileURL.path),
              let data = try? Data(contentsOf: stateFileURL),
              let decoded = try? JSONDecoder().decode(StatePayload.self, from: data) else {
            _selectedByProject = [:]
            return
        }
        _selectedByProject = decoded.selectedByProject
    }

    private func saveStateLocked() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(StatePayload(selectedByProject: _selectedByProject)) {
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }

    private func notifyChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerPlansDidChange, object: nil)
        }
    }

    private func defaultDirectoryLocked(projectPath: String, workspaceId: String? = nil) -> URL {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let key: String
        if let wid = workspaceId, !wid.isEmpty {
            key = wid
        } else if let ws = WorkspaceStore.shared.workspace(for: stdPath) {
            key = ws.id
        } else {
            key = String(sha256Hex(stdPath).prefix(12))
        }
        return defaultPlansRoot.appendingPathComponent(key, isDirectory: true).standardizedFileURL
    }

    private func resolvePlansDirectoryLocked(projectPath: String, workspaceId: String? = nil, settingOverride: String? = nil) -> URL {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let rawSetting = settingOverride ?? WorkspaceStore.shared.effectiveSettings(for: URL(fileURLWithPath: stdPath)).plansFolderPath
        let clean = sanitizePlansFolderSetting(rawSetting)
        if clean.isEmpty {
            return defaultDirectoryLocked(projectPath: stdPath, workspaceId: workspaceId)
        }
        if clean.hasPrefix("~") || clean.hasPrefix("/") {
            let expanded = (clean as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        }
        return URL(fileURLWithPath: stdPath, isDirectory: true).appendingPathComponent(clean, isDirectory: true).standardizedFileURL
    }

    func plansDirectory(for projectPath: String) -> URL {
        return queue.sync {
            resolvePlansDirectoryLocked(projectPath: projectPath)
        }
    }

    func displayLocation(for projectPath: String) -> String {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let raw = sanitizePlansFolderSetting(WorkspaceStore.shared.effectiveSettings(for: URL(fileURLWithPath: stdPath)).plansFolderPath)
        if raw.isEmpty {
            return L10n.t("App Files (Default)", "Fichiers de l'app (Par défaut)")
        }
        if raw.hasPrefix("~") || raw.hasPrefix("/") {
            return abbreviateHomePath(raw)
        }
        return "./\(raw)"
    }

    private func slugifyPlanFilename(_ title: String) -> String {
        let slug = title.lowercased()
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "plan" : String(slug.prefix(64))
    }

    private func makeUniqueRelPath(in dir: URL, preferredSlug: String) -> String {
        let base = preferredSlug.isEmpty ? "plan" : preferredSlug
        var candidate = "\(base).md"
        var suffix = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
            candidate = "\(base)-\(suffix).md"
            suffix += 1
        }
        return candidate
    }

    private func planId(projectPath: String, relPath: String) -> String {
        return "\(projectPath)::\(relPath)"
    }

    private func parsePlanMarkdown(_ raw: String, fileURL: URL, relPath: String) -> (title: String, parentRelPath: String, authorAI: String, createdAt: Date, updatedAt: Date, isArchived: Bool, content: String) {
        let normalized = normalizeText(raw)
        let lines = normalized.components(separatedBy: "\n")
        let vals = try? fileURL.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        let fileCreated = vals?.creationDate ?? Date()
        let fileUpdated = vals?.contentModificationDate ?? fileCreated
        let stem = fileURL.deletingPathExtension().lastPathComponent

        var title = ""
        var parentRelPath = ""
        var authorAI = ""
        var createdAt = fileCreated
        var updatedAt = fileUpdated
        var isArchived = false
        var content = normalized

        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var endIdx = -1
            for i in 1..<lines.count where lines[i].trimmingCharacters(in: .whitespaces) == "---" {
                endIdx = i
                break
            }
            if endIdx > 0 {
                let iso = ISO8601DateFormatter()
                for i in 1..<endIdx {
                    let line = lines[i].trimmingCharacters(in: .whitespaces)
                    guard let colonIdx = line.firstIndex(of: ":") else { continue }
                    let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces).lowercased()
                    let val = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    switch key {
                    case "title", "name":
                        if !val.isEmpty { title = val }
                    case "parent", "parentgoal", "parentplan":
                        parentRelPath = val
                    case "author", "authorai", "ai":
                        authorAI = val
                    case "created", "createdat":
                        if let d = iso.date(from: val) { createdAt = d }
                    case "updated", "updatedat":
                        if let d = iso.date(from: val) { updatedAt = d }
                    case "archived", "isarchived":
                        isArchived = ["true", "yes", "1"].contains(val.lowercased())
                    default:
                        break
                    }
                }
                content = lines[(endIdx + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
            }
        }

        if title.isEmpty {
            for l in content.components(separatedBy: "\n") {
                let s = l.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("# ") {
                    title = String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    break
                }
                if !s.isEmpty { break }
            }
        }
        if title.isEmpty {
            title = stem
        }

        return (title, parentRelPath, authorAI, createdAt, updatedAt, isArchived, content)
    }

    private func serializePlanMarkdown(_ plan: ProjectPlan) -> String {
        let iso = ISO8601DateFormatter()
        let safeTitle = plan.title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let safeAuthor = plan.authorAI.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let safeParent = plan.parentRelPath.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = plan.content.trimmingCharacters(in: .newlines)
        var fmLines = [
            "---",
            "title: \(safeTitle.isEmpty ? "Untitled Goal" : safeTitle)"
        ]
        if !safeParent.isEmpty {
            fmLines.append("parent: \(safeParent)")
        }
        fmLines.append(contentsOf: [
            "author: \(safeAuthor)",
            "created: \(iso.string(from: plan.createdAt))",
            "updated: \(iso.string(from: plan.updatedAt))",
            "archived: \(plan.isArchived ? "true" : "false")",
            "---"
        ])
        return fmLines.joined(separator: "\n") + "\n\n\(cleanBody)\n"
    }

    private func writePlanFileLocked(_ plan: ProjectPlan) {
        let dir = resolvePlansDirectoryLocked(projectPath: plan.projectPath)
        let targetURL = dir.appendingPathComponent(plan.relPath).standardizedFileURL
        try? FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let serialized = serializePlanMarkdown(plan)
        try? serialized.write(to: targetURL, atomically: true, encoding: .utf8)
    }

    private func invalidateProjectCacheLocked(projectPath: String) {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        _cachedDirByProject.removeValue(forKey: stdPath)
        _cachedDirMtimeByProject.removeValue(forKey: stdPath)
    }

    @discardableResult
    private func reloadProjectLocked(projectPath: String, force: Bool = false) -> [ProjectPlan] {
        let stdPath = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let dir = resolvePlansDirectoryLocked(projectPath: stdPath)
        let dirPath = dir.standardizedFileURL.path
        let dirMtime = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast

        if !force,
           _cachedDirByProject[stdPath] == dirPath,
           let cachedMtime = _cachedDirMtimeByProject[stdPath],
           cachedMtime == dirMtime {
            return _plans.filter { $0.projectPath == stdPath }
        }

        var loaded: [ProjectPlan] = []
        if FileManager.default.fileExists(atPath: dir.path),
           let enumerator = FileManager.default.enumerator(
               at: dir,
               includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey],
               options: [.skipsHiddenFiles]
           ) {
            while let url = enumerator.nextObject() as? URL {
                let std = url.standardizedFileURL
                guard std.path.hasPrefix(dirPath + "/") else { continue }
                let isDir = (try? std.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir { continue }
                guard std.pathExtension.lowercased() == "md",
                      let raw = try? String(contentsOf: std, encoding: .utf8) else { continue }

                let rel = String(std.path.dropFirst(dirPath.count + 1))
                let parsed = parsePlanMarkdown(raw, fileURL: std, relPath: rel)
                let tasks = syncTasksFromContent(parsed.content, existing: [], now: parsed.updatedAt, defaultAI: parsed.authorAI)
                let p = ProjectPlan(
                    id: planId(projectPath: stdPath, relPath: rel),
                    projectPath: stdPath,
                    relPath: rel,
                    parentRelPath: parsed.parentRelPath,
                    title: parsed.title,
                    goal: "",
                    content: parsed.content,
                    authorAI: parsed.authorAI,
                    createdAt: parsed.createdAt,
                    updatedAt: parsed.updatedAt,
                    tasks: tasks,
                    isArchived: parsed.isArchived
                )
                loaded.append(p)
            }
        }

        loaded.sort { $0.updatedAt > $1.updatedAt }
        _plans.removeAll { $0.projectPath == stdPath }
        _plans.append(contentsOf: loaded)
        _cachedDirByProject[stdPath] = dirPath
        _cachedDirMtimeByProject[stdPath] = dirMtime
        return loaded
    }

    private func migrateLegacyJSONIfNeededLocked() {
        guard FileManager.default.fileExists(atPath: legacyFileURL.path),
              let data = try? Data(contentsOf: legacyFileURL) else {
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var legacyPlans: [ProjectPlan] = []
        var legacySelected: [String: String] = [:]

        if let payload = try? dec.decode(LegacyDiskPayload.self, from: data) {
            legacyPlans = payload.plans
            legacySelected = payload.selectedByProject
        } else if let list = try? dec.decode([ProjectPlan].self, from: data) {
            legacyPlans = list
        }

        legacyPlans.removeAll {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            $0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            $0.tasks.isEmpty
        }

        for var p in legacyPlans {
            if !p.tasks.isEmpty && parsePlanItems(from: p.content).items.isEmpty {
                let taskLines = p.tasks.map { t in
                    let notePart = t.note.isEmpty ? "" : " - *\(t.note)*"
                    return "- [\(t.done ? "x" : " ")] \(t.title)\(notePart)"
                }.joined(separator: "\n")
                p.content = p.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? taskLines
                    : p.content.trimmingCharacters(in: .newlines) + "\n\n" + taskLines
            }

            let stdProject = URL(fileURLWithPath: p.projectPath).standardizedFileURL.path
            let dir = resolvePlansDirectoryLocked(projectPath: stdProject)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let rel = makeUniqueRelPath(in: dir, preferredSlug: slugifyPlanFilename(p.title))
            let migrated = ProjectPlan(
                id: planId(projectPath: stdProject, relPath: rel),
                projectPath: stdProject,
                relPath: rel,
                title: p.title,
                goal: p.goal,
                content: p.content,
                authorAI: p.authorAI,
                createdAt: p.createdAt,
                updatedAt: p.updatedAt,
                tasks: p.tasks,
                isArchived: p.isArchived
            )
            writePlanFileLocked(migrated)
            if legacySelected[p.projectPath] == p.id {
                _selectedByProject[stdProject] = rel
            }
        }

        saveStateLocked()
        let backupURL = legacyFileURL.appendingPathExtension("migrated")
        try? FileManager.default.removeItem(at: backupURL)
        try? FileManager.default.moveItem(at: legacyFileURL, to: backupURL)
    }

    @discardableResult
    func migratePlansDirectory(for workspaceId: String, to newSetting: String) -> (ok: Bool, movedCount: Int, destination: String, error: String?) {
        guard let ws = WorkspaceStore.shared.workspaces.first(where: { $0.id == workspaceId }) else {
            return (false, 0, "", "workspace not found")
        }

        let cleanNew = sanitizePlansFolderSetting(newSetting)
        let oldSetting = ws.settings.plansFolderPath
        var movedCount = 0
        var destPath = ""
        var errMsg: String?

        queue.sync {
            let oldDir = resolvePlansDirectoryLocked(projectPath: ws.path, workspaceId: ws.id, settingOverride: oldSetting)
            let newDir = resolvePlansDirectoryLocked(projectPath: ws.path, workspaceId: ws.id, settingOverride: cleanNew)
            destPath = newDir.path

            if oldDir.standardizedFileURL == newDir.standardizedFileURL {
                return
            }

            do {
                try FileManager.default.createDirectory(at: newDir, withIntermediateDirectories: true)
            } catch {
                errMsg = "failed to create destination folder: \(error.localizedDescription)"
                return
            }

            if FileManager.default.fileExists(atPath: oldDir.path),
               let enumerator = FileManager.default.enumerator(
                   at: oldDir,
                   includingPropertiesForKeys: [.isDirectoryKey],
                   options: [.skipsHiddenFiles]
               ) {
                let oldRootPath = oldDir.standardizedFileURL.path
                var filesToMove: [(src: URL, rel: String)] = []
                while let url = enumerator.nextObject() as? URL {
                    let std = url.standardizedFileURL
                    let isDir = (try? std.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if !isDir && std.pathExtension.lowercased() == "md" && std.path.hasPrefix(oldRootPath + "/") {
                        let rel = String(std.path.dropFirst(oldRootPath.count + 1))
                        filesToMove.append((std, rel))
                    }
                }

                for item in filesToMove {
                    let stem = (item.rel as NSString).deletingPathExtension
                    var targetRel = item.rel
                    var dstURL = newDir.appendingPathComponent(targetRel).standardizedFileURL
                    if FileManager.default.fileExists(atPath: dstURL.path) {
                        let folderPrefix = (stem as NSString).deletingLastPathComponent
                        let fileBase = (stem as NSString).lastPathComponent
                        let uniqueName = makeUniqueRelPath(
                            in: folderPrefix.isEmpty ? newDir : newDir.appendingPathComponent(folderPrefix),
                            preferredSlug: fileBase
                        )
                        targetRel = folderPrefix.isEmpty ? uniqueName : "\(folderPrefix)/\(uniqueName)"
                        dstURL = newDir.appendingPathComponent(targetRel).standardizedFileURL
                    }

                    do {
                        try FileManager.default.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try FileManager.default.moveItem(at: item.src, to: dstURL)
                        if _selectedByProject[ws.path] == item.rel || _selectedByProject[ws.path] == planId(projectPath: ws.path, relPath: item.rel) {
                            _selectedByProject[ws.path] = targetRel
                        }
                        movedCount += 1
                    } catch {
                        errMsg = "failed to move \(item.rel): \(error.localizedDescription)"
                        return
                    }
                }

                // Clean up empty app-default folder after moving plans out
                if oldSetting.isEmpty {
                    let remaining = (try? FileManager.default.contentsOfDirectory(atPath: oldDir.path)) ?? []
                    if remaining.isEmpty {
                        try? FileManager.default.removeItem(at: oldDir)
                    }
                }
            }

            saveStateLocked()
        }

        if let err = errMsg {
            return (false, movedCount, destPath, err)
        }

        WorkspaceStore.shared.updateSettings(for: ws.id, notify: false) { ps in
            ps.plansFolderPath = cleanNew
        }

        queue.sync {
            _ = reloadProjectLocked(projectPath: ws.path)
        }

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerPlansDidChange, object: nil)
            NotificationCenter.default.post(name: .routerSettingsDidChange, object: nil)
        }
        return (true, movedCount, destPath, nil)
    }

    func plans(for projectPath: String) -> [ProjectPlan] {
        return queue.sync {
            return reloadProjectLocked(projectPath: projectPath)
        }
    }

    func activePlan(for projectPath: String) -> ProjectPlan? {
        return queue.sync {
            let list = reloadProjectLocked(projectPath: projectPath)
            if let sel = _selectedByProject[projectPath],
               let found = list.first(where: { $0.relPath == sel || $0.id == sel }) {
                return found
            }
            return list.first(where: { !$0.isArchived }) ?? list.first
        }
    }

    func selectPlan(id: String, for projectPath: String) {
        queue.sync {
            if let found = _plans.first(where: { $0.id == id && $0.projectPath == projectPath }) {
                _selectedByProject[projectPath] = found.relPath
            } else {
                _selectedByProject[projectPath] = id
            }
            saveStateLocked()
        }
        notifyChange()
    }

    private func buildMarkdownFromTasks(_ items: [(title: String, done: Bool)], goal: String) -> String {
        var lines: [String] = []
        if !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append(goal.trimmingCharacters(in: .whitespacesAndNewlines))
            if !items.isEmpty { lines.append("") }
        }
        for item in items {
            lines.append("- [\(item.done ? "x" : " ")] \(item.title)")
        }
        return lines.joined(separator: "\n")
    }

    private func resolveParentRelPathLocked(in projectPlans: [ProjectPlan], query: String?) -> String? {
        guard let raw = query?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let low = raw.lowercased()
        if let exact = projectPlans.first(where: {
            $0.title.lowercased() == low || $0.relPath.lowercased() == low || ($0.relPath as NSString).deletingPathExtension.lowercased() == low
        }) {
            return exact.relPath
        }
        return projectPlans.first(where: { $0.title.lowercased().contains(low) || $0.relPath.lowercased().contains(low) })?.relPath
    }

    @discardableResult
    func upsertPlan(
        projectPath: String,
        title: String,
        goal: String,
        rawContent: String? = nil,
        items: [(title: String, done: Bool)],
        authorAI: String,
        append: Bool = false,
        parentQuery: String? = nil,
        selectOnSave: Bool = true
    ) -> ProjectPlan {
        let now = Date()
        let stdProject = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = cleanTitle.isEmpty ? "Current Goal" : cleanTitle
        let providedBody = rawContent.map { normalizePlanTaskPrefixes(in: $0).trimmingCharacters(in: .newlines) } ?? ""

        let result: ProjectPlan = queue.sync {
            let projectPlans = reloadProjectLocked(projectPath: stdProject)
            let dir = resolvePlansDirectoryLocked(projectPath: stdProject)
            let resolvedParent = resolveParentRelPathLocked(in: projectPlans, query: parentQuery)

            if append, var existing = projectPlans.first(where: {
                !$0.isArchived && (cleanTitle.isEmpty || $0.title.lowercased() == resolvedTitle.lowercased() || $0.relPath.lowercased() == resolvedTitle.lowercased())
            }) {
                let addedLines = items.compactMap { item -> String? in
                    let t = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? nil : "- [\(item.done ? "x" : " ")] \(t)"
                }
                let addition = providedBody.isEmpty ? addedLines.joined(separator: "\n") : providedBody
                if !addition.isEmpty {
                    existing.content = existing.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? addition
                        : existing.content.trimmingCharacters(in: .newlines) + "\n\n" + addition
                }
                if let rp = resolvedParent, rp != existing.relPath { existing.parentRelPath = rp }
                existing.tasks = syncTasksFromContent(existing.content, existing: existing.tasks, now: now, defaultAI: authorAI)
                existing.updatedAt = now
                if !authorAI.isEmpty { existing.authorAI = authorAI }
                writePlanFileLocked(existing)
                if selectOnSave {
                    _selectedByProject[stdProject] = existing.relPath
                    saveStateLocked()
                }
                _ = reloadProjectLocked(projectPath: stdProject)
                return existing
            }

            let proseOnly = providedBody.isEmpty
                ? buildMarkdownFromTasks(items, goal: goal)
                : providedBody

            if var existing = projectPlans.first(where: {
                $0.title.lowercased() == resolvedTitle.lowercased() ||
                $0.relPath.lowercased() == resolvedTitle.lowercased() ||
                ($0.relPath as NSString).deletingPathExtension.lowercased() == resolvedTitle.lowercased()
            }) {
                existing.isArchived = false
                existing.content = proseOnly
                if let rp = resolvedParent, rp != existing.relPath { existing.parentRelPath = rp }
                existing.tasks = syncTasksFromContent(proseOnly, existing: existing.tasks, now: now, defaultAI: authorAI)
                existing.updatedAt = now
                if !authorAI.isEmpty { existing.authorAI = authorAI }
                writePlanFileLocked(existing)
                if selectOnSave {
                    _selectedByProject[stdProject] = existing.relPath
                    saveStateLocked()
                }
                _ = reloadProjectLocked(projectPath: stdProject)
                return existing
            }

            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let rel = makeUniqueRelPath(in: dir, preferredSlug: slugifyPlanFilename(resolvedTitle))
            let tasks = syncTasksFromContent(proseOnly, existing: [], now: now, defaultAI: authorAI)
            let created = ProjectPlan(
                id: planId(projectPath: stdProject, relPath: rel),
                projectPath: stdProject,
                relPath: rel,
                parentRelPath: resolvedParent ?? "",
                title: resolvedTitle,
                goal: goal.trimmingCharacters(in: .whitespacesAndNewlines),
                content: proseOnly,
                authorAI: authorAI,
                createdAt: now,
                updatedAt: now,
                tasks: tasks,
                isArchived: false
            )
            writePlanFileLocked(created)
            if selectOnSave {
                _selectedByProject[stdProject] = rel
                saveStateLocked()
            }
            _ = reloadProjectLocked(projectPath: stdProject)
            return created
        }
        notifyChange()
        return result
    }

    // --- GOAL OF GOALS HIERARCHY HELPERS ---

    func childPlans(of parent: ProjectPlan, in projectPath: String) -> [ProjectPlan] {
        let list = plans(for: projectPath)
        let targetRel = parent.relPath.lowercased()
        return list.filter { !$0.parentRelPath.isEmpty && $0.parentRelPath.lowercased() == targetRel }
            .sorted { $0.createdAt < $1.createdAt }
    }

    func parentPlan(of child: ProjectPlan, in projectPath: String) -> ProjectPlan? {
        let pRel = child.parentRelPath.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !pRel.isEmpty else { return nil }
        let list = plans(for: projectPath)
        return list.first {
            $0.relPath.lowercased() == pRel ||
            ($0.relPath as NSString).deletingPathExtension.lowercased() == pRel ||
            $0.title.lowercased() == pRel
        }
    }

    func ancestorPlans(of plan: ProjectPlan, in projectPath: String) -> [ProjectPlan] {
        var chain: [ProjectPlan] = []
        var visited = Set<String>([plan.relPath.lowercased()])
        var cursor = plan
        while let p = parentPlan(of: cursor, in: projectPath) {
            let key = p.relPath.lowercased()
            if visited.contains(key) { break }
            visited.insert(key)
            chain.insert(p, at: 0)
            cursor = p
        }
        return chain
    }

    func rolledUpStats(for plan: ProjectPlan, in projectPath: String) -> (done: Int, total: Int, remainingMinutes: Int, subGoalCount: Int) {
        let all = plans(for: projectPath)
        var visited = Set<String>()
        func walk(_ node: ProjectPlan) -> (done: Int, total: Int, rem: Int, subs: Int) {
            let key = node.relPath.lowercased()
            if visited.contains(key) { return (0, 0, 0, 0) }
            visited.insert(key)
            var d = node.doneCount
            var t = node.tasks.count
            var r = node.remainingMinutes
            var s = 0
            let children = all.filter { !$0.parentRelPath.isEmpty && $0.parentRelPath.lowercased() == key }
            for ch in children {
                let sub = walk(ch)
                d += sub.done
                t += sub.total
                r += sub.rem
                s += 1 + sub.subs
            }
            return (d, t, r, s)
        }
        let res = walk(plan)
        return (res.done, res.total, res.rem, res.subs)
    }

    func orderedHierarchyList(for projectPath: String) -> [(plan: ProjectPlan, depth: Int)] {
        let all = plans(for: projectPath)
        let byRel = Dictionary(uniqueKeysWithValues: all.map { ($0.relPath.lowercased(), $0) })
        let roots = all.filter { p in
            let pr = p.parentRelPath.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return pr.isEmpty || byRel[pr] == nil || pr == p.relPath.lowercased()
        }
        var out: [(ProjectPlan, Int)] = []
        var visited = Set<String>()
        func dfs(_ node: ProjectPlan, depth: Int) {
            let key = node.relPath.lowercased()
            if visited.contains(key) { return }
            visited.insert(key)
            out.append((node, depth))
            let children = all.filter { $0.parentRelPath.lowercased() == key }.sorted { $0.createdAt < $1.createdAt }
            for ch in children { dfs(ch, depth: depth + 1) }
        }
        for r in roots { dfs(r, depth: 0) }
        for leftover in all where !visited.contains(leftover.relPath.lowercased()) {
            dfs(leftover, depth: 0)
        }
        return out
    }

    func createChildPlan(
        projectPath: String,
        parentQuery: String,
        childTitle: String,
        goal: String,
        rawContent: String,
        items: [(title: String, done: Bool)],
        byAI: String
    ) -> (ok: Bool, parentTitle: String, child: ProjectPlan?, error: String) {
        let stdProject = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let matches = matchingPlans(projectPath: stdProject, query: parentQuery)
        guard let parent = matches.first else {
            return (false, parentQuery, nil, parentQuery.isEmpty ? "no active parent goal found" : "no parent goal matched '\(parentQuery)'")
        }
        let cleanChild = childTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanChild.isEmpty else {
            return (false, parent.title, nil, "child goal title cannot be empty")
        }
        let child = upsertPlan(
            projectPath: stdProject,
            title: cleanChild,
            goal: goal,
            rawContent: rawContent,
            items: items,
            authorAI: byAI,
            append: false,
            parentQuery: parent.relPath,
            selectOnSave: false
        )
        return (true, parent.title, child, "")
    }

    func linkPlan(projectPath: String, parentQuery: String, childQuery: String) -> (ok: Bool, detail: String, error: String) {
        let stdProject = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        var outcome: (Bool, String, String) = (false, "", "goal not found")
        queue.sync {
            guard let pIdx = findPlanIndexLocked(projectPath: stdProject, query: parentQuery) else {
                outcome = (false, "", "parent goal not found: '\(parentQuery)'")
                return
            }
            guard let cIdx = findPlanIndexLocked(projectPath: stdProject, query: childQuery) else {
                outcome = (false, "", "child goal not found: '\(childQuery)'")
                return
            }
            let parent = _plans[pIdx]
            let child = _plans[cIdx]
            if parent.relPath == child.relPath {
                outcome = (false, "", "cannot link a goal to itself")
                return
            }
            // Prevent cycle: walk upward from parent to ensure child is not an ancestor
            var cursor = parent
            var guardSet = Set<String>([parent.relPath.lowercased()])
            while !cursor.parentRelPath.isEmpty {
                let pRel = cursor.parentRelPath.lowercased()
                if pRel == child.relPath.lowercased() {
                    outcome = (false, "", "cannot create cyclic goal hierarchy")
                    return
                }
                if guardSet.contains(pRel) { break }
                guardSet.insert(pRel)
                if let next = _plans.first(where: { $0.projectPath == stdProject && $0.relPath.lowercased() == pRel }) {
                    cursor = next
                } else {
                    break
                }
            }
            _plans[cIdx].parentRelPath = parent.relPath
            _plans[cIdx].updatedAt = Date()
            writePlanFileLocked(_plans[cIdx])
            invalidateProjectCacheLocked(projectPath: stdProject)
            _ = reloadProjectLocked(projectPath: stdProject, force: true)
            outcome = (true, "\(child.title) -> under \(parent.title)", "")
        }
        if outcome.0 { notifyChange() }
        return outcome
    }

    func unlinkPlan(projectPath: String, childQuery: String) -> (ok: Bool, detail: String, error: String) {
        let stdProject = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        var outcome: (Bool, String, String) = (false, "", "goal not found")
        queue.sync {
            guard let cIdx = findPlanIndexLocked(projectPath: stdProject, query: childQuery) else {
                outcome = (false, "", "goal not found: '\(childQuery)'")
                return
            }
            let child = _plans[cIdx]
            _plans[cIdx].parentRelPath = ""
            _plans[cIdx].updatedAt = Date()
            writePlanFileLocked(_plans[cIdx])
            invalidateProjectCacheLocked(projectPath: stdProject)
            _ = reloadProjectLocked(projectPath: stdProject, force: true)
            outcome = (true, "unlinked '\(child.title)' to root", "")
        }
        if outcome.0 { notifyChange() }
        return outcome
    }

    private func syncTasksFromContent(_ content: String, existing: [PlanTask], now: Date, defaultAI: String) -> [PlanTask] {
        let checkboxes = parsePlanCheckboxLines(from: content)
        let oldByTitle = Dictionary(grouping: existing, by: { $0.title.lowercased() })
        var updatedTasks: [PlanTask] = []
        var usedKeys = Set<String>()
        for (idx, cb) in checkboxes.enumerated() {
            let tid = cb.hierarchicalId
            if let match = oldByTitle[cb.title.lowercased()]?.first(where: { !usedKeys.contains("\($0.lineIndex)::\($0.id)") }) {
                usedKeys.insert("\(match.lineIndex)::\(match.id)")
                updatedTasks.append(PlanTask(
                    id: tid,
                    title: cb.title,
                    done: cb.done,
                    note: cb.note.isEmpty ? match.note : cb.note,
                    assignedAI: match.assignedAI,
                    updatedAt: (match.done == cb.done && (cb.note.isEmpty || match.note == cb.note)) ? match.updatedAt : now,
                    group: cb.group,
                    lineIndex: cb.lineIndex,
                    indentLevel: cb.indentLevel,
                    estimatedMinutes: cb.estimatedMinutes
                ))
            } else {
                updatedTasks.append(PlanTask(
                    id: tid,
                    title: cb.title,
                    done: cb.done,
                    note: cb.note,
                    assignedAI: defaultAI,
                    updatedAt: now,
                    group: cb.group,
                    lineIndex: cb.lineIndex,
                    indentLevel: cb.indentLevel,
                    estimatedMinutes: cb.estimatedMinutes
                ))
            }
            _ = idx
        }
        return updatedTasks
    }

    // --- PLAN V3: HIERARCHICAL TREE (1 -> 1.1 -> 1.1.1) & TOKEN-MINIMAL TASK OPS ---

    private func subtreeRange(in checkboxes: [ParsedCheckboxLine], for index: Int) -> ClosedRange<Int> {
        guard index >= 0 && index < checkboxes.count else { return 0...0 }
        let baseIndent = checkboxes[index].indentLevel
        var end = index
        var j = index + 1
        while j < checkboxes.count && checkboxes[j].indentLevel > baseIndent {
            end = j
            j += 1
        }
        return index...end
    }

    private func isLeafCheckbox(in checkboxes: [ParsedCheckboxLine], at index: Int) -> Bool {
        guard index >= 0 && index < checkboxes.count else { return true }
        return index + 1 >= checkboxes.count || checkboxes[index + 1].indentLevel <= checkboxes[index].indentLevel
    }

    private func resolveTaskIndices(in checkboxes: [ParsedCheckboxLine], rawRefs: String, includeSubtrees: Bool = false) -> [Int] {
        let clean = rawRefs.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let lowClean = clean.lowercased()
        if ["all", "*", "tous"].contains(lowClean) {
            return Array(checkboxes.indices)
        }

        var hitSet = Set<Int>()
        let tokens = clean.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for tok in tokens {
            let low = tok.lowercased()
            if ["all", "*", "tous"].contains(low) {
                return Array(checkboxes.indices)
            }
            if low == "leaves" || low == "feuilles" {
                for i in checkboxes.indices where isLeafCheckbox(in: checkboxes, at: i) {
                    hitSet.insert(i)
                }
                continue
            }
            if low == "timed" {
                for i in checkboxes.indices where !checkboxes[i].done && checkboxes[i].estimatedMinutes > 0 {
                    hitSet.insert(i)
                }
                continue
            }
            if low == "next" || low == "suivant" {
                if let firstLeaf = checkboxes.indices.first(where: { !checkboxes[$0].done && isLeafCheckbox(in: checkboxes, at: $0) }) {
                    hitSet.insert(firstLeaf)
                } else if let firstAny = checkboxes.indices.first(where: { !checkboxes[$0].done }) {
                    hitSet.insert(firstAny)
                }
                continue
            }
            if low.hasPrefix("group:") || low.hasPrefix("groupe:") {
                let g = String(tok.dropFirst(tok.firstIndex(of: ":")!.utf16Offset(in: tok) + 1))
                    .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !g.isEmpty {
                    for (i, cb) in checkboxes.enumerated() where cb.group.lowercased().contains(g) {
                        hitSet.insert(i)
                    }
                }
                continue
            }
            // Subtree wildcard: 1.* or 1.1.*
            if low.hasSuffix(".*") {
                let baseId = String(tok.dropLast(2)).trimmingCharacters(in: .whitespaces)
                if let idx = checkboxes.firstIndex(where: { $0.hierarchicalId == baseId }) {
                    for k in subtreeRange(in: checkboxes, for: idx) { hitSet.insert(k) }
                    continue
                }
            }
            // Range: 1.1..1.4, 1..3, or legacy T1..T5
            if tok.contains("..") {
                let rp = tok.components(separatedBy: "..").map { $0.trimmingCharacters(in: .whitespaces) }
                if rp.count == 2 {
                    let aUp = rp[0].uppercased()
                    let bUp = rp[1].uppercased()
                    if (aUp.hasPrefix("T") || bUp.hasPrefix("T")),
                       let a = Int(aUp.replacingOccurrences(of: "T", with: "")),
                       let b = Int(bUp.replacingOccurrences(of: "T", with: "")) {
                        let lo = max(1, min(a, b))
                        let hi = min(checkboxes.count, max(a, b))
                        if lo <= hi {
                            for n in lo...hi {
                                if includeSubtrees {
                                    for k in subtreeRange(in: checkboxes, for: n - 1) { hitSet.insert(k) }
                                } else {
                                    hitSet.insert(n - 1)
                                }
                            }
                        }
                        continue
                    }
                    if let idxA = checkboxes.firstIndex(where: { $0.hierarchicalId == rp[0] }),
                       let idxB = checkboxes.firstIndex(where: { $0.hierarchicalId == rp[1] }) {
                        let lo = min(idxA, idxB)
                        let hiBase = max(idxA, idxB)
                        let hi = includeSubtrees ? subtreeRange(in: checkboxes, for: hiBase).upperBound : hiBase
                        for k in lo...hi { hitSet.insert(k) }
                        continue
                    }
                }
            }
            // Exact hierarchical ID (e.g. 1, 1.1, 1.1.1)
            let cleanId = tok.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            if let hierIdx = checkboxes.firstIndex(where: { $0.hierarchicalId == cleanId }) {
                if includeSubtrees {
                    for k in subtreeRange(in: checkboxes, for: hierIdx) { hitSet.insert(k) }
                } else {
                    hitSet.insert(hierIdx)
                }
                continue
            }
            // Legacy T1..TN fallback
            if let rx = try? NSRegularExpression(pattern: #"^T(\d+)$"#, options: .caseInsensitive),
               let m = rx.firstMatch(in: cleanId, range: NSRange(location: 0, length: (cleanId as NSString).length)) {
                let numStr = (cleanId as NSString).substring(with: m.range(at: 1))
                if let n = Int(numStr), n >= 1 && n <= checkboxes.count {
                    if includeSubtrees {
                        for k in subtreeRange(in: checkboxes, for: n - 1) { hitSet.insert(k) }
                    } else {
                        hitSet.insert(n - 1)
                    }
                    continue
                }
            }
            // Bare integer fallback if no hierarchical ID matched (e.g. flat index)
            if let n = Int(cleanId), n >= 1 && n <= checkboxes.count {
                if includeSubtrees {
                    for k in subtreeRange(in: checkboxes, for: n - 1) { hitSet.insert(k) }
                } else {
                    hitSet.insert(n - 1)
                }
                continue
            }
            for (i, cb) in checkboxes.enumerated() where cb.title.lowercased().contains(low) {
                if includeSubtrees {
                    for k in subtreeRange(in: checkboxes, for: i) { hitSet.insert(k) }
                } else {
                    hitSet.insert(i)
                }
            }
        }
        return hitSet.sorted()
    }

    private func renderCheckboxLine(prefix: String, done: Bool, title: String, estimatedMinutes: Int = 0, note: String) -> String {
        let p = prefix.isEmpty ? "- " : prefix
        let durPart = estimatedMinutes > 0 ? " ~\(format_plan_duration_label(estimatedMinutes))" : ""
        let notePart = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " - *\(note.trimmingCharacters(in: .whitespacesAndNewlines))*"
        return "\(p)[\(done ? "x" : " ")] \(title.trimmingCharacters(in: .whitespacesAndNewlines))\(durPart)\(notePart)"
    }

    private func renderIndentedCheckboxLine(indentLevel: Int, done: Bool, title: String, estimatedMinutes: Int = 0, note: String) -> String {
        let indentPrefix = plan_indent_tabs(indentLevel) + "- "
        return renderCheckboxLine(prefix: indentPrefix, done: done, title: title, estimatedMinutes: estimatedMinutes, note: note)
    }

    private func parseInlineTaskSpec(_ rawSpec: String, fallbackNote: String = "") -> (done: Bool, title: String, estimatedMinutes: Int, note: String) {
        var working = rawSpec.trimmingCharacters(in: .whitespacesAndNewlines)
        var isDone = false
        if working.lowercased().hasPrefix("- [x] ") || working.lowercased().hasPrefix("[x] ") {
            isDone = true
            working = working.replacingOccurrences(of: #"^(?:-\s*)?\[[xX]\]\s*"#, with: "", options: .regularExpression)
        } else if working.hasPrefix("- [ ] ") || working.hasPrefix("[ ] ") {
            working = working.replacingOccurrences(of: #"^(?:-\s*)?\[\s?\]\s*"#, with: "", options: .regularExpression)
        } else if working.hasPrefix("- ") {
            working = String(working.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        let durInfo = extract_plan_duration_from_title(working)
        let title = durInfo.clean_title.isEmpty ? working : durInfo.clean_title
        return (isDone, title, durInfo.estimated_minutes, fallbackNote.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func syncParentStates(lines: inout [String], modifiedLineIndices: Set<Int>) -> Int {
        guard !modifiedLineIndices.isEmpty else { return 0 }
        var extraChanges = 0
        let cbs = parsePlanCheckboxLines(from: lines.joined(separator: "\n"))
        // Find all ancestor indices of any modified line, then process bottom-up
        var ancestorIndices = Set<Int>()
        for (i, cb) in cbs.enumerated() {
            if modifiedLineIndices.contains(cb.lineIndex) {
                var curIndent = cb.indentLevel
                var p = i - 1
                while p >= 0 {
                    if cbs[p].indentLevel < curIndent {
                        ancestorIndices.insert(p)
                        curIndent = cbs[p].indentLevel
                    }
                    p -= 1
                }
            }
        }
        for pIdx in ancestorIndices.sorted(by: >) {
            let refreshed = parsePlanCheckboxLines(from: lines.joined(separator: "\n"))
            guard pIdx < refreshed.count else { continue }
            let parent = refreshed[pIdx]
            let sub = subtreeRange(in: refreshed, for: pIdx)
            let childRange = sub.filter { $0 != pIdx }
            guard !childRange.isEmpty else { continue }
            let allChildrenDone = childRange.allSatisfy { refreshed[$0].done }
            if parent.done != allChildrenDone {
                lines[parent.lineIndex] = renderCheckboxLine(
                    prefix: parent.prefix,
                    done: allChildrenDone,
                    title: parent.title,
                    estimatedMinutes: parent.estimatedMinutes,
                    note: parent.note
                )
                extraChanges += 1
            }
        }
        return extraChanges
    }

    private func findGroupHeadingIndex(in lines: [String], groupName: String) -> Int? {
        let target = groupName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return nil }
        let headingRx = try! NSRegularExpression(pattern: #"^\s*(#{2,4})\s+(.+?)\s*$"#)
        var fenceChar = ""
        var fenceLen = 0
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !fenceChar.isEmpty {
                let fCh = fenceChar.first!
                if trimmed.count >= fenceLen && trimmed.allSatisfy({ $0 == fCh }) { fenceChar = ""; fenceLen = 0 }
                continue
            }
            let openChars = trimmed.prefix { $0 == "`" || $0 == "~" }
            if openChars.count >= 3 { fenceChar = String(openChars.first!); fenceLen = openChars.count; continue }
            let ns = line as NSString
            if let hm = headingRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let hTitle = ns.substring(with: hm.range(at: 2)).trimmingCharacters(in: .whitespaces).lowercased()
                if hTitle == target || hTitle.contains(target) { return idx }
            }
        }
        return nil
    }

    private func insertLinesInGroup(_ lines: inout [String], groupName: String, newLines: [String]) {
        let cleanNew = newLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !cleanNew.isEmpty else { return }
        let cleanGroup = groupName.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleanGroup.isEmpty {
            if let last = lines.last, !last.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
            lines.append(contentsOf: cleanNew)
            return
        }

        if let hIdx = findGroupHeadingIndex(in: lines, groupName: cleanGroup) {
            let headingRx = try! NSRegularExpression(pattern: #"^\s*(#{2,4})\s+"#)
            var insertAt = lines.count
            for i in (hIdx + 1)..<lines.count {
                let ns = lines[i] as NSString
                if headingRx.firstMatch(in: lines[i], range: NSRange(location: 0, length: ns.length)) != nil {
                    insertAt = i
                    break
                }
            }
            while insertAt > hIdx + 1 && lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                insertAt -= 1
            }
            lines.insert(contentsOf: cleanNew, at: insertAt)
        } else {
            if !lines.isEmpty && !lines.last!.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append("")
            }
            lines.append("### \(cleanGroup)")
            lines.append(contentsOf: cleanNew)
        }
    }

    func setTasksState(projectPath: String, titleQuery: String, rawRefs: String, done: Bool, cascade: Bool = false, note: String? = nil, byAI: String) -> (ok: Bool, title: String, detail: String, changes: [ActionChangeItem]) {
        let now = Date()
        var result: (Bool, String, String, [ActionChangeItem]) = (false, titleQuery, "plan not found", [])
        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: projectPath, query: titleQuery) else {
                let label = titleQuery.isEmpty ? "active plan" : titleQuery
                result = (false, label, "plan not found: '\(label)'", [])
                return
            }
            let plan = _plans[idx]
            let checkboxes = parsePlanCheckboxLines(from: plan.content)
            let matches = resolveTaskIndices(in: checkboxes, rawRefs: rawRefs, includeSubtrees: cascade)
            guard !matches.isEmpty else {
                result = (false, plan.title, "no tasks matched '\(rawRefs)'", [])
                return
            }
            var lines = plan.content.components(separatedBy: "\n")
            var beforeSnips: [String] = []
            var afterSnips: [String] = []
            var changed = 0
            var touchedLines = Set<Int>()
            for ti in matches {
                let cb = checkboxes[ti]
                let resolvedNote = note ?? cb.note
                if cb.done == done && resolvedNote == cb.note { continue }
                let oldLine = lines[cb.lineIndex]
                let newLine = renderCheckboxLine(prefix: cb.prefix, done: done, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: resolvedNote)
                lines[cb.lineIndex] = newLine
                beforeSnips.append("\(cb.hierarchicalId): \(oldLine)")
                afterSnips.append("\(cb.hierarchicalId): \(newLine)")
                touchedLines.insert(cb.lineIndex)
                changed += 1
            }
            changed += syncParentStates(lines: &lines, modifiedLineIndices: touchedLines)
            let finalContent = lines.joined(separator: "\n")
            _plans[idx].content = finalContent
            _plans[idx].tasks = syncTasksFromContent(finalContent, existing: plan.tasks, now: now, defaultAI: byAI)
            if !byAI.isEmpty { _plans[idx].authorAI = byAI }
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: projectPath)
            _selectedByProject[projectPath] = plan.relPath
            saveStateLocked()
            let doneNow = _plans[idx].doneCount
            let totalNow = _plans[idx].tasks.count
            let detail = "\(done ? "checked" : "unchecked") \(changed) (\(matches.count) matched) · \(doneNow)/\(totalNow)"
            let change = ActionChangeItem(label: detail, before: clipSnippet(beforeSnips.joined(separator: "\n")), after: clipSnippet(afterSnips.joined(separator: "\n")))
            result = (true, plan.title, detail, changed > 0 ? [change] : [])
        }
        if result.0 { notifyChange() }
        return result
    }

    func toggleTasksState(projectPath: String, titleQuery: String, rawRefs: String, byAI: String) -> (ok: Bool, title: String, detail: String, changes: [ActionChangeItem]) {
        let now = Date()
        var result: (Bool, String, String, [ActionChangeItem]) = (false, titleQuery, "plan not found", [])
        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: projectPath, query: titleQuery) else {
                let label = titleQuery.isEmpty ? "active plan" : titleQuery
                result = (false, label, "plan not found: '\(label)'", [])
                return
            }
            let plan = _plans[idx]
            let checkboxes = parsePlanCheckboxLines(from: plan.content)
            let matches = resolveTaskIndices(in: checkboxes, rawRefs: rawRefs)
            guard !matches.isEmpty else {
                result = (false, plan.title, "no tasks matched '\(rawRefs)'", [])
                return
            }
            var lines = plan.content.components(separatedBy: "\n")
            var beforeSnips: [String] = []
            var afterSnips: [String] = []
            var touchedLines = Set<Int>()
            for ti in matches {
                let cb = checkboxes[ti]
                let oldLine = lines[cb.lineIndex]
                let newLine = renderCheckboxLine(prefix: cb.prefix, done: !cb.done, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                lines[cb.lineIndex] = newLine
                beforeSnips.append("\(cb.hierarchicalId): \(oldLine)")
                afterSnips.append("\(cb.hierarchicalId): \(newLine)")
                touchedLines.insert(cb.lineIndex)
            }
            _ = syncParentStates(lines: &lines, modifiedLineIndices: touchedLines)
            let finalContent = lines.joined(separator: "\n")
            _plans[idx].content = finalContent
            _plans[idx].tasks = syncTasksFromContent(finalContent, existing: plan.tasks, now: now, defaultAI: byAI)
            if !byAI.isEmpty { _plans[idx].authorAI = byAI }
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: projectPath)
            _selectedByProject[projectPath] = plan.relPath
            saveStateLocked()
            let detail = "toggled \(matches.count) · \(_plans[idx].doneCount)/\(_plans[idx].tasks.count)"
            let change = ActionChangeItem(label: detail, before: clipSnippet(beforeSnips.joined(separator: "\n")), after: clipSnippet(afterSnips.joined(separator: "\n")))
            result = (true, plan.title, detail, [change])
        }
        if result.0 { notifyChange() }
        return result
    }

    func addTaskQuick(projectPath: String, titleQuery: String, targetSpec: String, taskText: String, note: String = "", byAI: String) -> (ok: Bool, title: String, detail: String, changes: [ActionChangeItem]) {
        let cleanTarget = targetSpec.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTask = taskText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTask.isEmpty else {
            return (false, titleQuery, "task title is required", [])
        }
        let opLine: String
        let lowT = cleanTarget.lowercased()
        let notePart = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " | \(note)"
        if cleanTarget.isEmpty {
            opLine = "add: \(cleanTask)\(notePart)"
        } else if lowT.hasPrefix("group:") || lowT.hasPrefix("groupe:") {
            let gName = String(cleanTarget.dropFirst(cleanTarget.firstIndex(of: ":")!.utf16Offset(in: cleanTarget) + 1)).trimmingCharacters(in: .whitespaces)
            opLine = "group: \(gName)\nadd: \(cleanTask)\(notePart)"
        } else {
            opLine = "sub: \(cleanTarget) | \(cleanTask)\(notePart)"
        }
        return applyTaskOps(projectPath: projectPath, titleQuery: titleQuery, body: opLine, byAI: byAI)
    }

    func nextTasksPayload(projectPath: String, titleQuery: String, count: Int = 5) -> (ok: Bool, title: String, payload: String, error: String) {
        let matches = matchingPlans(projectPath: projectPath, query: titleQuery)
        guard let plan = matches.first else {
            return (false, titleQuery, "", titleQuery.isEmpty ? "no active plan found" : "no plan matched '\(titleQuery)'")
        }
        let limit = max(1, min(20, count))
        var nextLeaves: [PlanTask] = []
        for idx in plan.tasks.indices {
            if !plan.tasks[idx].done && plan.isLeafTask(at: idx) {
                nextLeaves.append(plan.tasks[idx])
                if nextLeaves.count >= limit { break }
            }
        }
        let remStr = plan.remainingMinutes > 0 ? " · ~\(format_plan_duration_label(plan.remainingMinutes)) left" : ""
        var lines: [String] = [
            "# NEXT STEPS: \(plan.title) (\(plan.doneCount)/\(plan.tasks.count) done\(remStr))",
            "Source: dump-src",
            ""
        ]
        if nextLeaves.isEmpty {
            lines.append("All steps in this plan are completed! 🎉")
        } else {
            for t in nextLeaves {
                let dur = t.estimatedMinutes > 0 ? " `~\(format_plan_duration_label(t.estimatedMinutes))`" : ""
                let grp = t.group.isEmpty ? "" : " *[\(t.group)]*"
                let note = t.note.isEmpty ? "" : " — \(t.note)"
                lines.append("- `\(t.id)` [ ] \(t.title)\(dur)\(grp)\(note)")
            }
            lines.append("")
            lines.append("> Check off with `## @@goal-check: \(plan.title) | \(nextLeaves[0].id)` or schedule with `## @@goal-schedule: \(plan.title) | \(nextLeaves[0].id)`.")
        }
        return (true, plan.title, lines.joined(separator: "\n"), "")
    }

    func timeReportPayload(projectPath: String, titleQuery: String) -> (ok: Bool, title: String, payload: String, error: String) {
        let matches = matchingPlans(projectPath: projectPath, query: titleQuery)
        guard let plan = matches.first else {
            return (false, titleQuery, "", titleQuery.isEmpty ? "no active plan found" : "no plan matched '\(titleQuery)'")
        }
        var groupOrder: [String] = []
        var groupStats: [String: (remMin: Int, totalMin: Int, openCount: Int, unestimated: Int)] = [:]
        var totalRem = 0
        var totalEst = 0
        var openLeaves = 0
        var unestimatedOpen = 0

        for idx in plan.tasks.indices {
            guard plan.isLeafTask(at: idx) else { continue }
            let t = plan.tasks[idx]
            let g = t.group.isEmpty ? "General" : t.group
            if groupStats[g] == nil { groupOrder.append(g) }
            var st = groupStats[g] ?? (0, 0, 0, 0)
            let est = max(0, t.estimatedMinutes)
            st.totalMin += est
            totalEst += est
            if !t.done {
                st.remMin += est
                st.openCount += 1
                totalRem += est
                openLeaves += 1
                if est == 0 {
                    st.unestimated += 1
                    unestimatedOpen += 1
                }
            }
            groupStats[g] = st
        }

        var lines: [String] = [
            "# PLAN TIME REPORT: \(plan.title)",
            "Source: dump-src",
            "",
            "- **Progress:** \(plan.doneCount)/\(plan.tasks.count) steps done · **\(openLeaves)** actionable leaf step(s) open",
            "- **Remaining Estimated:** ~\(totalRem > 0 ? format_plan_duration_label(totalRem) : "0m") (of ~\(totalEst > 0 ? format_plan_duration_label(totalEst) : "0m") total)",
            "- **Unestimated Open Leaves:** \(unestimatedOpen)",
            ""
        ]
        if !groupOrder.isEmpty {
            lines.append("| Group | Open | Remaining | Total | Unestimated |")
            lines.append("| :--- | ---: | ---: | ---: | ---: |")
            for g in groupOrder {
                let st = groupStats[g] ?? (0, 0, 0, 0)
                let remLabel = st.remMin > 0 ? "~\(format_plan_duration_label(st.remMin))" : "0m"
                let totLabel = st.totalMin > 0 ? "~\(format_plan_duration_label(st.totalMin))" : "0m"
                lines.append("| \(g) | \(st.openCount) | \(remLabel) | \(totLabel) | \(st.unestimated) |")
            }
        }
        return (true, plan.title, lines.joined(separator: "\n"), "")
    }

    func addTaskGroup(projectPath: String, titleQuery: String, groupName: String, body: String, byAI: String) -> (ok: Bool, title: String, detail: String, changes: [ActionChangeItem]) {
        let now = Date()
        var result: (Bool, String, String, [ActionChangeItem]) = (false, titleQuery, "plan not found", [])
        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: projectPath, query: titleQuery) else {
                let label = titleQuery.isEmpty ? "active plan" : titleQuery
                result = (false, label, "plan not found: '\(label)'", [])
                return
            }
            let plan = _plans[idx]
            let normalizedBody = normalizePlanTaskPrefixes(in: body)
            let checkRx = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s*\[([ xX✓]?)\]\s*(.+)$"#)
            let bulletRx = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s+(.+)$"#)
            var taskLines: [String] = []
            for rawLine in normalizedBody.components(separatedBy: "\n") {
                let t = rawLine.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { continue }
                let ns = t as NSString
                if checkRx.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) != nil {
                    taskLines.append(t)
                } else if let bm = bulletRx.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) {
                    taskLines.append("- [ ] \(ns.substring(with: bm.range(at: 1)).trimmingCharacters(in: .whitespaces))")
                } else {
                    taskLines.append("- [ ] \(t)")
                }
            }
            guard !groupName.trimmingCharacters(in: .whitespaces).isEmpty || !taskLines.isEmpty else {
                result = (false, plan.title, "group name or task lines required", [])
                return
            }
            var lines = plan.content.components(separatedBy: "\n")
            if taskLines.isEmpty {
                if findGroupHeadingIndex(in: lines, groupName: groupName) == nil {
                    if !lines.isEmpty && !lines.last!.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
                    lines.append("### \(groupName)")
                }
            } else {
                insertLinesInGroup(&lines, groupName: groupName, newLines: taskLines)
            }
            let finalContent = lines.joined(separator: "\n")
            _plans[idx].content = finalContent
            _plans[idx].tasks = syncTasksFromContent(finalContent, existing: plan.tasks, now: now, defaultAI: byAI)
            if !byAI.isEmpty { _plans[idx].authorAI = byAI }
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: projectPath)
            _selectedByProject[projectPath] = plan.relPath
            saveStateLocked()
            let detail = "group '\(groupName)' · +\(taskLines.count) task(s) · \(_plans[idx].doneCount)/\(_plans[idx].tasks.count)"
            result = (true, plan.title, detail, [ActionChangeItem(label: groupName, before: "", after: clipSnippet(taskLines.joined(separator: "\n")))])
        }
        if result.0 { notifyChange() }
        return result
    }

    func applyTaskOps(projectPath: String, titleQuery: String, body: String, byAI: String) -> (ok: Bool, title: String, detail: String, changes: [ActionChangeItem]) {
        let now = Date()
        var result: (Bool, String, String, [ActionChangeItem]) = (false, titleQuery, "plan not found", [])
        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: projectPath, query: titleQuery) else {
                let label = titleQuery.isEmpty ? "active plan" : titleQuery
                result = (false, label, "plan not found: '\(label)'", [])
                return
            }
            let plan = _plans[idx]
            var lines = plan.content.components(separatedBy: "\n")
            var currentGroup = ""
            var logLines: [String] = []
            var applied = 0
            var errs: [String] = []

            let rawOps = body.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }

            for raw in rawOps {
                let lowRaw = raw.lowercased()
                if lowRaw == "done-all" || lowRaw == "check-all" {
                    let cbs = parsePlanCheckboxLines(from: lines.joined(separator: "\n"))
                    for cb in cbs where !cb.done {
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: true, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        applied += 1
                    }
                    logLines.append("done-all (\(cbs.count))")
                    continue
                }
                if lowRaw == "todo-all" || lowRaw == "uncheck-all" {
                    let cbs = parsePlanCheckboxLines(from: lines.joined(separator: "\n"))
                    for cb in cbs where cb.done {
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: false, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        applied += 1
                    }
                    logLines.append("todo-all (\(cbs.count))")
                    continue
                }

                guard let colon = raw.firstIndex(of: ":") else {
                    let spec = parseInlineTaskSpec(raw)
                    let lineToAdd = renderIndentedCheckboxLine(indentLevel: 0, done: spec.done, title: spec.title, estimatedMinutes: spec.estimatedMinutes, note: spec.note)
                    insertLinesInGroup(&lines, groupName: currentGroup, newLines: [lineToAdd])
                    logLines.append("+ \(spec.title)")
                    applied += 1
                    continue
                }
                let verb = String(raw[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let arg = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                let cbs = parsePlanCheckboxLines(from: lines.joined(separator: "\n"))

                switch verb {
                case "done", "check", "tick", "cocher":
                    let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    let refSpec = parts.first ?? arg
                    let customNote: String? = parts.count >= 2 ? parts[1] : nil
                    let hits = resolveTaskIndices(in: cbs, rawRefs: refSpec)
                    if hits.isEmpty { errs.append("no match for \(verb): \(arg)"); continue }
                    var touched = Set<Int>()
                    for ti in hits {
                        let cb = cbs[ti]
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: true, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: customNote ?? cb.note)
                        touched.insert(cb.lineIndex)
                        applied += 1
                    }
                    _ = syncParentStates(lines: &lines, modifiedLineIndices: touched)
                    logLines.append("✓ \(refSpec) (\(hits.count))")

                case "todo", "uncheck", "untick", "decocher":
                    let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    let refSpec = parts.first ?? arg
                    let customNote: String? = parts.count >= 2 ? parts[1] : nil
                    let hits = resolveTaskIndices(in: cbs, rawRefs: refSpec)
                    if hits.isEmpty { errs.append("no match for \(verb): \(arg)"); continue }
                    var touched = Set<Int>()
                    for ti in hits {
                        let cb = cbs[ti]
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: false, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: customNote ?? cb.note)
                        touched.insert(cb.lineIndex)
                        applied += 1
                    }
                    _ = syncParentStates(lines: &lines, modifiedLineIndices: touched)
                    logLines.append("○ \(refSpec) (\(hits.count))")

                case "done-tree", "check-tree":
                    let hits = resolveTaskIndices(in: cbs, rawRefs: arg, includeSubtrees: true)
                    if hits.isEmpty { errs.append("no match for \(verb): \(arg)"); continue }
                    var touched = Set<Int>()
                    for ti in hits {
                        let cb = cbs[ti]
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: true, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        touched.insert(cb.lineIndex)
                        applied += 1
                    }
                    _ = syncParentStates(lines: &lines, modifiedLineIndices: touched)
                    logLines.append("✓* \(arg) (\(hits.count))")

                case "todo-tree", "uncheck-tree":
                    let hits = resolveTaskIndices(in: cbs, rawRefs: arg, includeSubtrees: true)
                    if hits.isEmpty { errs.append("no match for \(verb): \(arg)"); continue }
                    var touched = Set<Int>()
                    for ti in hits {
                        let cb = cbs[ti]
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: false, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        touched.insert(cb.lineIndex)
                        applied += 1
                    }
                    _ = syncParentStates(lines: &lines, modifiedLineIndices: touched)
                    logLines.append("○* \(arg) (\(hits.count))")

                case "toggle":
                    let hits = resolveTaskIndices(in: cbs, rawRefs: arg)
                    if hits.isEmpty { errs.append("no match for toggle: \(arg)"); continue }
                    var touched = Set<Int>()
                    for ti in hits {
                        let cb = cbs[ti]
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: !cb.done, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        touched.insert(cb.lineIndex)
                        applied += 1
                    }
                    _ = syncParentStates(lines: &lines, modifiedLineIndices: touched)
                    logLines.append("⇄ \(arg) (\(hits.count))")

                case "done-group":
                    let hits = resolveTaskIndices(in: cbs, rawRefs: "group:\(arg)")
                    if hits.isEmpty { errs.append("no tasks in group '\(arg)'"); continue }
                    for ti in hits {
                        let cb = cbs[ti]
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: true, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        applied += 1
                    }
                    logLines.append("✓ group:\(arg) (\(hits.count))")

                case "todo-group":
                    let hits = resolveTaskIndices(in: cbs, rawRefs: "group:\(arg)")
                    if hits.isEmpty { errs.append("no tasks in group '\(arg)'"); continue }
                    for ti in hits {
                        let cb = cbs[ti]
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: false, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        applied += 1
                    }
                    logLines.append("○ group:\(arg) (\(hits.count))")

                case "group", "groupe", "section":
                    currentGroup = arg
                    if !arg.isEmpty && findGroupHeadingIndex(in: lines, groupName: arg) == nil {
                        if !lines.isEmpty && !lines.last!.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
                        lines.append("### \(arg)")
                    }
                    logLines.append("# group: \(arg)")

                case "add", "ajouter":
                    let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    let spec = parseInlineTaskSpec(parts.first ?? "", fallbackNote: parts.count >= 2 ? parts[1] : "")
                    guard !spec.title.isEmpty else { errs.append("add needs a task title"); continue }
                    let lineToAdd = renderIndentedCheckboxLine(indentLevel: 0, done: spec.done, title: spec.title, estimatedMinutes: spec.estimatedMinutes, note: spec.note)
                    insertLinesInGroup(&lines, groupName: currentGroup, newLines: [lineToAdd])
                    logLines.append("+ \(spec.title)")
                    applied += 1

                case "sub", "child", "under", "sous":
                    let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard parts.count >= 2 else { errs.append("\(verb) needs `<parent_ref> | <title> [| note]`"); continue }
                    let hits = resolveTaskIndices(in: cbs, rawRefs: parts[0])
                    guard let pIdx = hits.first else { errs.append("no parent matched '\(parts[0])'"); continue }
                    let parent = cbs[pIdx]
                    let childIndent = min(5, parent.indentLevel + 1)
                    let subRange = subtreeRange(in: cbs, for: pIdx)
                    let insertAfterLine = cbs[subRange.upperBound].lineIndex
                    let spec = parseInlineTaskSpec(parts[1], fallbackNote: parts.count >= 3 ? parts[2] : "")
                    guard !spec.title.isEmpty else { errs.append("\(verb) needs a child title"); continue }
                    let newLine = renderIndentedCheckboxLine(indentLevel: childIndent, done: spec.done, title: spec.title, estimatedMinutes: spec.estimatedMinutes, note: spec.note)
                    lines.insert(newLine, at: insertAfterLine + 1)
                    if !spec.done && parent.done {
                        lines[parent.lineIndex] = renderCheckboxLine(prefix: parent.prefix, done: false, title: parent.title, estimatedMinutes: parent.estimatedMinutes, note: parent.note)
                    }
                    logLines.append("↳ under \(parent.hierarchicalId): \(spec.title)")
                    applied += 1

                case "after", "apres", "before", "avant":
                    let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard parts.count >= 2 else { errs.append("\(verb) needs `<ref> | <title> [| note]`"); continue }
                    let hits = resolveTaskIndices(in: cbs, rawRefs: parts[0])
                    guard let anchorIdx = hits.first else { errs.append("no anchor matched '\(parts[0])'"); continue }
                    let anchorCb = cbs[anchorIdx]
                    let spec = parseInlineTaskSpec(parts[1], fallbackNote: parts.count >= 3 ? parts[2] : "")
                    guard !spec.title.isEmpty else { errs.append("\(verb) needs a task title"); continue }
                    let newLine = renderIndentedCheckboxLine(indentLevel: anchorCb.indentLevel, done: spec.done, title: spec.title, estimatedMinutes: spec.estimatedMinutes, note: spec.note)
                    let isBefore = (verb == "before" || verb == "avant")
                    let insertPos = isBefore ? anchorCb.lineIndex : (cbs[subtreeRange(in: cbs, for: anchorIdx).upperBound].lineIndex + 1)
                    lines.insert(newLine, at: insertPos)
                    logLines.append("\(isBefore ? "↑" : "↓") \(anchorCb.hierarchicalId): \(spec.title)")
                    applied += 1

                case "indent", "outdent":
                    let hits = resolveTaskIndices(in: cbs, rawRefs: arg)
                    guard let targetIdx = hits.first else { errs.append("no match for \(verb): \(arg)"); continue }
                    let delta = (verb == "indent") ? 1 : -1
                    let range = subtreeRange(in: cbs, for: targetIdx)
                    for k in range {
                        let cb = cbs[k]
                        let nextLevel = max(0, min(5, cb.indentLevel + delta))
                        lines[cb.lineIndex] = renderIndentedCheckboxLine(indentLevel: nextLevel, done: cb.done, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        applied += 1
                    }
                    logLines.append("\(verb) \(cbs[targetIdx].hierarchicalId) (\(range.count))")

                case "move", "deplacer":
                    let arrowParts = arg.components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard arrowParts.count == 2 else { errs.append("move needs `<ref> -> <parent_ref|group:Name>`"); continue }
                    let srcHits = resolveTaskIndices(in: cbs, rawRefs: arrowParts[0])
                    guard let srcIdx = srcHits.first else { errs.append("no source matched '\(arrowParts[0])'"); continue }
                    let srcRange = subtreeRange(in: cbs, for: srcIdx)
                    let srcBaseIndent = cbs[srcIdx].indentLevel
                    let movingItems = srcRange.map { cbs[$0] }
                    let dstRaw = arrowParts[1]
                    let dstLow = dstRaw.lowercased()

                    if dstLow.hasPrefix("group:") || dstLow.hasPrefix("groupe:") {
                        let gName = String(dstRaw.dropFirst(dstRaw.firstIndex(of: ":")!.utf16Offset(in: dstRaw) + 1)).trimmingCharacters(in: .whitespaces)
                        for cb in movingItems.reversed() { lines.remove(at: cb.lineIndex) }
                        let renderedMoved = movingItems.map { cb in
                            let nextLevel = max(0, cb.indentLevel - srcBaseIndent)
                            return renderIndentedCheckboxLine(indentLevel: nextLevel, done: cb.done, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        }
                        insertLinesInGroup(&lines, groupName: gName, newLines: renderedMoved)
                        logLines.append("move \(cbs[srcIdx].hierarchicalId) -> group:\(gName)")
                        applied += movingItems.count
                    } else {
                        let dstHits = resolveTaskIndices(in: cbs, rawRefs: dstRaw)
                        guard let dstIdx = dstHits.first, !srcRange.contains(dstIdx) else {
                            errs.append("invalid move destination '\(dstRaw)'")
                            continue
                        }
                        let dstParent = cbs[dstIdx]
                        let dstSub = subtreeRange(in: cbs, for: dstIdx)
                        let dstLineCount = dstSub.upperBound
                        let insertAfterOriginalLine = cbs[dstLineCount].lineIndex
                        let removedBeforeTarget = movingItems.filter { $0.lineIndex <= insertAfterOriginalLine }.count
                        for cb in movingItems.reversed() { lines.remove(at: cb.lineIndex) }
                        let adjustedInsertPos = max(0, min(lines.count, insertAfterOriginalLine + 1 - removedBeforeTarget))
                        let newBaseIndent = min(5, dstParent.indentLevel + 1)
                        let renderedMoved = movingItems.map { cb in
                            let rel = max(0, cb.indentLevel - srcBaseIndent)
                            return renderIndentedCheckboxLine(indentLevel: min(5, newBaseIndent + rel), done: cb.done, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: cb.note)
                        }
                        lines.insert(contentsOf: renderedMoved, at: adjustedInsertPos)
                        logLines.append("move \(cbs[srcIdx].hierarchicalId) -> \(dstParent.hierarchicalId)")
                        applied += movingItems.count
                    }

                case "time", "est", "duration", "duree":
                    let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard parts.count >= 2 else { errs.append("\(verb) needs `<ref> | <45m|+15m|-10m|0>`"); continue }
                    let hits = resolveTaskIndices(in: cbs, rawRefs: parts[0])
                    if hits.isEmpty { errs.append("no match for \(verb): \(parts[0])"); continue }
                    let rawDur = parts[1].trimmingCharacters(in: .whitespaces).lowercased()
                    for ti in hits {
                        let cb = cbs[ti]
                        let nextMins: Int
                        if rawDur == "0" || rawDur == "clear" || rawDur == "none" {
                            nextMins = 0
                        } else if rawDur.hasPrefix("+"), let delta = parse_plan_duration_minutes(String(rawDur.dropFirst())) {
                            nextMins = max(0, cb.estimatedMinutes + delta)
                        } else if rawDur.hasPrefix("-"), let delta = parse_plan_duration_minutes(String(rawDur.dropFirst())) {
                            nextMins = max(0, cb.estimatedMinutes - delta)
                        } else if let absMins = parse_plan_duration_minutes(rawDur.replacingOccurrences(of: "~", with: "")) {
                            nextMins = absMins
                        } else {
                            errs.append("invalid duration '\(parts[1])'")
                            continue
                        }
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: cb.done, title: cb.title, estimatedMinutes: nextMins, note: cb.note)
                        applied += 1
                    }
                    logLines.append("⏱ \(parts[0]) -> \(parts[1])")

                case "note":
                    let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard parts.count >= 2 else { errs.append("note needs `<ref> | <text>`"); continue }
                    let hits = resolveTaskIndices(in: cbs, rawRefs: parts[0])
                    if hits.isEmpty { errs.append("no match for note: \(parts[0])"); continue }
                    for ti in hits {
                        let cb = cbs[ti]
                        lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: cb.done, title: cb.title, estimatedMinutes: cb.estimatedMinutes, note: parts[1])
                        applied += 1
                    }
                    logLines.append("note \(parts[0])")

                case "rename":
                    let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard parts.count >= 2 else { errs.append("rename needs `<ref> | <new title>`"); continue }
                    let hits = resolveTaskIndices(in: cbs, rawRefs: parts[0])
                    guard let ti = hits.first else { errs.append("no match for rename: \(parts[0])"); continue }
                    let cb = cbs[ti]
                    let durInfo = extract_plan_duration_from_title(parts[1])
                    let finalTitle = durInfo.clean_title.isEmpty ? parts[1] : durInfo.clean_title
                    let finalMins = durInfo.estimated_minutes > 0 ? durInfo.estimated_minutes : cb.estimatedMinutes
                    lines[cb.lineIndex] = renderCheckboxLine(prefix: cb.prefix, done: cb.done, title: finalTitle, estimatedMinutes: finalMins, note: cb.note)
                    logLines.append("rename \(parts[0]) -> \(finalTitle)")
                    applied += 1

                case "remove", "delete", "rm":
                    let hits = resolveTaskIndices(in: cbs, rawRefs: arg, includeSubtrees: arg.hasSuffix(".*"))
                    if hits.isEmpty { errs.append("no match for remove: \(arg)"); continue }
                    let uniqueLines = Array(Set(hits.map { cbs[$0].lineIndex })).sorted(by: >)
                    for ln in uniqueLines {
                        lines.remove(at: ln)
                        applied += 1
                    }
                    logLines.append("- \(arg) (\(uniqueLines.count))")

                default:
                    errs.append("unknown op '\(verb)'")
                }
            }

            if applied == 0 && !errs.isEmpty {
                result = (false, plan.title, errs.joined(separator: "; "), [])
                return
            }

            let finalContent = lines.joined(separator: "\n")
            _plans[idx].content = finalContent
            _plans[idx].tasks = syncTasksFromContent(finalContent, existing: plan.tasks, now: now, defaultAI: byAI)
            if !byAI.isEmpty { _plans[idx].authorAI = byAI }
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: projectPath)
            _selectedByProject[projectPath] = plan.relPath
            saveStateLocked()
            let prog = "\(_plans[idx].doneCount)/\(_plans[idx].tasks.count)"
            let errNote = errs.isEmpty ? "" : " · \(errs.count) skipped"
            let detail = "\(applied) op(s) · \(prog)\(errNote)"
            let summaryBody = (logLines + errs.map { "ERR: \($0)" }).joined(separator: "\n")
            result = (true, plan.title, detail, [ActionChangeItem(label: detail, before: "", after: clipSnippet(summaryBody))])
        }
        if result.0 { notifyChange() }
        return result
    }

    func updateDocumentDirect(planId: String, title: String?, content: String) {
        let now = Date()
        queue.sync {
            guard let idx = _plans.firstIndex(where: { $0.id == planId }) else { return }
            if let t = title {
                let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { _plans[idx].title = clean }
            }
            _plans[idx].content = content
            _plans[idx].tasks = syncTasksFromContent(content, existing: _plans[idx].tasks, now: now, defaultAI: "You")
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: _plans[idx].projectPath)
        }
    }

    private func findPlanIndexLocked(projectPath: String, query: String) -> Int? {
        _ = reloadProjectLocked(projectPath: projectPath)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            if let exact = _plans.firstIndex(where: {
                $0.projectPath == projectPath &&
                ($0.title.lowercased() == q || $0.relPath.lowercased() == q || ($0.relPath as NSString).deletingPathExtension.lowercased() == q)
            }) {
                return exact
            }
            if let partial = _plans.firstIndex(where: {
                $0.projectPath == projectPath &&
                ($0.title.lowercased().contains(q) || $0.relPath.lowercased().contains(q))
            }) {
                return partial
            }
            return nil
        }
        if let sel = _selectedByProject[projectPath],
           let selIdx = _plans.firstIndex(where: { $0.projectPath == projectPath && ($0.relPath == sel || $0.id == sel) }) {
            return selIdx
        }
        return _plans.indices
            .filter { _plans[$0].projectPath == projectPath && !_plans[$0].isArchived }
            .sorted { _plans[$0].updatedAt > _plans[$1].updatedAt }
            .first
            ?? _plans.indices.filter { _plans[$0].projectPath == projectPath }.sorted { _plans[$0].updatedAt > _plans[$1].updatedAt }.first
    }

    func editPlan(
        projectPath: String,
        titleQuery: String,
        pairs: [(old: String, new: String)],
        byAI: String
    ) -> (ok: Bool, title: String, info: String, changes: [ActionChangeItem]) {
        let now = Date()
        var result: (Bool, String, String, [ActionChangeItem]) = (false, titleQuery, "plan not found", [])
        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: projectPath, query: titleQuery) else {
                let targetLabel = titleQuery.isEmpty ? "active plan" : titleQuery
                result = (false, targetLabel, "plan not found: '\(targetLabel)'", [])
                return
            }
            let plan = _plans[idx]
            let (updated, modeInfo, changes) = applyReplacePairs(existing: plan.content, pairs: pairs)
            guard let finalContent = updated else {
                result = (false, plan.title, modeInfo, changes)
                return
            }
            _plans[idx].content = finalContent
            _plans[idx].tasks = syncTasksFromContent(finalContent, existing: plan.tasks, now: now, defaultAI: byAI)
            if !byAI.isEmpty { _plans[idx].authorAI = byAI }
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: projectPath)
            _selectedByProject[projectPath] = plan.relPath
            saveStateLocked()
            result = (true, plan.title, modeInfo, changes)
        }
        if result.0 { notifyChange() }
        return result
    }

    func insertIntoPlan(
        projectPath: String,
        titleQuery: String,
        mode: String,
        anchor: String,
        body: String,
        byAI: String
    ) -> (ok: Bool, title: String, detail: String, changes: [ActionChangeItem]) {
        let now = Date()
        var result: (Bool, String, String, [ActionChangeItem]) = (false, titleQuery, "plan not found", [])
        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: projectPath, query: titleQuery) else {
                let targetLabel = titleQuery.isEmpty ? "active plan" : titleQuery
                result = (false, targetLabel, "plan not found: '\(targetLabel)'", [])
                return
            }
            let plan = _plans[idx]
            var finalContent = plan.content
            var detail = "appended"
            var change = ActionChangeItem(label: "Append", before: "", after: clipSnippet(body))

            if !anchor.isEmpty && (mode == "after" || mode == "before") {
                var lines = plan.content.components(separatedBy: "\n")
                let matches = lines.enumerated().filter { $0.element.contains(anchor) }.map { $0.offset }
                if matches.isEmpty {
                    result = (false, plan.title, "anchor not found: '\(anchor)'", [])
                    return
                }
                if matches.count > 1 {
                    result = (false, plan.title, "anchor ambiguous (\(matches.count) matches): '\(anchor)'", [])
                    return
                }
                let pos = matches[0]
                let anchorLine = lines[pos]
                let insertPos = (mode == "after") ? pos + 1 : pos
                lines.insert(contentsOf: body.components(separatedBy: "\n"), at: insertPos)
                finalContent = lines.joined(separator: "\n")
                detail = "\(mode) L\(pos + 1)"
                change = ActionChangeItem(label: detail, before: clipSnippet(anchorLine), after: clipSnippet(body))
            } else {
                finalContent = plan.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? body
                    : plan.content.trimmingCharacters(in: .newlines) + "\n\n" + body
            }

            _plans[idx].content = finalContent
            _plans[idx].tasks = syncTasksFromContent(finalContent, existing: plan.tasks, now: now, defaultAI: byAI)
            if !byAI.isEmpty { _plans[idx].authorAI = byAI }
            _plans[idx].updatedAt = now
            writePlanFileLocked(_plans[idx])
            invalidateProjectCacheLocked(projectPath: projectPath)
            _selectedByProject[projectPath] = plan.relPath
            saveStateLocked()
            result = (true, plan.title, detail, [change])
        }
        if result.0 { notifyChange() }
        return result
    }

    func toggleCheckboxLine(planId: String, lineIndex: Int) {
        let now = Date()
        var didChange = false
        queue.sync {
            guard let pIdx = _plans.firstIndex(where: { $0.id == planId }) else { return }
            var lines = _plans[pIdx].content.components(separatedBy: "\n")
            guard lineIndex >= 0 && lineIndex < lines.count else { return }
            let regex = try! NSRegularExpression(pattern: #"^(\s*(?:[-*+]|\d+[.)])\s*)\[([ xX✓]?)\](\s*.*)$"#)
            let prefixTaskRegex = try! NSRegularExpression(pattern: #"^(\s*)(?:[-*+]\s*)?(todo|task|done)\s*:\s*(.+)$"#, options: .caseInsensitive)
            let line = lines[lineIndex]
            let ns = line as NSString
            var toggledLine: String? = nil
            if let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let mark = ns.substring(with: m.range(at: 2))
                let nextDone = !(mark.lowercased() == "x" || mark == "✓")
                let prefix = ns.substring(with: m.range(at: 1))
                let suffix = ns.substring(with: m.range(at: 3))
                toggledLine = "\(prefix)[\(nextDone ? "x" : " ")]\(suffix)"
            } else if let pm = prefixTaskRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let indent = ns.substring(with: pm.range(at: 1))
                let kw = ns.substring(with: pm.range(at: 2)).lowercased()
                let title = ns.substring(with: pm.range(at: 3)).trimmingCharacters(in: .whitespaces)
                toggledLine = "\(indent)- [\(kw == "done" ? " " : "x")] \(title)"
            }
            if let newLine = toggledLine {
                lines[lineIndex] = newLine
                let newContent = lines.joined(separator: "\n")
                _plans[pIdx].content = newContent
                _plans[pIdx].tasks = syncTasksFromContent(newContent, existing: _plans[pIdx].tasks, now: now, defaultAI: "You")
                _plans[pIdx].updatedAt = now
                writePlanFileLocked(_plans[pIdx])
                invalidateProjectCacheLocked(projectPath: _plans[pIdx].projectPath)
                didChange = true
            }
        }
        if didChange { notifyChange() }
    }

    func deletePlan(planId: String) {
        queue.sync {
            if let found = _plans.first(where: { $0.id == planId }) {
                let dir = resolvePlansDirectoryLocked(projectPath: found.projectPath)
                let fileURL = dir.appendingPathComponent(found.relPath).standardizedFileURL
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try? FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
                }
                if _selectedByProject[found.projectPath] == found.relPath {
                    _selectedByProject.removeValue(forKey: found.projectPath)
                    saveStateLocked()
                }
                invalidateProjectCacheLocked(projectPath: found.projectPath)
            }
            _plans.removeAll { $0.id == planId }
        }
        notifyChange()
    }

    func matchingPlans(projectPath: String, query: String) -> [ProjectPlan] {
        return queue.sync {
            let list = reloadProjectLocked(projectPath: projectPath)
            var q = query.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
            if q.hasPrefix("./") { q = String(q.dropFirst(2)) }
            if q.isEmpty {
                if let sel = _selectedByProject[projectPath],
                   let found = list.first(where: { $0.relPath == sel || $0.id == sel }) {
                    return [found]
                }
                if let active = list.first(where: { !$0.isArchived }) ?? list.first {
                    return [active]
                }
                return []
            }
            let low = q.lowercased()
            if ["all", "tous", "*"].contains(low) {
                return list
            }
            let exact = list.filter {
                $0.title.lowercased() == low ||
                $0.relPath.lowercased() == low ||
                ($0.relPath as NSString).deletingPathExtension.lowercased() == low
            }
            if !exact.isEmpty { return exact }

            return list.filter {
                $0.title.lowercased().contains(low) ||
                $0.relPath.lowercased().contains(low) ||
                fnmatch(low, $0.relPath.lowercased(), 0) == 0
            }
        }
    }

    func buildPlanTreeText(projectPath: String, filter: String = "") -> String {
        let cleanFilter = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let ordered: [(plan: ProjectPlan, depth: Int)] = cleanFilter.isEmpty
            ? orderedHierarchyList(for: projectPath)
            : matchingPlans(projectPath: projectPath, query: cleanFilter).map { ($0, 0) }
        let activeId = activePlan(for: projectPath)?.id
        let loc = displayLocation(for: projectPath)
        if ordered.isEmpty {
            return "\(loc)/\n  (no goals created yet)"
        }
        var lines: [String] = ["\(loc)/"]
        for item in ordered {
            let p = item.plan
            let indent = String(repeating: "  ", count: item.depth)
            let marker = (p.id == activeId) ? "* " : "  "
            let ownProg = p.tasks.isEmpty ? "" : " [\(p.doneCount)/\(p.tasks.count)]"
            let rolled = rolledUpStats(for: p, in: projectPath)
            let treeNote: String
            if rolled.subGoalCount > 0 {
                let remStr = rolled.remainingMinutes > 0 ? " · ~\(format_plan_duration_label(rolled.remainingMinutes)) left" : ""
                treeNote = " (tree: \(rolled.done)/\(rolled.total)\(remStr) · \(rolled.subGoalCount) sub)"
            } else {
                treeNote = p.remainingMinutes > 0 ? " (~\(format_plan_duration_label(p.remainingMinutes)) left)" : ""
            }
            let author = p.authorAI.isEmpty ? "" : " · by \(p.authorAI)"
            lines.append("\(marker)\(indent)- \(p.relPath) - \"\(p.title)\"\(ownProg)\(treeNote)\(author)")
        }
        return lines.joined(separator: "\n")
    }

    func searchPlans(projectPath: String, pattern: String) -> (ok: Bool, matchCount: Int, planCount: Int, payload: String, error: String) {
        let q = stripSurroundingQuotes(pattern.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else {
            return (false, 0, 0, "", "empty plan search query")
        }
        let regex = (try? NSRegularExpression(pattern: q, options: [.caseInsensitive]))
            ?? (try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: q), options: [.caseInsensitive]))
        guard let rx = regex else {
            return (false, 0, 0, "", "invalid search pattern: '\(q)'")
        }

        let list = plans(for: projectPath)
        var blocks: [String] = []
        var totalMatches = 0
        for p in list {
            let lines = p.content.components(separatedBy: "\n")
            var hitLines: [String] = []
            for (idx, line) in lines.enumerated() {
                let ns = line as NSString
                if rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                    hitLines.append("> L\(idx + 1): \(line)")
                    totalMatches += 1
                }
            }
            if !hitLines.isEmpty {
                blocks.append("## \(p.relPath) (\(p.title))\n```markdown\n\(hitLines.prefix(16).joined(separator: "\n"))\n```")
            }
        }
        guard !blocks.isEmpty else {
            return (false, 0, 0, "", "no plans matched '\(q)'")
        }
        let payload = """
        # GOAL SEARCH RESULTS: `\(q)` (\(totalMatches) matches across \(blocks.count) goal(s))
        Source: dump-src

        \(blocks.joined(separator: "\n\n"))
        """
        return (true, totalMatches, blocks.count, payload, "")
    }

    func movePlan(projectPath: String, oldQuery: String, newRaw: String) -> (ok: Bool, oldRel: String, newRel: String, error: String?) {
        let stdProject = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        var outcome: (Bool, String, String, String?) = (false, oldQuery, newRaw, "plan not found")

        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: stdProject, query: oldQuery) else {
                outcome = (false, oldQuery, newRaw, "plan not found: '\(oldQuery)'")
                return
            }
            var plan = _plans[idx]
            let dir = resolvePlansDirectoryLocked(projectPath: stdProject)

            var cleanNew = newRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
            if cleanNew.hasPrefix("./") { cleanNew = String(cleanNew.dropFirst(2)) }
            guard !cleanNew.isEmpty, !cleanNew.hasPrefix("/"), !cleanNew.components(separatedBy: "/").contains("..") else {
                outcome = (false, plan.relPath, newRaw, "invalid target plan path: '\(newRaw)'")
                return
            }
            let ext = (cleanNew as NSString).pathExtension.lowercased()
            if ext.isEmpty {
                cleanNew += ".md"
            } else if ext != "md" {
                cleanNew = (cleanNew as NSString).deletingPathExtension + ".md"
            }

            let oldURL = dir.appendingPathComponent(plan.relPath).standardizedFileURL
            let newURL = dir.appendingPathComponent(cleanNew).standardizedFileURL
            let dirStd = dir.standardizedFileURL
            guard newURL.path.hasPrefix(dirStd.path + "/") else {
                outcome = (false, plan.relPath, cleanNew, "target escapes plans folder")
                return
            }
            if FileManager.default.fileExists(atPath: newURL.path) && oldURL != newURL {
                outcome = (false, plan.relPath, cleanNew, "destination already exists: \(cleanNew)")
                return
            }

            do {
                try FileManager.default.createDirectory(at: newURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let gitRoot = findGitRoot(from: dir)
                var movedWithGit = false
                if FileManager.default.fileExists(atPath: gitRoot.appendingPathComponent(".git").path) &&
                    oldURL.path.hasPrefix(gitRoot.path + "/") && newURL.path.hasPrefix(gitRoot.path + "/") {
                    let relOldGit = String(oldURL.path.dropFirst(gitRoot.path.count + 1))
                    let relNewGit = String(newURL.path.dropFirst(gitRoot.path.count + 1))
                    let (gCode, _, _) = runGit(root: gitRoot, args: ["mv", relOldGit, relNewGit])
                    movedWithGit = (gCode == 0)
                }
                if !movedWithGit && oldURL != newURL {
                    try FileManager.default.moveItem(at: oldURL, to: newURL)
                }

                let oldTitleSlug = slugifyPlanFilename(plan.title)
                let oldStem = (plan.relPath as NSString).deletingPathExtension
                if plan.title == oldStem || slugifyPlanFilename(plan.title) == oldTitleSlug {
                    plan.title = (cleanNew as NSString).deletingPathExtension.components(separatedBy: "/").last ?? plan.title
                }
                let oldRel = plan.relPath
                plan.relPath = cleanNew
                plan.updatedAt = Date()
                writePlanFileLocked(ProjectPlan(
                    id: planId(projectPath: stdProject, relPath: cleanNew),
                    projectPath: stdProject,
                    relPath: cleanNew,
                    parentRelPath: plan.parentRelPath,
                    title: plan.title,
                    goal: plan.goal,
                    content: plan.content,
                    authorAI: plan.authorAI,
                    createdAt: plan.createdAt,
                    updatedAt: plan.updatedAt,
                    tasks: plan.tasks,
                    isArchived: plan.isArchived
                ))
                for i in _plans.indices where _plans[i].projectPath == stdProject && _plans[i].parentRelPath == oldRel {
                    _plans[i].parentRelPath = cleanNew
                    writePlanFileLocked(_plans[i])
                }
                if _selectedByProject[stdProject] == oldRel || _selectedByProject[stdProject] == plan.id {
                    _selectedByProject[stdProject] = cleanNew
                    saveStateLocked()
                }
                _ = reloadProjectLocked(projectPath: stdProject)
                outcome = (true, oldRel, cleanNew, nil)
            } catch {
                outcome = (false, plan.relPath, cleanNew, "move failed: \(error.localizedDescription)")
            }
        }

        if outcome.0 { notifyChange() }
        return outcome
    }

    func deletePlanByQuery(projectPath: String, query: String) -> (ok: Bool, rel: String, title: String, error: String?) {
        let stdProject = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        var outcome: (Bool, String, String, String?) = (false, query, query, "plan not found")

        queue.sync {
            guard let idx = findPlanIndexLocked(projectPath: stdProject, query: query) else {
                let label = query.isEmpty ? "active plan" : query
                outcome = (false, label, label, "plan not found: '\(label)'")
                return
            }
            let found = _plans[idx]
            let dir = resolvePlansDirectoryLocked(projectPath: stdProject)
            let fileURL = dir.appendingPathComponent(found.relPath).standardizedFileURL
            if FileManager.default.fileExists(atPath: fileURL.path) {
                do {
                    try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
                } catch {
                    outcome = (false, found.relPath, found.title, "delete failed: \(error.localizedDescription)")
                    return
                }
            }
            if _selectedByProject[stdProject] == found.relPath || _selectedByProject[stdProject] == found.id {
                _selectedByProject.removeValue(forKey: stdProject)
                saveStateLocked()
            }
            _ = reloadProjectLocked(projectPath: stdProject)
            outcome = (true, found.relPath, found.title, nil)
        }

        if outcome.0 { notifyChange() }
        return outcome
    }

    func exportPlanForAI(_ plan: ProjectPlan, deep: Bool = false) -> String {
        var visited = Set<String>()
        return exportPlanRecursive(plan, deep: deep, visited: &visited)
    }

    private func exportPlanRecursive(_ plan: ProjectPlan, deep: Bool, visited: inout Set<String>) -> String {
        visited.insert(plan.relPath.lowercased())
        var lines: [String] = [
            "# GOAL: \(plan.title) (`\(plan.relPath)`)",
            "Source: dump-src"
        ]
        let ancestors = ancestorPlans(of: plan, in: plan.projectPath)
        if !ancestors.isEmpty {
            let trail = (ancestors.map { $0.title } + [plan.title]).joined(separator: " › ")
            lines.append("Path: \(trail)")
        }
        if !plan.authorAI.isEmpty {
            lines.append("Last updated by: \(plan.authorAI)")
        }
        lines.append("")
        if !plan.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append(plan.content.trimmingCharacters(in: .newlines))
        }
        lines.append("")
        let children = childPlans(of: plan, in: plan.projectPath)
        if !children.isEmpty {
            let rolled = rolledUpStats(for: plan, in: plan.projectPath)
            let remAll = rolled.remainingMinutes > 0 ? " · ~\(format_plan_duration_label(rolled.remainingMinutes)) left" : ""
            lines.append("### Sub-Goals (\(children.count) direct · tree total \(rolled.done)/\(rolled.total)\(remAll))")
            for ch in children {
                let chRolled = rolledUpStats(for: ch, in: plan.projectPath)
                let remCh = chRolled.remainingMinutes > 0 ? " · ~\(format_plan_duration_label(chRolled.remainingMinutes)) left" : ""
                let nestedTag = chRolled.subGoalCount > 0 ? " · \(chRolled.subGoalCount) sub-goal(s)" : ""
                lines.append("- **\(ch.title)** (`\(ch.relPath)`) · `\(chRolled.done)/\(chRolled.total)`\(remCh)\(nestedTag)")
            }
            lines.append("")
        }
        if !plan.tasks.isEmpty {
            let rem_str = plan.remainingMinutes > 0 ? " · ~\(format_plan_duration_label(plan.remainingMinutes)) left" : ""
            lines.append("### Task Index (\(plan.doneCount)/\(plan.tasks.count) done\(rem_str))")
            var groupOrder: [String] = []
            var groupStats: [String: (done: Int, total: Int)] = [:]
            for t in plan.tasks {
                let g = t.group.isEmpty ? "Ungrouped" : t.group
                if groupStats[g] == nil { groupOrder.append(g) }
                let cur = groupStats[g] ?? (0, 0)
                groupStats[g] = (cur.done + (t.done ? 1 : 0), cur.total + 1)
            }
            if groupOrder.count > 1 || (groupOrder.first != "Ungrouped") {
                let gSummary = groupOrder.map { g in
                    let st = groupStats[g] ?? (0, 0)
                    return "**\(g):** \(st.done)/\(st.total)"
                }.joined(separator: " · ")
                lines.append(gSummary)
            }
            for idx in plan.tasks.indices {
                let t = plan.tasks[idx]
                let indent_pad = plan_indent_tabs(t.indentLevel)
                let childStats = plan.directChildStats(of: idx)
                let childBadge = childStats.total > 0 ? " `(\(childStats.done)/\(childStats.total))`" : ""
                let effMin = plan.effectiveRemainingMinutes(at: idx)
                let durVal = t.estimatedMinutes > 0 ? t.estimatedMinutes : effMin
                let dur_tag = durVal > 0 ? " `~\(format_plan_duration_label(durVal))`" : ""
                let gTag = t.group.isEmpty ? "" : " *[\(t.group)]*"
                let noteTag = t.note.isEmpty ? "" : " — \(t.note)"
                lines.append("\(indent_pad)- `\(t.id)` [\(t.done ? "x" : " ")] \(t.title)\(childBadge)\(dur_tag)\(gTag)\(noteTag)")
            }
            lines.append("")
        }
        lines.append("> Goal v3 actions (also `@@plan-*`; target `1`, `1.1`, `1.1.1`, `1.*`, `leaves`, `next`, `group:<Name>`, `all`): `## @@goal-check: \(plan.title) | 1.1, 1.2 [#cascade]`, `## @@goal-uncheck`, `## @@goal-toggle`, `## @@goal-add: \(plan.title) | <parent_id|group:Name> | <Task ~dur>`, `## @@goal-tasks: \(plan.title)` (`done:`, `todo:`, `toggle:`, `done-tree:`, `sub:`, `after:`, `before:`, `indent:`, `outdent:`, `move:`, `time:`, `note:`, `rename:`, `remove:`), `## @@goal-next`, `## @@goal-schedule`, `## @@goal-unschedule`, `## @@goal-remind`, `## @@goal-sync`, `## @@goal-time-report`.")
        lines.append("> Hierarchy & structural actions: `## @@goal-child: \(plan.title) | <Child Title>`, `## @@goal-link: <Parent> -> <Child>`, `## @@goal-unlink: <Child>`, `## @@goal: \(plan.title)` (`#append`, `#parent=<Title>`), `## @@goal-replace`, `## @@goal-insert`, `## @@goal-move`, `## @@goal-delete`, `## @@goal-tree`, `## @@goal-read: \(plan.title) [#deep]`, `## @@goal-search: <query>`.")
        lines.append("> Visual blocks supported inside goals: ```` ```chart ```` JSON (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`), ```` ```mermaid ```` (`flowchart` with `subgraph`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`), `> [!NOTE]`/`[!TIP]`/`[!WARNING]`/`[!IDEA]` callouts, Markdown tables, and tab-indented `- [ ]` checkboxes.")
        if deep {
            for ch in children where !visited.contains(ch.relPath.lowercased()) {
                lines.append("")
                lines.append("======================================================================")
                lines.append(exportPlanRecursive(ch, deep: true, visited: &visited))
            }
        }
        return lines.joined(separator: "\n")
    }

    func exportPlansBundleForAI(_ plans: [ProjectPlan], deep: Bool = false) -> String {
        if plans.count == 1, let first = plans.first {
            return exportPlanForAI(first, deep: deep)
        }
        var chunks: [String] = ["# GOALS DUMP (\(plans.count) goals)", "Source: dump-src", ""]
        for p in plans {
            chunks.append("======================================================================")
            chunks.append("GOAL: \(p.title) (\(p.relPath))")
            chunks.append("======================================================================")
            chunks.append(p.content.trimmingCharacters(in: .newlines))
            chunks.append("")
        }
        chunks.append("> Manage goals with `## @@goal-tree`, `## @@goal-read`, `## @@goal-next`, `## @@goal-search`, `## @@goal: <Title>`, `## @@goal-check`, `## @@goal-toggle`, `## @@goal-add`, `## @@goal-tasks`, `## @@goal-schedule`, `## @@goal-unschedule`, `## @@goal-remind`, `## @@goal-sync`, `## @@goal-time-report`.")
        chunks.append("> Goals natively render ```` ```chart ```` (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`) and ```` ```mermaid ```` (`flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`).")
        return chunks.joined(separator: "\n")
    }
}
