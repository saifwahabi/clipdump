```
import Foundation

enum CalendarConflictsAction: ClipDumpAction {
    static let kind = "calendar-conflicts"
    static let aliases = ["cal-conflicts", "calendar-overlaps", "cal-overlaps", "calendrier-conflits"]
    static let group = "calendar"
    static let isReadAction = true
    static let usage = "@@calendar-conflicts[: today|tomorrow|7d|YYYY-MM-DD|A..B | min_buffer_min]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarConflicts(spec: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
```
