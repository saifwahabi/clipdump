import Foundation

enum MailMoveAction: ClipDumpAction {
    static let kind = "mail-move"
    static let aliases = ["mail-archive", "email-move", "mail-deplacer"]
    static let group = "mail"
    static let permission: AIPermissionCategory? = .mailDestructive
    static let usage = "@@mail-move: <q> -> <mailbox>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.mailMove(spec: spec, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAIL", target: res.detail, detail: "moved")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "moved")
    }
}
