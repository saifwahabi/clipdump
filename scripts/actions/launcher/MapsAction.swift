import Foundation

enum MapsAction: ClipDumpAction {
    static let kind = "maps"
    static let aliases = ["map", "place", "carte", "lieu"]
    static let group = "launcher"
    static let usage = "@@maps: <place> [#apple]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.openMapsPlace(query: spec, tag: ctx.tag, dryRun: ctx.dryRun)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "MAPS", target: res.detail, detail: "opened")
        return FrameOutcome(ok: true, badge: "MAPS", target: res.detail, detail: "opened")
    }
}
