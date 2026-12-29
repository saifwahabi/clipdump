import Foundation

enum GoalLinkAction: ClipDumpAction {
    static let kind = "goal-link"
    static let aliases = ["plan-link", "objectif-lier"]
    static let group = "goals"
    static let usage = "@@goal-link: <ParentGoal> -> <ChildGoal>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let raw = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = raw.components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            let msg = "goal-link requires `<ParentGoal> -> <ChildGoal>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "GOAL", target: raw, detail: "dry-run link")
            return FrameOutcome(ok: true, badge: "GOAL", target: raw, detail: "dry-run")
        }
        let res = PlanStore.shared.linkPlan(projectPath: ctx.root.path, parentQuery: parts[0], childQuery: parts[1])
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: raw, detail: res.error)
        }
        logActionOk(badge: "GOAL", target: res.detail, detail: "linked")
        return FrameOutcome(ok: true, badge: "GOAL", target: res.detail, detail: "linked")
    }
}
