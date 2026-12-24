import Foundation

enum TimerResumeAction: ClipDumpAction {
    static let kind = "timer-resume"
    static let aliases = ["minuteur-reprendre"]
    static let group = "timers"
    static let usage = "@@timer-resume: <q|all>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = TimerManager.shared.resume(query: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "TIMER", target: res.detail, detail: "resumed")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "resumed")
    }
}
