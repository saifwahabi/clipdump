import Foundation

enum RemindersDeleteAction: ClipDumpAction {
    static let kind = "reminders-delete"
    static let aliases = ["reminder-delete", "rem-delete", "rem-rm", "rappels-supprimer"]
    static let group = "reminders"
    static let permission: AIPermissionCategory? = .remindersDelete
    static let usage = "@@reminders-delete: <q>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.remindersDelete(query: spec, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "REM", target: res.detail, detail: "deleted")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "deleted")
    }
}
