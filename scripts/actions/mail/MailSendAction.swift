import Foundation

enum MailSendAction: ClipDumpAction {
    static let kind = "mail-send"
    static let aliases = ["email-send", "mail-envoyer"]
    static let group = "mail"
    static let permission: AIPermissionCategory? = .mailDestructive
    static let usage = "@@mail-send: <to_or_name> | <subject> [| attach_path]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.mailSend(spec: spec, body: ctx.body, root: ctx.root, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAIL", target: res.detail, detail: "sent")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "sent")
    }
}
