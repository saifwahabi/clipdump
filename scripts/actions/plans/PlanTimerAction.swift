import Foundation

enum PlanTimerAction: ClipDumpAction {
    static let kind = "goal-timer"
    static let aliases = ["goal-focus", "plan-timer", "plan-focus"]
    static let group = "goals"
    static let usage = "@@goal-timer: [Title] | <1.1.2|next> [| duration]"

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
