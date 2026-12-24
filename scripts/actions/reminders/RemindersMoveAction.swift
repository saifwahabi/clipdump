import Foundation

enum RemindersMoveAction: ClipDumpAction {
    static let kind = "reminders-move"
    static let aliases = ["reminder-move", "rem-move", "rappels-deplacer"]
    static let group = "reminders"
    static let permission: AIPermissionCategory? = .remindersWrite
    static let usage = "@@reminders-move: <q> -> <list>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.remindersMove(spec: spec, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "REM", target: res.detail, detail: "moved")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "moved")
    }
}
