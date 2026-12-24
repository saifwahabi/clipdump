import Foundation

enum ContactsAddAction: ClipDumpAction {
    static let kind = "contacts-add"
    static let aliases = ["contact-add", "contact-create", "contacts-create", "contact-ajouter"]
    static let group = "contacts"
    static let permission: AIPermissionCategory? = .contacts
    static let usage = "@@contacts-add: <Full Name> [| phone] [| email] [| company]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.contactsAdd(spec: spec, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CONT", target: res.detail, detail: "added")
        return FrameOutcome(ok: true, badge: "CONT", target: res.detail, detail: "added")
    }
}
