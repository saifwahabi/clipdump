import Foundation

enum ResumeAction: ClipDumpAction {
    static let kind = "resume"
    static let aliases = ["bilan", "synthese"]
    static let group = "meta"
    static let usage = "@@resume[: <label>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let title = ctx.rawRest.isEmpty ? "@@resume" : "@@resume: \(ctx.rawRest)"
        logActionOk(badge: "RESUME", target: title, detail: "\(ctx.body.count) chars")
        for line in ctx.body.components(separatedBy: "\n") {
            print("\(ui.cyan("│"))    \(ui.yellow("◆")) \(line)")
        }
        appendAuditLog(root: ctx.root, file: "resume.log", title: "## \(title)", body: ctx.body, source: ctx.source, dryRun: ctx.dryRun)
        return FrameOutcome(ok: true, badge: "RESUME", target: title, detail: "\(ctx.body.count) chars")
    }
}
