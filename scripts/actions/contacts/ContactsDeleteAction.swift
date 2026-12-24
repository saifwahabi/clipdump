import Foundation

enum ContactsDeleteAction: ClipDumpAction {
    static let kind = "contacts-delete"
    static let aliases = ["contact-delete", "contacts-rm", "contact-rm", "contact-supprimer"]
    static let group = "contacts"
    static let permission: AIPermissionCategory? = .contacts
    static let usage = "@@contacts-delete: <name>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.contactsDelete(query: spec, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CONT", target: res.detail, detail: "deleted")
        return FrameOutcome(ok: true, badge: "CONT", target: res.detail, detail: "deleted")
    }
}
