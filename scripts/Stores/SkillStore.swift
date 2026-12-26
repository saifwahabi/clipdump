import Foundation

struct SkillItem: Equatable {
    let id: String
    let relPath: String
    let folder: String
    let fileName: String
    let name: String
    let description: String
    let language: String
    let tags: [String]
    let body: String
    let rawContent: String
    var isActive: Bool
    let fileURL: URL

    var estimatedTokens: Int {
        return max(1, rawContent.count / 4)
    }
}

final class SkillStore {
    static let shared = SkillStore()

    let skillsRoot: URL
    private let stateFileURL: URL
    private let queue = DispatchQueue(label: "clipboard-router.skills")
    private(set) var skills: [SkillItem] = []
    private(set) var folders: [String] = []
    private var activeMap: [String: Bool] = [:]

    init() {
        self.skillsRoot = appSupportDirectory().appendingPathComponent("skills", isDirectory: true)
        self.stateFileURL = appSupportDirectory().appendingPathComponent("skills-state.json")
        try? FileManager.default.createDirectory(at: skillsRoot, withIntermediateDirectories: true)
        loadState()
        reload(notify: false)
    }

    private func loadState() {
        guard FileManager.default.fileExists(atPath: stateFileURL.path),
              let data = try? Data(contentsOf: stateFileURL),
              let decoded = try? JSONDecoder().decode([String: Bool].self, from: data) else {
            activeMap = [:]
            return
        }
        activeMap = decoded
    }

    private func saveState() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(activeMap) {
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }

    func resolveSkillPath(_ rawPath: String) -> (resolved: URL, rel: String)? {
        var clean = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
        if clean.hasPrefix("skills/") { clean = String(clean.dropFirst(7)) }
        guard !clean.isEmpty, !clean.hasPrefix("/"), !clean.contains("\t"), !clean.contains("\n") else { return nil }
        let parts = clean.components(separatedBy: "/").filter { !$0.isEmpty }
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(where: { $0.hasPrefix(".") }) else { return nil }

        var rel = parts.joined(separator: "/")
        let ext = (rel as NSString).pathExtension.lowercased()
        if ext.isEmpty {
            rel += ".md"
        } else if !["md", "txt"].contains(ext) {
            rel = (rel as NSString).deletingPathExtension + ".md"
        }

        let target = skillsRoot.appendingPathComponent(rel).standardizedFileURL
        let rootStd = skillsRoot.standardizedFileURL
        guard target.path.hasPrefix(rootStd.path + "/") else { return nil }
        return (target, rel)
    }

    func parseFrontmatter(_ raw: String) -> (name: String?, description: String?, language: String?, tags: [String], activeDefault: Bool?, body: String) {
        let normalized = normalizeText(raw)
        let lines = normalized.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (nil, nil, nil, [], nil, normalized)
        }

        var endIdx = -1
        for i in 1..<lines.count {
            if lines[i].trimmingCharacters(in: .whitespaces) == "---" {
                endIdx = i
                break
            }
        }
        guard endIdx > 0 else {
            return (nil, nil, nil, [], nil, normalized)
        }

        var name: String?
        var desc: String?
        var lang: String?
        var tags: [String] = []
        var activeDefault: Bool?

        for i in 1..<endIdx {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colonIdx)...])
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            switch key {
            case "name", "title":
                if !val.isEmpty { name = val }
            case "description", "desc":
                if !val.isEmpty { desc = val }
            case "language", "lang":
                if !val.isEmpty { lang = val.lowercased() }
            case "active", "enabled":
                activeDefault = ["true", "yes", "1", "oui"].contains(val.lowercased())
            case "tags":
                let stripped = val.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                tags = stripped.components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' #")) }
                    .filter { !$0.isEmpty }
            default:
                break
            }
        }

        let body = lines[(endIdx + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
        return (name, desc, lang, tags, activeDefault, body)
    }

    func serializeSkill(name: String, description: String, language: String, tags: [String], body: String) -> String {
        let tagList = tags.isEmpty ? "[]" : "[\(tags.joined(separator: ", "))]"
        let cleanBody = body.trimmingCharacters(in: .newlines)
        return """
        ---
        name: \(name)
        description: \(description)
        language: \(language)
        tags: \(tagList)
        ---

        \(cleanBody)
        """ + "\n"
    }

    func reload(notify: Bool = true) {
        queue.sync {
            try? FileManager.default.createDirectory(at: skillsRoot, withIntermediateDirectories: true)
            let rootPath = skillsRoot.standardizedFileURL.path
            var discoveredSkills: [SkillItem] = []
            var discoveredFolders = Set<String>()

            if let enumerator = FileManager.default.enumerator(
                at: skillsRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                while let url = enumerator.nextObject() as? URL {
                    let std = url.standardizedFileURL
                    guard std.path.hasPrefix(rootPath + "/") else { continue }
                    let rel = String(std.path.dropFirst(rootPath.count + 1))
                    let isDir = (try? std.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false

                    if isDir {
                        discoveredFolders.insert(rel)
                        continue
                    }

                    let ext = std.pathExtension.lowercased()
                    guard ["md", "txt"].contains(ext),
                          let raw = try? String(contentsOf: std, encoding: .utf8) else { continue }

                    let parsed = parseFrontmatter(raw)
                    let parts = rel.components(separatedBy: "/")
                    let folder = parts.count > 1 ? parts.dropLast().joined(separator: "/") : "general"
                    if parts.count > 1 {
                        discoveredFolders.insert(folder)
                    }
                    let fileName = std.lastPathComponent
                    let stem = std.deletingPathExtension().lastPathComponent
                    let displayName = parsed.name ?? stem
                    let fallbackDesc = parsed.body
                        .components(separatedBy: "\n")
                        .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#*-> ")) }
                        .first { !$0.isEmpty } ?? ""
                    let displayDesc = parsed.description ?? String(fallbackDesc.prefix(120))
                    let isActive = activeMap[rel] ?? (parsed.activeDefault ?? true)

                    discoveredSkills.append(SkillItem(
                        id: rel,
                        relPath: rel,
                        folder: folder,
                        fileName: fileName,
                        name: displayName,
                        description: displayDesc,
                        language: parsed.language ?? "all",
                        tags: parsed.tags,
                        body: parsed.body,
                        rawContent: raw,
                        isActive: isActive,
                        fileURL: std
                    ))
                }
            }

            self.folders = discoveredFolders.sorted { $0.lowercased() < $1.lowercased() }
            self.skills = discoveredSkills.sorted {
                if $0.folder != $1.folder {
                    return $0.folder.lowercased() < $1.folder.lowercased()
                }
                return $0.name.lowercased() < $1.name.lowercased()
            }
        }

        if notify {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .routerSkillsDidChange, object: nil)
            }
        }
    }

    var activeSkills: [SkillItem] {
        return skills.filter { $0.isActive }
    }

    func setActive(_ relPath: String, _ active: Bool) {
        queue.sync {
            activeMap[relPath] = active
            saveState()
            if let idx = skills.firstIndex(where: { $0.relPath == relPath }) {
                skills[idx].isActive = active
            }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerSkillsDidChange, object: nil)
        }
    }

    func setFolderActive(_ folder: String, _ active: Bool) {
        queue.sync {
            for idx in skills.indices where skills[idx].folder == folder {
                let rel = skills[idx].relPath
                activeMap[rel] = active
                skills[idx].isActive = active
            }
            saveState()
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerSkillsDidChange, object: nil)
        }
    }

    func renameStateKey(from oldRel: String, to newRel: String) {
        queue.sync {
            if let val = activeMap.removeValue(forKey: oldRel) {
                activeMap[newRel] = val
                saveState()
            }
        }
    }

    @discardableResult
    func createFolder(_ folderName: String) -> Bool {
        let clean = folderName.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ \t\n"))
        guard !clean.isEmpty, !clean.contains(".."), !clean.hasPrefix(".") else { return false }
        let dirURL = skillsRoot.appendingPathComponent(clean, isDirectory: true).standardizedFileURL
        guard dirURL.path.hasPrefix(skillsRoot.standardizedFileURL.path + "/") else { return false }
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            reload()
            return true
        } catch {
            return false
        }
    }

    func matchingSkills(for query: String) -> [SkillItem] {
        var q = query.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        if q.hasPrefix("./") { q = String(q.dropFirst(2)) }
        if q.hasPrefix("skills/") { q = String(q.dropFirst(7)) }
        guard !q.isEmpty else { return skills }

        if q.lowercased() == "active" || q.lowercased() == "actifs" {
            return activeSkills
        }

        if q.hasPrefix("#") || q.hasPrefix("@") {
            let tagQ = q.replacingOccurrences(of: "^[#@]+", with: "", options: .regularExpression).lowercased()
            return skills.filter { s in
                s.tags.contains { $0.lowercased() == tagQ } || s.folder.lowercased() == tagQ
            }
        }

        let dirPrefix = q.hasSuffix("/") ? q : q + "/"
        let folderHits = skills.filter { $0.folder.lowercased() == q.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() || $0.relPath.lowercased().hasPrefix(dirPrefix.lowercased()) }
        if !folderHits.isEmpty { return folderHits }

        if let resolved = resolveSkillPath(q),
           let exact = skills.first(where: { $0.relPath.lowercased() == resolved.rel.lowercased() }) {
            return [exact]
        }

        let low = q.lowercased()
        return skills.filter {
            $0.relPath.lowercased().contains(low) ||
            $0.name.lowercased().contains(low) ||
            $0.description.lowercased().contains(low) ||
            fnmatch(low, $0.relPath.lowercased(), 0) == 0
        }
    }

    func buildSkillTreeText(filter: String = "") -> String {
        let list = filter.isEmpty ? skills : matchingSkills(for: filter)
        if list.isEmpty && folders.isEmpty {
            return "(no skills created yet)"
        }
        var lines: [String] = []
        let grouped = Dictionary(grouping: list, by: { $0.folder })
        let allFolderNames = Set(grouped.keys).union(filter.isEmpty ? Set(folders) : []).sorted()
        for folder in allFolderNames {
            lines.append("\(folder)/")
            let items = grouped[folder] ?? []
            if items.isEmpty {
                lines.append("  (empty)")
            } else {
                for s in items {
                    let state = s.isActive ? "ACTIVE" : "OFF"
                    let desc = s.description.isEmpty ? "" : " - \(s.description)"
                    lines.append("  - [\(state)] \(s.relPath) (\(s.name))\(desc)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    func buildManagerPrompt() -> String {
        let active = activeSkills
        let catalogLines: String = active.isEmpty
            ? L10n.t("  (No active skills yet - create one with `## @@skill-create: <folder>/<name>.md`)", "  (Aucune compétence active - créez-en une avec `## @@skill-create: <dossier>/<nom>.md`)")
            : active.map { s in
                let desc = s.description.isEmpty ? s.name : s.description
                return "- `\(s.relPath)` - **\(s.name)**: \(desc)"
            }.joined(separator: "\n")

        if L10n.isFrench {
            return """
            # GESTIONNAIRE CLIP DUMP & ROUTEUR D'ACTIONS (@@)

            Tu es connecté à **Clip Dump** (routeur macOS natif par Saif Wahabi). Émets tes actions au niveau racine avec `## @@<action>: <cible>` (séparées par une ligne vide ; jamais dans un bloc de code sauf si c'est du texte exemple).

            ## 1. Fichiers, Code & Documentation
            - `## @@filetree[: <dossier> depth=<N>]` · `## @@grep: <motif> [in <chemin>]`
            - `## @@read: <chemin>` (`::outline`, `::Symbole`, `:L1-L50`, `::ocr` image, pages PDF)
            - `## @@full: <chemin>` · `## @@replace: <chemin>` (`remplacer ceci :` / `par ceci :`) · `## @@insert: <chemin> après <repère>`
            - `## @@move: <ancien> -> <nouveau>` · `## @@delete: <chemin>` · `## @@restore[: latest|<fichier>]` · `## @@docs: <sous-chemin>`

            ## 2. Commandes, Terminal & Git
            - `## @@command: <label|cmd> [#copy] [#quiet] [#steps] [#continue] [#allow-fail] [#timeout=N]` (`cwd:`, `runtime:`, `step: Label | cmd`, blocs `python3`/`node`/`swift`/`bash`) · `## @@terminal: <cmd>` · `## @@git: <status|diff|log|branch|add|commit|checkpoint "msg">`

            ## 3. Plans & Blocs Visuels
            - `## @@ai: <Nom>` · `## @@plan-tree` · `## @@plan-read[: <Titre|all>]` · `## @@plan-search: <motif>`
            - `## @@plan: <Titre>` (`#append`) · `## @@plan-check: [Titre] | <T1,T2..T5|group:Nom|all|q>` · `## @@plan-uncheck` · `## @@plan-group: [Titre] | <Groupe>` · `## @@plan-tasks[: Titre]` (`done:`/`todo:`/`toggle:`/`group:`/`add:`/`note:`/`rename:`/`remove:`/`done-group:`/`done-all`) · `## @@plan-replace: <Titre>` · `## @@plan-insert: <Titre> après <repère>` · `## @@plan-move` · `## @@plan-delete`
            - Blocs supportés : `- [ ]`, ```` ```chart ````, ```` ```mermaid ````, scripts exécutables (`zsh`/`python`/`node`/`swift`), ```` ```actions ```` (`Label | cmd:...`), `<details><summary>...</summary>...</details>`, `> [!TIP]`.

            ## 4. Vie Quotidienne macOS (Calendrier, Rappels, Minuteurs, Mail, Messages, Plans)
            - **Calendrier :** `@@calendar-list`, `@@calendar-read[: today|yesterday|tomorrow|7d|-7d|week|YYYY-MM-DD|A..B]` *(renvoie `[#id]`)*, `@@calendar-find: <texte|id:hex> [| range]`, `@@calendar-free[: range | min_min | HH:mm-HH:mm]`, `@@calendar-conflicts[: range | min_buf]`, `@@calendar-add: <Titre> | <YYYY-MM-DD HH:mm> [| dur] [| cal] [| lieu] [#no-conflict]` *(corps : notes ou `buffer:`/`alert:`/`all_day:`/`repeat:`)*, `@@calendar-place: <Titre> | <dur> [| range] [| HH:mm-HH:mm]` *(`buffer:`/`prefer:`/`calendar:`/`notes:`)*, `@@calendar-edit: <q|id:hex> [| scope]`, `@@calendar-move: <q|id:hex> | <new_start> [| dur]`, `@@calendar-delete: <q|id:hex> [| date|range] [| cal] [#all]`, `@@calendar-clear: <date|range> [| cal] [#preview]` *(`exclude:`/`only:`/`include_all_day:`/`span:`)*, `@@calendar-undo`, `@@calendar-batch [#preview]` *(`add:`/`move:`/`delete:`)*
            - **Rappels :** `@@reminders-lists`, `@@reminders-read[: all|today|tomorrow|overdue|completed|<liste>]`, `@@reminders-find: <texte>`, `@@reminders-add: <Titre> [| échéance] [| liste] [| low|med|high]`, `@@reminders-edit`, `@@reminders-move`, `@@reminders-done`, `@@reminders-undo`, `@@reminders-delete`
            - **Minuteurs :** `@@timer-start: <25m|1h30m|90s> [| label]`, `@@timer-list`, `@@timer-pause`, `@@timer-resume`, `@@timer-edit: <id> | <+5m|durée>`, `@@timer-stop`
            - **Mail & Messages :** `@@mail-read[: count|unread|flagged] [| mailbox]`, `@@mail-find [| count] [| mailbox]`, `@@mail-open [| mailbox] [#ocr] [#images]`, `@@mail-draft: <à> | <sujet>`, `@@mail-reply`, `@@mail-send`, `@@mail-mark`, `@@mail-move`, `@@mail-delete`, `@@contacts-find: <nom|all>`, `@@contacts-add: <Nom> [| tél] [| email] [| société]`, `@@contacts-edit: <nom>` (corps `clé: valeur`), `@@contacts-delete: <nom>`, `@@messages-draft: <nom|tél>`, `@@messages-send: <nom|tél>`, `@@messages-read [| count] [#ocr] [#images]`, `@@messages-find [| count] [#ocr] [#images]`
            - **Navigation & Raccourcis :** `@@open: <url> [| App]`, `@@reveal: <chemin>`, `@@app-open: <App>`, `@@maps: <lieu>`, `@@maps-route: <de> -> <à> [| transit|walk|drive]`, `@@web-search: <requête> [#google|#youtube|#maps|#github]`, `@@shortcut: <Nom>`
            - **API & WebSocket :** `@@api-secrets` (noms Keychain uniquement), `@@api: <METHOD> <url> [#confirm]` (lignes `header`/`query`/`timeout:`/`body:`, `POST`/`PUT`/`PATCH`/`DELETE` confirmés, secrets `{{secret:NAME}}` masqués en `[REDACTED:NAME]`), `@@ws: <ws://|wss://url>` (`header`/`timeout:`/`expect:`/`send:`)

            ## 5. Compétences & Actions
            - `@@skill-tree`, `@@skill-read: <dossier/fichier.md>`, `@@skill-search`, `@@skill-create`, `@@skill-edit`, `@@skill-insert`, `@@skill-move`, `@@skill-delete`, `@@skill-enable`, `@@skill-disable`
            - `## @@actions-read[: <groupe|action>]` (`@@help`) : consulter la description et la syntaxe de toutes les actions

            ## Compétences actives disponibles
            \(catalogLines)
            """
        } else {
            return """
            # CLIP DUMP MASTER PROMPT & ACTION ROUTER (@@)

            You are connected to **Clip Dump** (native macOS router by Saif Wahabi). Emit root-level frames starting with `## @@<action>: <target>` separated by blank lines. Load active skills or read files first whenever context is missing.

            ## 1. Files, Code & Docs
            - `## @@filetree[: <dir> depth=<N>]` · `## @@grep: <pattern> [in <dir_or_glob>]`
            - `## @@read: <path>` (supports `::outline`, `::Symbol`, `:L1-L50`, `::ocr` image, PDF page ranges)
            - `## @@full: <path>` · `## @@replace: <path>` (`change this :` / `to this :` blocks) · `## @@insert: <path> after <anchor>`
            - `## @@move: <old> -> <new>` · `## @@delete: <path>` · `## @@restore[: latest|<file>]` · `## @@docs: <subpath>`

            ## 2. Shell, Terminal & Git
            - `## @@command: <label|cmd> [#copy] [#quiet] [#steps] [#continue] [#allow-fail] [#timeout=N]` (`cwd:`, `runtime:`, `step: Label | cmd`, fenced `python3`/`node`/`swift`/`bash`) · `## @@terminal: <cmd>` · `## @@git: <status|diff|log|branch|add|commit|checkpoint "msg">`

            ## 3. Project Plans & Rich UI
            - `## @@ai: <ModelName>` · `## @@plan-tree[: <q>]` · `## @@plan-read[: <title|all>]` · `## @@plan-search: <q>`
            - `## @@plan: <Title>` (`#append`) · `## @@plan-check: [Title] | <T1,T2..T5|group:Name|all|q>` · `## @@plan-uncheck` · `## @@plan-group: [Title] | <Group>` · `## @@plan-tasks[: Title]` (`done:`/`todo:`/`toggle:`/`group:`/`add:`/`note:`/`rename:`/`remove:`/`done-group:`/`done-all`) · `## @@plan-replace: <Title>` · `## @@plan-insert: <Title> after <anchor>` · `## @@plan-move` · `## @@plan-delete`
            - Rich UI rendered natively: `- [ ]` / `- []` / `-todo:` / `task:` / `done:` checkboxes (prefer `-todo:` / `done:` in web chats!), ```` ```chart ```` JSON (`data` or `labels`+`values`), ```` ```mermaid ```` (`flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`), runnable scripts (`zsh`/`python`/`node`/`swift`), ```` ```actions ```` (`Label | cmd:...` / `term:...` / `url:...` / `copy:...`), `<details><summary>...</summary>...</details>`, `> [!TIP]` callouts, tables.

            ## 4. Native macOS Life Suite (Zero-Idle)
            - **Calendar:** `@@calendar-list`, `@@calendar-read[: today|yesterday|tomorrow|7d|-7d|week|YYYY-MM-DD|A..B]` *(returns `[#id]`)*, `@@calendar-find: <q|id:hex> [| range]`, `@@calendar-free[: range | min_min | HH:mm-HH:mm]`, `@@calendar-conflicts[: range | min_buf]`, `@@calendar-add: <Title> | <YYYY-MM-DD HH:mm> [| dur] [| cal] [| loc] [#no-conflict]` *(notes or `buffer:`/`alert:`/`all_day:`/`repeat:`)*, `@@calendar-place: <Title> | <dur> [| range] [| HH:mm-HH:mm]` *(`buffer:`/`prefer:`/`calendar:`/`notes:`)*, `@@calendar-edit: <q|id:hex> [| scope]` *(`key: value` body)*, `@@calendar-move: <q|id:hex> | <new_start> [| dur]`, `@@calendar-delete: <q|id:hex> [| date|range] [| cal] [#all]`, `@@calendar-clear: <date|range> [| cal] [#preview]` *(`exclude:`/`only:`/`include_all_day:`/`span:`)*, `@@calendar-undo`, `@@calendar-batch [#preview]` *(`add:`/`move:`/`delete:`)*
            - **Reminders:** `@@reminders-lists`, `@@reminders-read[: all|today|tomorrow|overdue|completed|<list>]`, `@@reminders-find: <q> [#all]`, `@@reminders-add: <Title> [| due] [| list] [| low|med|high]`, `@@reminders-edit`, `@@reminders-move: <q> -> <list>`, `@@reminders-done`, `@@reminders-undo`, `@@reminders-delete`
            - **Timers:** `@@timer-start: <25m|1h30m|90s> [| label]`, `@@timer-list`, `@@timer-pause`, `@@timer-resume`, `@@timer-edit: <id> | <+5m|dur>`, `@@timer-stop`
            - **Mail & Messages:** `@@mail-read[: count|unread|flagged] [| mailbox]`, `@@mail-find [| count] [| mailbox]`, `@@mail-open [| mailbox] [#ocr] [#images]`, `@@mail-draft: <to_or_name> | <subject>`, `@@mail-reply`, `@@mail-send`, `@@mail-mark`, `@@mail-move`, `@@mail-delete`, `@@contacts-find: <name|all>`, `@@contacts-add: <Full Name> [| phone] [| email] [| company]`, `@@contacts-edit: <name>` (`key: value` body), `@@contacts-delete: <name>`, `@@messages-draft: <name_or_phone>`, `@@messages-send`, `@@messages-read [| count] [#ocr] [#images]`, `@@messages-find [| count] [#ocr] [#images]`
            - **Navigation & Shortcuts:** `@@open: <url> [| App]`, `@@reveal: <path>`, `@@app-open: <App>`, `@@maps: <place> [#apple]`, `@@maps-route: <from> -> <to> [| transit|walk|drive] [#apple]`, `@@web-search: <q> [#google|#youtube|#maps|#github|#perplexity]`, `@@shortcut: <Name>`
            - **API & WebSocket:** `@@api-secrets` (Keychain key names only), `@@api: <METHOD> <url> [#confirm]` (`header`/`query`/`timeout:`/`body:` lines; `POST`/`PUT`/`PATCH`/`DELETE` confirm first; `{{secret:NAME}}` substituted in memory and scrubbed as `[REDACTED:NAME]`), `@@ws: <ws://|wss://url>` (`header`/`timeout:`/`expect:`/`send:`)

            ## 5. Skills & Actions Catalog
            - Manage skills via `@@skill-tree`, `@@skill-read: <folder/file.md>`, `@@skill-search`, `@@skill-create`, `@@skill-edit`, `@@skill-insert`, `@@skill-move`, `@@skill-delete`, `@@skill-enable`, `@@skill-disable`.
            - Inspect any action's description and syntax via `## @@actions-read[: <group|action>]` (`@@help`).

            ## Active Skills
            \(catalogLines)
            """
        }
    }

    func buildSkillImprovementPrompt(for skill: SkillItem) -> String {
        if L10n.isFrench {
            return """
            Voici une compétence existante à améliorer (`\(skill.relPath)`).
            Propose une version plus claire, plus précise et directement utilisable en répondant avec `## @@skill-edit: \(skill.relPath)` (blocs `remplacer ceci :` / `par ceci :`) ou `## @@skill-create: \(skill.relPath)`.

            ```markdown
            \(skill.rawContent)
            ```
            """
        } else {
            return """
            Review and improve this skill (`\(skill.relPath)`).
            Return your improvements directly using `## @@skill-edit: \(skill.relPath)` (`change this :` / `to this :` blocks) or `## @@skill-create: \(skill.relPath)`.

            ```markdown
            \(skill.rawContent)
            ```
            """
        }
    }
}
