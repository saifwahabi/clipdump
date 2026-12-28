import Foundation

enum PlanUnscheduleAction: ClipDumpAction {
    static let kind = "goal-unschedule"
    static let aliases = ["goal-cal-clear", "plan-unschedule", "plan-cal-clear"]
    static let group = "goals"
    static let permission: AIPermissionCategory? = .calendarDelete
    static let usage = "@@goal-unschedule: [Title] [| <refs|all>]"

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
