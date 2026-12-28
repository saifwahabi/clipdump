import Foundation

enum PlanScheduleAction: ClipDumpAction {
    static let kind = "goal-schedule"
    static let aliases = ["goal-cal", "goal-calendar", "goal-planifier", "plan-schedule", "plan-cal", "plan-calendar", "plan-planifier"]
    static let group = "goals"
    static let permission: AIPermissionCategory? = .calendarWrite
    static let usage = "@@goal-schedule: [Title] [| <timed|leaves|1.1..1.4|1.*|group:Name|all>] [| <range>] [| <HH:mm-HH:mm>] [#preview]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.planSchedule(
            projectPath: ctx.root.path,
            spec: spec,
            body: ctx.body,
            tag: ctx.tag,
            dryRun: ctx.dryRun,
            allowInteractive: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "PLAN", target: res.summary, detail: res.copied ? "copied" : "scheduled")
        return FrameOutcome(ok: true, badge: "PLAN", target: res.summary, detail: res.copied ? "copied" : "scheduled", clipboardOutput: res.payload)
    }
}
