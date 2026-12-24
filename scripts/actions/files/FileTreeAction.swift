import Foundation

enum FileTreeAction: ClipDumpAction {
    static let kind = "filetree"
    static let aliases = ["tree", "arborescence", "arbre", "dossiers"]
    static let group = "files"
    static let isReadAction = true
    static let usage = "@@filetree[: <dir> depth=<N>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        var targetDir = ctx.root
        var depth = 6

        let tokens = ctx.target.components(separatedBy: CharacterSet.whitespaces).filter { !$0.isEmpty }
        for t in tokens {
            if t.lowercased().hasPrefix("depth=") {
                let dStr = t.replacingOccurrences(of: "depth=", with: "", options: NSString.CompareOptions.caseInsensitive)
                if let d = Int(dStr) { depth = d }
            } else if t.lowercased().hasPrefix("profondeur=") {
                let dStr = t.replacingOccurrences(of: "profondeur=", with: "", options: NSString.CompareOptions.caseInsensitive)
                if let d = Int(dStr) { depth = d }
            } else {
                let resolved = ctx.root.appendingPathComponent(t.replacingOccurrences(of: "./", with: "")).standardizedFileURL
                if FileManager.default.fileExists(atPath: resolved.path) {
                    targetDir = resolved
                }
            }
        }

        let treeOutput = buildFileTree(dir: targetDir, root: ctx.root, maxDepth: depth)
        let relTitle = targetDir.path == ctx.root.path ? "." : targetDir.path.replacingOccurrences(of: ctx.root.path + "/", with: "")

        let payload = """
        # PROJECT FILE TREE: \(relTitle) (depth: \(depth))
        Source: dump-src

        ```
        \(relTitle)/
        \(treeOutput)
        ```
        """

        logActionOk(badge: "TREE", target: relTitle, detail: "queued for clipboard")
        return FrameOutcome(
            ok: true,
            badge: "TREE",
            target: relTitle,
            detail: "depth=\(depth) copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Tree", before: "", after: clipSnippet(treeOutput))]
        )
    }
}
