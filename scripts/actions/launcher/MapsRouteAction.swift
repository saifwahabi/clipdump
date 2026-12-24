import Foundation

enum MapsRouteAction: ClipDumpAction {
    static let kind = "maps-route"
    static let aliases = ["directions", "route", "itineraire", "trajet"]
    static let group = "launcher"
    static let usage = "@@maps-route: <from> -> <to> [| transit|walk|drive] [#apple]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.openMapsRoute(spec: spec, tag: ctx.tag, dryRun: ctx.dryRun)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "ROUTE", target: res.detail, detail: "opened")
        return FrameOutcome(ok: true, badge: "ROUTE", target: res.detail, detail: "opened")
    }
}
