import Foundation

enum GrepAction: ClipDumpAction {
    static let kind = "grep"
    static let aliases = ["search", "find", "chercher", "rechercher", "trouver"]
    static let group = "files"
    static let isReadAction = true
    static let usage = "@@grep: <pattern> [in <dir_or_glob>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let rawQuery = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = runGrepSearch(root: ctx.root, rawQuery: rawQuery)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: rawQuery, detail: res.error)
        }

        let detail = "\(res.matchCount) matches across \(res.fileCount) files · copied"
        logActionOk(badge: "GREP", target: rawQuery, detail: detail)
        return FrameOutcome(
            ok: true,
            badge: "GREP",
            target: rawQuery,
            detail: detail,
            clipboardOutput: res.payload,
            changes: [ActionChangeItem(label: "Search", before: rawQuery, after: clipSnippet(res.payload))]
        )
    }
}
