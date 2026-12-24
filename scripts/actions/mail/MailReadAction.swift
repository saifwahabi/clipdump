import Foundation

enum MailReadAction: ClipDumpAction {
    static let kind = "mail-read"
    static let aliases = ["mail-list", "email-read", "emails", "mail-lire"]
    static let group = "mail"
    static let isReadAction = true
    static let usage = "@@mail-read[: count|unread|flagged] [| mailbox]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.mailRead(query: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAIL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
