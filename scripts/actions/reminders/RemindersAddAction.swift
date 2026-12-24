import Foundation

enum RemindersAddAction: ClipDumpAction {
    static let kind = "reminders-add"
    static let aliases = ["reminder-add", "rem-add", "reminders-create", "rappels-ajouter"]
    static let group = "reminders"
    static let permission: AIPermissionCategory? = .remindersWrite
    static let usage = "@@reminders-add: <Title> [| due] [| list] [| low|med|high]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.remindersAdd(spec: spec, notes: ctx.body, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "REM", target: res.detail, detail: "added")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "added")
    }
}
