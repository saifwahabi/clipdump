import Foundation

enum PlanInsertAction: ClipDumpAction {
    static let kind = "goal-insert"
    static let aliases = ["goal-inserer", "plan-insert", "plan-inserer", "plan-ajouter"]
    static let group = "goals"
    static let usage = "@@goal-insert: <Title> after|before <anchor>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
            return FrameOutcome(ok: true, badge: "PLAN", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
        }
        let res = PlanStore.shared.insertIntoPlan(
            projectPath: ctx.root.path,
            titleQuery: ctx.target,
            mode: ctx.anchorMode,
            anchor: ctx.anchor,
            body: ctx.body,
            byAI: actor
        )
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.detail)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.detail, changes: res.changes)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: "inserted (\(res.detail))")
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: "inserted (\(res.detail))", changes: res.changes)
    }
}
