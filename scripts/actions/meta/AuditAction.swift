import Foundation

enum AuditAction: ClipDumpAction {
    static let kind = "audit"
    static let aliases = ["verifier", "controle"]
    static let group = "meta"
    static let usage = "@@audit[: <label>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let title = ctx.rawRest.isEmpty ? "@@audit" : "@@audit: \(ctx.rawRest)"
        logActionOk(badge: "AUDIT", target: title, detail: "\(ctx.body.count) chars")
        for line in ctx.body.components(separatedBy: "\n") {
            print("\(ui.cyan("│"))    \(ui.magenta("▸")) \(line)")
        }
        appendAuditLog(root: ctx.root, file: "audits.log", title: "## \(title)", body: ctx.body, source: ctx.source, dryRun: ctx.dryRun)
        return FrameOutcome(ok: true, badge: "AUDIT", target: title, detail: "\(ctx.body.count) chars")
    }
}
