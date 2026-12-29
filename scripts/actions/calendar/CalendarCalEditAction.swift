import Foundation

enum CalendarCalEditAction: ClipDumpAction {
    static let kind = "calendar-cal-edit"
    static let aliases = ["cal-rename", "calendar-rename", "calendrier-renommer"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarWrite
    static let usage = "@@calendar-cal-edit: <Name> [| <new_name>] [| <color>] (or body title:/color:)"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarEditCalendar(
            spec: spec,
            body: ctx.body,
            dryRun: ctx.dryRun,
            allowInteractive: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.detail, detail: "calendar updated")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "calendar updated")
    }
}
