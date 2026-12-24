import Foundation

enum MailReplyAction: ClipDumpAction {
    static let kind = "mail-reply"
    static let aliases = ["email-reply", "mail-repondre"]
    static let group = "mail"
    static let permission: AIPermissionCategory? = .mailDraft
    static let usage = "@@mail-reply: <q>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.mailReply(query: spec, body: ctx.body, root: ctx.root, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAIL", target: res.detail, detail: "reply draft opened")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "reply draft opened")
    }
}
