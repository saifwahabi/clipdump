import Foundation

enum PlanTimeReportAction: ClipDumpAction {
    static let kind = "goal-time-report"
    static let aliases = ["goal-time", "plan-time-report", "plan-time"]
    static let group = "goals"
    static let isReadAction = true
    static let usage = "@@goal-time-report[: Title]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let query = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = PlanStore.shared.timeReportPayload(projectPath: ctx.root.path, titleQuery: query)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: query.isEmpty ? ctx.kind : query, detail: res.error)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: "time report copied")
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: res.title,
            detail: "copied to clipboard",
            clipboardOutput: res.payload,
            changes: [ActionChangeItem(label: "Time Report", before: "", after: clipSnippet(res.payload))]
        )
    }
}
