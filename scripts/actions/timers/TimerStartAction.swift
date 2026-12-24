import Foundation

enum TimerStartAction: ClipDumpAction {
    static let kind = "timer-start"
    static let aliases = ["timer", "timer-add", "focus", "pomodoro", "minuteur"]
    static let group = "timers"
    static let usage = "@@timer-start: <25m|1h30m|90s> [| label]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = TimerManager.shared.start(spec: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "TIMER", target: res.detail, detail: "started")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "started")
    }
}
