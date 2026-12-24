import Foundation

enum TimerPauseAction: ClipDumpAction {
    static let kind = "timer-pause"
    static let aliases = ["minuteur-pause"]
    static let group = "timers"
    static let usage = "@@timer-pause: <q|all>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = TimerManager.shared.pause(query: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "TIMER", target: res.detail, detail: "paused")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "paused")
    }
}
