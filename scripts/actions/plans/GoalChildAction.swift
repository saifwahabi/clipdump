import Foundation

enum GoalChildAction: ClipDumpAction {
    static let kind = "goal-child"
    static let aliases = ["plan-child-goal", "goal-subgoal", "subgoal", "objectif-enfant"]
    static let group = "goals"
    static let usage = "@@goal-child: <ParentGoal> | <ChildTitle>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let raw = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let parentQuery: String
        let childTitle: String
        if parts.count >= 2 {
            parentQuery = parts[0]
            childTitle = parts.dropFirst().joined(separator: " | ").trimmingCharacters(in: .whitespaces)
        } else {
            parentQuery = ""
            childTitle = parts.first ?? ""
        }
        guard !childTitle.isEmpty else {
            let msg = "goal-child requires `<ParentGoal> | <ChildTitle>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let parsed = parsePlanItems(from: ctx.body)
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if ctx.dryRun {
            logActionOk(badge: "GOAL", target: childTitle, detail: "dry-run child under \(parentQuery.isEmpty ? "active" : parentQuery)")
            return FrameOutcome(ok: true, badge: "GOAL", target: childTitle, detail: "dry-run")
        }
        let res = PlanStore.shared.createChildPlan(
            projectPath: ctx.root.path,
            parentQuery: parentQuery,
            childTitle: childTitle,
            goal: parsed.goal,
            rawContent: ctx.body,
            items: parsed.items,
            byAI: actor
        )
        guard res.ok, let child = res.child else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: childTitle, detail: res.error)
        }
        let detail = "under '\(res.parentTitle)' (\(child.relPath))"
        logActionOk(badge: "GOAL", target: child.title, detail: detail)
        return FrameOutcome(ok: true, badge: "GOAL", target: child.title, detail: detail, changes: [ActionChangeItem(label: detail, before: "", after: clipSnippet(ctx.body))])
    }
}
