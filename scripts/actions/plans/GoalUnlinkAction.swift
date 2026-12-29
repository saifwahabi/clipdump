import Foundation

enum GoalUnlinkAction: ClipDumpAction {
    static let kind = "goal-unlink"
    static let aliases = ["plan-unlink", "objectif-delier"]
    static let group = "goals"
    static let usage = "@@goal-unlink: <ChildGoal>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let query = (ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest).trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            let msg = "goal-unlink requires `<ChildGoal>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "GOAL", target: query, detail: "dry-run unlink")
            return FrameOutcome(ok: true, badge: "GOAL", target: query, detail: "dry-run")
        }
        let res = PlanStore.shared.unlinkPlan(projectPath: ctx.root.path, childQuery: query)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: res.error)
        }
        logActionOk(badge: "GOAL", target: res.detail, detail: "unlinked")
        return FrameOutcome(ok: true, badge: "GOAL", target: res.detail, detail: "unlinked")
    }
}
