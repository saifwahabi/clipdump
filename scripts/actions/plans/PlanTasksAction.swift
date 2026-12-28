import Foundation

enum PlanTasksAction: ClipDumpAction {
    static let kind = "plan-tasks"
    static let aliases = ["plan-task", "plan-batch", "plan-ops", "plan-taches", "goal-tasks", "goal-task", "goal-batch", "goal-ops", "objectif-taches"]
    static let group = "plans"
    static let usage = "@@plan-tasks[: Title] (done:/todo:/toggle:/done-tree:/sub:/after:/before:/indent:/outdent:/move:/time:/add:/note:/rename:/remove:/group:)"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let title = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        guard !ctx.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let msg = "plan-tasks requires a body with ops (`done:`, `todo:`, `toggle:`, `group:`, `add:`, `note:`, `rename:`, `remove:`)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: title.isEmpty ? ctx.kind : title, detail: msg)
        }
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: title.isEmpty ? "Active Plan" : title, detail: "dry-run tasks")
            return FrameOutcome(ok: true, badge: "PLAN", target: title.isEmpty ? "Active Plan" : title, detail: "dry-run")
        }
        let res = PlanStore.shared.applyTaskOps(projectPath: ctx.root.path, titleQuery: title, body: ctx.body, byAI: actor)
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.detail)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.detail)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: res.detail)
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: res.detail, changes: res.changes)
    }
}
