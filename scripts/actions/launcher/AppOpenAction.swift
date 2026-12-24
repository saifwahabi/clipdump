import Foundation

enum AppOpenAction: ClipDumpAction {
    static let kind = "app-open"
    static let aliases = ["launch", "open-app", "ouvrir-app"]
    static let group = "launcher"
    static let usage = "@@app-open: <App>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.openApp(nameRaw: spec, dryRun: ctx.dryRun)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "APP", target: res.detail, detail: "launched")
        return FrameOutcome(ok: true, badge: "APP", target: res.detail, detail: "launched")
    }
}
