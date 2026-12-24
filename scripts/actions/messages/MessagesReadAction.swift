import Foundation

enum MessagesReadAction: ClipDumpAction {
    static let kind = "messages-read"
    static let aliases = ["message-read", "msg-read", "messages", "sms-read", "messages-lire"]
    static let group = "messages"
    static let isReadAction = true
    static let usage = "@@messages-read[: count|contact]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let trimmed = spec.trimmingCharacters(in: .whitespaces)
        let limit = max(1, min(50, Int(trimmed) ?? 15))
        let filter = Int(trimmed) == nil ? spec : ""
        let res = NativeLifeBridge.messagesQuerySQLite(filter: filter, limit: limit)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MSG", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MSG", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
