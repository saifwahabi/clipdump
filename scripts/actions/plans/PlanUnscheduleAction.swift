import Foundation

enum PlanUnscheduleAction: ClipDumpAction {
    static let kind = "plan-unschedule"
    static let aliases = ["goal-unschedule", "plan-cal-clear", "goal-cal-clear"]
    static let group = "plans"
    static let permission: AIPermissionCategory? = .calendarDelete
    static let usage = "@@plan-unschedule: [Title] [| <refs|all>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.planUnschedule(
            projectPath: ctx.root.path,
            spec: spec,
            dryRun: ctx.dryRun,
            allowInteractive: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "PLAN", target: res.summary, detail: "unscheduled")
        return FrameOutcome(ok: true, badge: "PLAN", target: res.summary, detail: "unscheduled")
    }
}
