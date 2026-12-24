import Foundation

enum ApiAction: ClipDumpAction {
    static let kind = "api"
    static let aliases = ["http", "rest", "fetch-api"]
    static let group = "devtools"
    static let permission: AIPermissionCategory? = .apiAndWs
    static let isReadAction = true
    static let usage = "@@api: <METHOD> <URL> [#confirm]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let req = APIClientEngine.parseAPIFrame(spec: spec, body: ctx.body)
        guard !req.url.isEmpty else {
            let msg = "api requires `<METHOD> <URL>` or `<URL>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let isMutating = ["POST", "PUT", "PATCH", "DELETE"].contains(req.method.uppercased())
        if ctx.dryRun {
            logActionOk(badge: "API", target: "dry-run \(req.method) \(req.url)", detail: "skipped")
            return FrameOutcome(ok: true, badge: "API", target: "dry-run \(req.method) \(req.url)", detail: "skipped")
        }
        if isMutating || ctx.tag.lowercased() == "confirm" {
            let auth = NativeLifeBridge.authorizeAIAction(
                category: .apiAndWs,
                title: L10n.t("Send \(req.method) API Request?", "Envoyer la requête API \(req.method) ?"),
                subtitle: req.url,
                body: APIClientEngine.formatRequestAsFrame(req),
                confirmLabel: L10n.t("Send Request", "Envoyer"),
                allowInteractive: env.allowInteractivePrompt,
                batch: env.batch
            )
            guard auth.allowed else {
                logActionErr(index: ctx.index, digest: ctx.digest, msg: auth.reason)
                return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: auth.reason)
            }
        }
        let res = APIClientEngine.executeSync(req)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        let payload = APIClientEngine.formatClipboardMarkdown(spec: req, res: res)
        let targetDesc = "\(req.method) \(req.url) -> \(res.statusCode)"
        logActionOk(badge: "API", target: targetDesc, detail: "\(res.latencyMs)ms")
        return FrameOutcome(ok: true, badge: "API", target: targetDesc, detail: "copied", clipboardOutput: payload)
    }
}
