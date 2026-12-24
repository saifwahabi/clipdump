import Foundation

enum RemindersEditAction: ClipDumpAction {
    static let kind = "reminders-edit"
    static let aliases = ["reminder-edit", "rem-edit", "rem-update", "rappels-modifier"]
    static let group = "reminders"
    static let permission: AIPermissionCategory? = .remindersWrite
    static let usage = "@@reminders-edit: <q> (key: value body)"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.remindersEdit(spec: spec, body: ctx.body, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "REM", target: res.detail, detail: "updated")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "updated")
    }
}
