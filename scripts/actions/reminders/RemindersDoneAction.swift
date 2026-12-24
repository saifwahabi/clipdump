import Foundation

enum RemindersDoneAction: ClipDumpAction {
    static let kind = "reminders-done"
    static let aliases = ["reminder-done", "rem-done", "rem-complete", "rappels-terminer"]
    static let group = "reminders"
    static let permission: AIPermissionCategory? = .remindersWrite
    static let usage = "@@reminders-done: <q>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.remindersDone(query: spec, done: true, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "REM", target: res.detail, detail: "completed")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "completed")
    }
}
