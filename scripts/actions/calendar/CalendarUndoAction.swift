```
import Foundation

enum CalendarUndoAction: ClipDumpAction {
    static let kind = "calendar-undo"
    static let aliases = ["cal-undo", "calendar-restore", "cal-restore", "calendrier-annuler"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarWrite
    static let usage = "@@calendar-undo"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let res = NativeLifeBridge.calendarUndo(
            dryRun: ctx.dryRun,
            allowInteractive: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.detail, detail: "restored")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "restored")
    }
}
```
