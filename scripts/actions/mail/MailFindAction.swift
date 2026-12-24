import Foundation

enum MailFindAction: ClipDumpAction {
    static let kind = "mail-find"
    static let aliases = ["mail-search", "email-find", "email-search", "mail-chercher"]
    static let group = "mail"
    static let isReadAction = true
    static let usage = "@@mail-find: <q> [| count] [| mailbox]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.mailFind(spec: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAIL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
