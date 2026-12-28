import Foundation

enum PlanRemindAction: ClipDumpAction {
    static let kind = "goal-remind"
    static let aliases = ["goal-reminders", "goal-rem", "goal-rappels", "plan-remind", "plan-reminders", "plan-rem", "plan-rappels"]
    static let group = "goals"
    static let permission: AIPermissionCategory? = .remindersWrite
    static let usage = "@@goal-remind: [Title] [| <refs|leaves|all>] [| <list>] [| <low|med|high>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.planRemind(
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
        logActionOk(badge: "PLAN", target: res.summary, detail: "reminded")
        return FrameOutcome(ok: true, badge: "PLAN", target: res.summary, detail: "reminded")
    }
}
