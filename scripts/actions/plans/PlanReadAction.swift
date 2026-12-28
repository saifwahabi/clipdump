import Foundation

enum PlanReadAction: ClipDumpAction {
    static let kind = "plan-read"
    static let aliases = ["plan-fetch", "plan-view", "plan-status", "plan-lire", "plan-voir", "goal-read", "goal-view", "goal-status", "goal-fetch", "objectif-lire"]
    static let group = "plans"
    static let isReadAction = true
    static let usage = "@@plan-read[: <Title|all>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let query = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let matches = PlanStore.shared.matchingPlans(projectPath: ctx.root.path, query: query)
        guard !matches.isEmpty else {
            let msg = query.isEmpty ? "no plans in workspace" : "no plan matched '\(query)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: query.isEmpty ? "plan-read" : query, detail: msg)
        }
        let payload = PlanStore.shared.exportPlansBundleForAI(matches)
        let targetLabel = matches.count == 1 ? matches[0].title : "\(matches.count) plans"
        logActionOk(badge: "PLAN", target: targetLabel, detail: "copied")
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: targetLabel,
            detail: "copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Plan", before: "", after: clipSnippet(payload))]
        )
    }
}
