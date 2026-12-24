import Foundation

enum MessagesSendAction: ClipDumpAction {
    static let kind = "messages-send"
    static let aliases = ["message-send", "msg-send", "sms-send", "imessage-send", "message-envoyer"]
    static let group = "messages"
    static let permission: AIPermissionCategory? = .messagesSend
    static let usage = "@@messages-send: <name_or_phone> [| attach_path]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.messagesSend(target: spec, body: ctx.body, root: ctx.root, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MSG", target: res.detail, detail: "sent")
        return FrameOutcome(ok: true, badge: "MSG", target: res.detail, detail: "sent")
    }
}
