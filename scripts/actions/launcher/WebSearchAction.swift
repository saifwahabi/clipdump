import Foundation

enum WebSearchAction: ClipDumpAction {
    static let kind = "web-search"
    static let aliases = ["google", "search-web", "youtube", "chercher-web"]
    static let group = "launcher"
    static let usage = "@@web-search: <q> [| App] [#google|#youtube|#maps|#github|#perplexity]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.openWebSearch(spec: spec, tag: ctx.tag, dryRun: ctx.dryRun)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "WEB", target: res.detail, detail: "opened")
        return FrameOutcome(ok: true, badge: "WEB", target: res.detail, detail: "opened")
    }
}
