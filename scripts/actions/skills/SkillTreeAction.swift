import Foundation

enum SkillTreeAction: ClipDumpAction {
    static let kind = "skill-tree"
    static let aliases = ["skill-list", "skill-liste", "skills-tree", "skills-list", "competence-arbre", "competence-liste"]
    static let group = "skills"
    static let isReadAction = true
    static let usage = "@@skill-tree[: <folder|active>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        SkillStore.shared.reload(notify: false)
        let treeText = SkillStore.shared.buildSkillTreeText(filter: ctx.target)
        let label = ctx.target.isEmpty ? "all skills" : ctx.target
        let payload = """
        # SKILLS TREE: \(label)
        Source: dump-src

        ```
        \(treeText)
        ```
        """
        logActionOk(badge: "SKILLS", target: label, detail: "queued for clipboard")
        return FrameOutcome(
            ok: true,
            badge: "SKILLS",
            target: label,
            detail: "copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Skills Tree", before: "", after: clipSnippet(treeText))]
        )
    }
}
