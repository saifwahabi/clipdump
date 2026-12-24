import Foundation

enum WebSocketAction: ClipDumpAction {
    static let kind = "ws"
    static let aliases = ["websocket"]
    static let group = "devtools"
    static let permission: AIPermissionCategory? = .apiAndWs
    static let isReadAction = true
    static let usage = "@@ws: <ws://|wss://URL> [#confirm]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        if ctx.dryRun {
            logActionOk(badge: "WS", target: "dry-run \(spec)", detail: "skipped")
            return FrameOutcome(ok: true, badge: "WS", target: "dry-run \(spec)", detail: "skipped")
        }
        if !ctx.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ctx.tag.lowercased() == "confirm" {
            let auth = NativeLifeBridge.authorizeAIAction(
                category: .apiAndWs,
                title: L10n.t("Open WebSocket Request?", "Ouvrir la connexion WebSocket ?"),
                subtitle: spec,
                body: "URL: \(spec)\n\n\(ctx.body)",
                confirmLabel: L10n.t("Connect & Send", "Connecter"),
                allowInteractive: env.allowInteractivePrompt,
                batch: env.batch
            )
            guard auth.allowed else {
                logActionErr(index: ctx.index, digest: ctx.digest, msg: auth.reason)
                return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: auth.reason)
            }
        }
        let res = APIClientEngine.runOneShotWebSocket(urlRaw: spec, bodyRaw: ctx.body)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "WS", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "WS", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
