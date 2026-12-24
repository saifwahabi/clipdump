import Foundation

enum SkillDisableAction: ClipDumpAction {
    static let kind = "skill-disable"
    static let aliases = ["skill-deactivate", "skill-desactiver", "competence-desactiver"]
    static let group = "skills"
    static let usage = "@@skill-disable: <target>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        return toggleSkillAction(ctx, enable: false)
    }
}
