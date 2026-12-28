import Foundation

enum PlanTimerAction: ClipDumpAction {
    static let kind = "plan-timer"
    static let aliases = ["goal-timer", "plan-focus", "goal-focus"]
    static let group = "plans"
    static let usage = "@@plan-timer: [Title] | <1.1.2|next> [| duration]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.planTimer(projectPath: ctx.root.path, spec: spec, dryRun: ctx.dryRun)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "TIMER", target: res.summary, detail: "started")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.summary, detail: "started")
    }
}
