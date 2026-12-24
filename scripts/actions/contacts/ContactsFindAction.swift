import Foundation

enum ContactsFindAction: ClipDumpAction {
    static let kind = "contacts-find"
    static let aliases = ["contact-find", "contact", "contacts", "contact-chercher"]
    static let group = "contacts"
    static let isReadAction = true
    static let usage = "@@contacts-find: <name|all>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.contactsFind(query: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CONT", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CONT", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
