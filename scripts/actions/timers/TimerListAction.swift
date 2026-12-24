import Foundation

enum TimerListAction: ClipDumpAction {
    static let kind = "timer-list"
    static let aliases = ["timers", "timer-read", "timer-status", "minuteur-liste"]
    static let group = "timers"
    static let isReadAction = true
    static let usage = "@@timer-list"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let res = TimerManager.shared.list()
        logActionOk(badge: "TIMER", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
