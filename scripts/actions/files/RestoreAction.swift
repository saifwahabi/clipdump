import Foundation

enum RestoreAction: ClipDumpAction {
    static let kind = "restore"
    static let aliases = ["undo", "annuler", "restaurer"]
    static let group = "files"
    static let usage = "@@restore[: latest|<filename>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let query = ctx.target.trimmingCharacters(in: .whitespacesAndNewlines)
        let events = EventHistoryStore.shared.events.filter { $0.projectPath == ctx.root.path }
        if query.isEmpty || ["latest", "all", "derniere", "dernier"].contains(query.lowercased()) {
            guard let lastEv = events.first(where: { $0.actions.contains { ["NEW", "UPDATE", "DELETE", "MOVE"].contains($0.badge) } }) else {
                let msg = "no restorable events in workspace history"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: "restore", detail: msg)
            }
            let res = revertEventBatch(event: lastEv)
            if res.ok {
                logActionOk(badge: "RESTORE", target: "batch [\(lastEv.projectName)]", detail: res.message)
                return FrameOutcome(ok: true, badge: "RESTORE", target: "batch", detail: res.message)
            } else {
                logActionErr(index: ctx.index, digest: ctx.digest, msg: res.message)
                return FrameOutcome(ok: false, badge: "ERROR", target: "batch", detail: res.message)
            }
        } else {
            guard let (matchEv, matchAct) = events.lazy.compactMap({ ev -> (RouterEvent, RouterEventAction)? in
                guard let act = ev.actions.first(where: { $0.target.lowercased().contains(query.lowercased()) && ["NEW", "UPDATE", "DELETE", "MOVE"].contains($0.badge) }) else { return nil }
                return (ev, act)
            }).first else {
                let msg = "no restorable edit found for '\(query)'"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: msg)
            }
            let res = revertActivityAction(event: matchEv, action: matchAct)
            if res.ok {
                logActionOk(badge: "RESTORE", target: matchAct.target, detail: res.message)
                return FrameOutcome(ok: true, badge: "RESTORE", target: matchAct.target, detail: res.message)
            } else {
                logActionErr(index: ctx.index, digest: ctx.digest, msg: res.message)
                return FrameOutcome(ok: false, badge: "ERROR", target: matchAct.target, detail: res.message)
            }
        }
    }
}
