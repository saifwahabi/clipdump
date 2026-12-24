import Foundation

enum RemindersListsAction: ClipDumpAction {
    static let kind = "reminders-lists"
    static let aliases = ["reminder-lists", "rem-lists", "rappels-listes"]
    static let group = "reminders"
    static let isReadAction = true
    static let usage = "@@reminders-lists"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let res = NativeLifeBridge.remindersLists()
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "REM", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "REM", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
