import Foundation

enum PlanCreateAction: ClipDumpAction {
    static let kind = "goal"
    static let aliases = ["goal-create", "goal-new", "goal-write", "goal-full", "objectif", "plan", "plan-create", "plan-new", "plan-write", "plan-full", "plan-creer", "plan-ecrire", "roadmap", "checklist", "feuille-de-route"]
    static let group = "goals"
    static let usage = "@@goal: <Title> [#append] [#parent=<ParentGoal>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let parsed = parsePlanItems(from: ctx.body)
        let title = ctx.target.isEmpty ? "Current Goal" : ctx.target
        let tagTokens = ctx.tag.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        let appendMode = tagTokens.contains { ["append", "add", "ajouter"].contains($0.lowercased()) }
        var parentQuery: String? = nil
        for tok in tagTokens {
            let low = tok.lowercased()
            if low.hasPrefix("parent=") {
                if let eq = tok.firstIndex(of: "=") {
                    parentQuery = String(tok[tok.index(after: eq)...]).replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
                }
            }
        }
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if !ctx.dryRun {
            _ = PlanStore.shared.upsertPlan(
                projectPath: ctx.root.path,
                title: title,
                goal: parsed.goal,
                rawContent: ctx.body,
                items: parsed.items,
                authorAI: actor,
                append: appendMode,
                parentQuery: parentQuery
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
