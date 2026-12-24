import Foundation

enum CalendarFreeAction: ClipDumpAction {
    static let kind = "calendar-free"
    static let aliases = ["cal-free", "calendar-slots", "cal-slots", "calendrier-libre"]
    static let group = "calendar"
    static let isReadAction = true
    static let usage = "@@calendar-free[: today|tomorrow|7d|YYYY-MM-DD | min_min | HH:mm-HH:mm]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarFree(spec: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
