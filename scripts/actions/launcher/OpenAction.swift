import Foundation

enum OpenAction: ClipDumpAction {
    static let kind = "open"
    static let aliases = ["open-url", "link", "url", "ouvrir-lien", "lien"]
    static let group = "launcher"
    static let permission: AIPermissionCategory? = .linksAndShortcuts
    static let usage = "@@open: <url> [| App]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.openLink(spec: spec, root: ctx.root, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "OPEN", target: res.detail, detail: "opened")
        return FrameOutcome(ok: true, badge: "OPEN", target: res.detail, detail: "opened")
    }
}
