import Foundation

enum ApiSecretsAction: ClipDumpAction {
    static let kind = "api-secrets"
    static let aliases = ["secrets", "secret-list"]
    static let group = "devtools"
    static let isReadAction = true
    static let usage = "@@api-secrets"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let names = APISecretVault.listNames()
        let body = names.isEmpty
            ? "(no secrets stored — add keys in Clip Dump → Settings → API Secrets)"
            : names.map { "- `\($0)` -> `{{secret:\($0)}}`" }.joined(separator: "\n")
        let payload = "# API SECRETS (\(names.count) key(s) — names only)\n\n\(body)"
        logActionOk(badge: "API", target: "\(names.count) secret name(s)", detail: "copied")
        return FrameOutcome(
            ok: true,
            badge: "API",
            target: "\(names.count) secret name(s)",
            detail: "copied",
            clipboardOutput: payload
        )
    }
}
