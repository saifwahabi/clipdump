import Foundation

enum PlanTreeAction: ClipDumpAction {
    static let kind = "plan-tree"
    static let aliases = ["plan-list", "plan-liste", "plans-tree", "plans-list", "plan-arbre", "goal-tree", "goals-tree", "goal-list", "goals-list", "objectif-arbre"]
    static let group = "plans"
    static let isReadAction = true
    static let usage = "@@plan-tree[: <q>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let treeText = PlanStore.shared.buildPlanTreeText(projectPath: ctx.root.path, filter: ctx.target)
        let label = ctx.target.isEmpty ? "all plans" : ctx.target
        let payload = """
        # PLANS TREE: \(label)
        Source: dump-src

        ```
        \(treeText)
        ```
        """
        logActionOk(badge: "PLAN", target: label, detail: "tree copied to clipboard")
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: label,
            detail: "copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Plans Tree", before: "", after: clipSnippet(treeText))]
        )
    }
}
