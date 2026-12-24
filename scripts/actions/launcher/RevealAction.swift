import Foundation

enum RevealAction: ClipDumpAction {
    static let kind = "reveal"
    static let aliases = ["finder", "show-in-finder", "montrer"]
    static let group = "launcher"
    static let usage = "@@reveal: <relative_path>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.revealInFinder(pathRaw: spec, root: ctx.root, dryRun: ctx.dryRun)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "FINDER", target: res.detail, detail: "revealed")
        return FrameOutcome(ok: true, badge: "FINDER", target: res.detail, detail: "revealed")
    }
}
