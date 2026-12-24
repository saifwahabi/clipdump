import Foundation

enum AiAction: ClipDumpAction {
    static let kind = "ai"
    static let aliases = ["agent", "model", "ia"]
    static let group = "meta"
    static let usage = "@@ai: <ModelName>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let aiLabel = ctx.target.isEmpty ? (env.aiActor.isEmpty ? ctx.source : env.aiActor) : ctx.target
        logActionOk(badge: "AI", target: aiLabel, detail: ctx.body.isEmpty ? "attributed" : "\(ctx.body.count) chars")
        return FrameOutcome(
            ok: true,
            badge: "AI",
            target: aiLabel,
            detail: ctx.body.isEmpty ? "attributed" : "\(ctx.body.count) chars",
            changes: ctx.body.isEmpty ? [] : [ActionChangeItem(label: aiLabel, before: "", after: clipSnippet(ctx.body))]
        )
    }
}
