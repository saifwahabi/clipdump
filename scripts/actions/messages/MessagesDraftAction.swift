import Foundation

enum MessagesDraftAction: ClipDumpAction {
    static let kind = "messages-draft"
    static let aliases = ["message-draft", "msg-draft", "sms-draft", "imessage-draft", "message-brouillon"]
    static let group = "messages"
    static let permission: AIPermissionCategory? = .messagesDraft
    static let usage = "@@messages-draft: <name_or_phone> [| attach_path]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.messagesDraft(target: spec, body: ctx.body, root: ctx.root, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MSG", target: res.detail, detail: "draft opened")
        return FrameOutcome(ok: true, badge: "MSG", target: res.detail, detail: "draft opened")
    }
}
