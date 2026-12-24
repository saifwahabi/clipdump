import Foundation

enum MailOpenAction: ClipDumpAction {
    static let kind = "mail-open"
    static let aliases = ["mail-view", "email-open", "mail-lire-corps"]
    static let group = "mail"
    static let isReadAction = true
    static let usage = "@@mail-open: <q> [| mailbox] [#ocr] [#images] [#no-ocr]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.mailOpen(query: spec, tag: ctx.tag)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAIL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.summary, detail: "copied", clipboardOutput: res.payload, clipboardImageURLs: res.imageURLs)
    }
}
