import Foundation

enum MessagesReadAction: ClipDumpAction {
    static let kind = "messages-read"
    static let aliases = ["message-read", "msg-read", "messages", "sms-read", "messages-lire"]
    static let group = "messages"
    static let isReadAction = true
    static let usage = "@@messages-read[: count|contact] [| count] [#ocr] [#images] [#no-ocr]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let first = parts.first ?? ""
        let limit: Int
        let filter: String
        if parts.count >= 2, let n = Int(parts[1]) {
            filter = first
            limit = max(1, min(50, n))
        } else if let n = Int(first) {
            filter = ""
            limit = max(1, min(50, n))
        } else {
            filter = first
            limit = 15
        }
        let res = NativeLifeBridge.messagesQuerySQLite(filter: filter, limit: limit, tag: ctx.tag)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MSG", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MSG", target: res.summary, detail: "copied", clipboardOutput: res.payload, clipboardImageURLs: res.imageURLs)
    }
}
