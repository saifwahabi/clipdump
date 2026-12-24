import Foundation

enum MailMarkAction: ClipDumpAction {
    static let kind = "mail-mark"
    static let aliases = ["mail-flag", "email-mark", "mail-marquer"]
    static let group = "mail"
    static let permission: AIPermissionCategory? = .mailDraft
    static let usage = "@@mail-mark: <q> | read|unread|flag|unflag"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.mailMark(spec: spec, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAIL", target: res.detail, detail: "marked")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "marked")
    }
}
