import Foundation

enum RemindersUndoAction: ClipDumpAction {
    static let kind = "reminders-undo"
    static let aliases = ["reminder-undo", "rem-undo", "rem-reopen", "rappels-rouvrir"]
    static let group = "reminders"
    static let permission: AIPermissionCategory? = .remindersWrite
    static let usage = "@@reminders-undo: <q>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.remindersDone(query: spec, done: false, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "REM", target: res.detail, detail: "reopened")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "reopened")
    }
}
