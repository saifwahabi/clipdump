import Foundation

enum MailDraftAction: ClipDumpAction {
    static let kind = "mail-draft"
    static let aliases = ["email-draft", "mail-brouillon"]
    static let group = "mail"
    static let permission: AIPermissionCategory? = .mailDraft
    static let usage = "@@mail-draft: <to_or_name> | <subject> [| attach_path]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.mailDraft(spec: spec, body: ctx.body, root: ctx.root, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAIL", target: res.detail, detail: "draft opened")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "draft opened")
    }
}
