import Foundation

enum RemindersReadAction: ClipDumpAction {
    static let kind = "reminders-read"
    static let aliases = ["reminder-read", "rem-read", "reminders", "rappels-lire", "rappels"]
    static let group = "reminders"
    static let isReadAction = true
    static let usage = "@@reminders-read[: all|today|tomorrow|overdue|completed|<list>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.remindersRead(query: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "REM", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "REM", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
