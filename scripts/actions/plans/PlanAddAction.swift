import Foundation

enum PlanAddAction: ClipDumpAction {
    static let kind = "goal-add"
    static let aliases = ["goal-sub", "goal-child", "plan-add", "plan-sub", "plan-child"]
    static let group = "goals"
    static let usage = "@@goal-add: [Title] | <parent_id|group:Name> | <Task ~dur> [| note]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let raw = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let title: String
        let targetSpec: String
        let taskText: String
        let note: String

        if parts.count >= 4 {
            title = parts[0]
            targetSpec = parts[1]
            taskText = parts[2]
            note = parts[3]
        } else if parts.count == 3 {
            title = parts[0]
            targetSpec = parts[1]
            taskText = parts[2]
            note = ""
        } else if parts.count == 2 {
            title = ""
            targetSpec = parts[0]
            taskText = parts[1]
            note = ""
        } else {
            title = ""
            targetSpec = ""
            taskText = parts.first ?? ""
            note = ""
        }

        guard !taskText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let msg = "plan-add requires `[Title] | <parent_id|group:Name> | <Task ~dur> [| note]`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }

        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: title.isEmpty ? "Active Goal" : title, detail: "dry-run add \(taskText)")
            return FrameOutcome(ok: true, badge: "PLAN", target: title.isEmpty ? "Active Goal" : title, detail: "dry-run")
        }

        let res = PlanStore.shared.addTaskQuick(projectPath: ctx.root.path, titleQuery: title, targetSpec: targetSpec, taskText: taskText, note: note, byAI: actor)
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.detail)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.detail)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: res.detail)
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: res.detail, changes: res.changes)
    }
}
