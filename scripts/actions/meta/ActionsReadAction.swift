import Foundation

enum ActionsReadAction: ClipDumpAction {
    static let kind = "actions-read"
    static let aliases = ["actions", "action-read", "action-help", "help", "aide"]
    static let group = "meta"
    static let isReadAction = true
    static let usage = "@@actions-read[: <group|action>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let query = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = ActionCatalog.exportCatalogMarkdown(query: query)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "DUMP", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "DUMP", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
