import Foundation

enum PlanReadAction: ClipDumpAction {
    static let kind = "goal-read"
    static let aliases = ["goal-view", "goal-status", "goal-fetch", "objectif-lire", "plan-read", "plan-fetch", "plan-view", "plan-status", "plan-lire", "plan-voir"]
    static let group = "goals"
    static let isReadAction = true
    static let usage = "@@goal-read[: <Title|all>] [#deep]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let query = ctx.target
        let deep = ctx.tag.lowercased().contains("deep")
        let matches = PlanStore.shared.matchingPlans(projectPath: ctx.root.path, query: query)
        guard !matches.isEmpty else {
            let msg = query.isEmpty ? "no goals in folder" : "no goal matched '\(query)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: query.isEmpty ? "goal-read" : query, detail: msg)
        }
        let payload = PlanStore.shared.exportPlansBundleForAI(matches, deep: deep)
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
