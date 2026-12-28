import Foundation

enum PlanCreateAction: ClipDumpAction {
    static let kind = "plan"
    static let aliases = ["plan-create", "plan-new", "plan-write", "plan-full", "plan-creer", "plan-ecrire", "goal", "goal-create", "goal-new", "goal-write", "objectif", "roadmap", "checklist", "feuille-de-route"]
    static let group = "plans"
    static let usage = "@@plan: <Title> [#append]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let parsed = parsePlanItems(from: ctx.body)
        let title = ctx.target.isEmpty ? "Current Plan" : ctx.target
        let appendMode = ["append", "add", "ajouter"].contains(ctx.tag.lowercased())
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if !ctx.dryRun {
            _ = PlanStore.shared.upsertPlan(
                projectPath: ctx.root.path,
                title: title,
                goal: parsed.goal,
                rawContent: ctx.body,
                items: parsed.items,
                authorAI: actor,
                append: appendMode
            )
        }
        let detail = parsed.items.isEmpty
            ? "\(ctx.body.count) chars\(ctx.dryRun ? " · dry-run" : "")"
            : "\(parsed.items.count) task(s)\(ctx.dryRun ? " · dry-run" : "")"
        logActionOk(badge: "PLAN", target: title, detail: detail)
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: title,
            detail: detail,
            changes: [ActionChangeItem(label: title, before: "", after: clipSnippet(ctx.body))]
        )
    }
}
