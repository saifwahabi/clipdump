import Foundation

enum PlanReplaceAction: ClipDumpAction {
    static let kind = "plan-replace"
    static let aliases = ["plan-edit", "plan-change", "plan-update", "plan-remplacer", "plan-modifier", "plan-editer", "goal-replace", "goal-edit", "goal-change", "goal-update"]
    static let group = "plans"
    static let usage = "@@plan-replace: <Title>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let pairs = parseReplacePairs(body: ctx.body)
        guard !pairs.isEmpty else {
            let msg = "no `change this : ```...``` to this : ```...``` ` block for @@\(ctx.kind)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
            return FrameOutcome(ok: true, badge: "PLAN", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
        }
        let res = PlanStore.shared.editPlan(projectPath: ctx.root.path, titleQuery: ctx.target, pairs: pairs, byAI: actor)
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.info)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.info, changes: res.changes)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: "replaced (\(res.info))")
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: "replaced (\(res.info))", changes: res.changes)
    }
}
