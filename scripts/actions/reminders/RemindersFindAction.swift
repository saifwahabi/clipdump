import Foundation

enum RemindersFindAction: ClipDumpAction {
    static let kind = "reminders-find"
    static let aliases = ["reminder-find", "rem-find", "rem-search", "rappels-chercher"]
    static let group = "reminders"
    static let isReadAction = true
    static let usage = "@@reminders-find: <q> [#all]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.remindersFind(spec: spec, tag: ctx.tag)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "REM", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "REM", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
