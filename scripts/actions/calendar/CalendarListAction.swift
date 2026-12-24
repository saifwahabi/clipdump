import Foundation

enum CalendarListAction: ClipDumpAction {
    static let kind = "calendar-list"
    static let aliases = ["cal-list", "calendars", "calendrier-liste"]
    static let group = "calendar"
    static let isReadAction = true
    static let usage = "@@calendar-list"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let res = NativeLifeBridge.calendarList()
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
