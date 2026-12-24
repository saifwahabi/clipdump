import Foundation

enum MessagesFindAction: ClipDumpAction {
    static let kind = "messages-find"
    static let aliases = ["message-find", "msg-find", "msg-search", "messages-chercher"]
    static let group = "messages"
    static let isReadAction = true
    static let usage = "@@messages-find: <q> [| count] [#ocr] [#images] [#no-ocr]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let q = parts.first ?? ""
        let limit = max(1, min(50, (parts.count >= 2 ? Int(parts[1]) : nil) ?? 20))
        let res = NativeLifeBridge.messagesQuerySQLite(filter: q, limit: limit, tag: ctx.tag)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MSG", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MSG", target: res.summary, detail: "copied", clipboardOutput: res.payload, clipboardImageURLs: res.imageURLs)
    }
}
