import Foundation

enum TimerStopAction: ClipDumpAction {
    static let kind = "timer-stop"
    static let aliases = ["timer-cancel", "timer-delete", "timer-rm", "minuteur-stop"]
    static let group = "timers"
    static let usage = "@@timer-stop: <q|all>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = TimerManager.shared.stop(query: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "TIMER", target: res.detail, detail: "stopped")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "stopped")
    }
}
