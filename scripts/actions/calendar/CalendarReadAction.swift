import Foundation

enum CalendarReadAction: ClipDumpAction {
    static let kind = "calendar-read"
    static let aliases = ["cal-read", "calendar", "cal", "calendrier-lire", "calendrier"]
    static let group = "calendar"
    static let isReadAction = true
    static let usage = "@@calendar-read[: today|tomorrow|7d|30d|YYYY-MM-DD|A..B]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarRead(query: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
