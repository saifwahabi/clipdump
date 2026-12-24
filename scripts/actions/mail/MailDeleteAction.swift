import Foundation

enum MailDeleteAction: ClipDumpAction {
    static let kind = "mail-delete"
    static let aliases = ["mail-rm", "mail-trash", "email-delete", "mail-supprimer"]
    static let group = "mail"
    static let permission: AIPermissionCategory? = .mailDestructive
    static let usage = "@@mail-delete: <q>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.mailDelete(query: spec, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAIL", target: res.detail, detail: "trashed")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "trashed")
    }
}
