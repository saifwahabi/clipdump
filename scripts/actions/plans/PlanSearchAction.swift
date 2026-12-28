import Foundation

enum PlanSearchAction: ClipDumpAction {
    static let kind = "plan-search"
    static let aliases = ["plan-grep", "plan-find", "plan-chercher", "plan-rechercher", "goal-search", "goal-find", "goal-grep", "objectif-chercher"]
    static let group = "plans"
    static let isReadAction = true
    static let usage = "@@plan-search: <pattern>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let query = (ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest).trimmingCharacters(in: .whitespaces)
        let res = PlanStore.shared.searchPlans(projectPath: ctx.root.path, pattern: query)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: res.error)
        }
        let detail = "\(res.matchCount) match(es) across \(res.planCount) plan(s)"
        logActionOk(badge: "PLAN", target: query, detail: detail)
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: query,
            detail: detail,
            clipboardOutput: res.payload,
            changes: [ActionChangeItem(label: "Search", before: query, after: clipSnippet(res.payload))]
        )
    }
}
