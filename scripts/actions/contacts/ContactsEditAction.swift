import Foundation

enum ContactsEditAction: ClipDumpAction {
    static let kind = "contacts-edit"
    static let aliases = ["contact-edit", "contacts-update", "contact-update", "contact-modifier"]
    static let group = "contacts"
    static let permission: AIPermissionCategory? = .contacts
    static let usage = "@@contacts-edit: <name> (key: value body)"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.contactsEdit(query: spec, body: ctx.body, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CONT", target: res.detail, detail: "updated")
        return FrameOutcome(ok: true, badge: "CONT", target: res.detail, detail: "updated")
    }
}
