import Foundation

struct ActionEnv {
let isStandalone: Bool
let allowInteractivePrompt: Bool
let aiActor: String
let onState: ((RouterState) -> Void)?
let batch: BatchPermissionContext?
init(
isStandalone: Bool = false,
allowInteractivePrompt: Bool = true,
aiActor: String = "",
onState: ((RouterState) -> Void)? = nil,
batch: BatchPermissionContext? = nil
) {
self.isStandalone = isStandalone
self.allowInteractivePrompt = allowInteractivePrompt
self.aiActor = aiActor
self.onState = onState
self.batch = batch
}
}

protocol ClipDumpAction {
static var kind: String { get }
static var aliases: [String] { get }
static var group: String { get }
static var permission: AIPermissionCategory? { get }
static var isReadAction: Bool { get }
static var usage: String { get }
static var description: String { get }
static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome
}

extension ClipDumpAction {
static var aliases: [String] { [] }
static var permission: AIPermissionCategory? { nil }
static var isReadAction: Bool { false }
static var description: String { ActionCatalog.description(for: kind) }
}

enum ActionRegistry {
static let all: [ClipDumpAction.Type] = [
        // devtools
        ApiSecretsAction.self,
        ApiAction.self,
        WebSocketAction.self,
        // meta
        AiAction.self,
        AuditAction.self,
        ResumeAction.self,
        ActionsReadAction.self,
        // launcher
        OpenAction.self,
        RevealAction.self,
        AppOpenAction.self,
        MapsAction.self,
        MapsRouteAction.self,
        WebSearchAction.self,
        ShortcutAction.self,

        // contacts
        ContactsFindAction.self,
        ContactsAddAction.self,
        ContactsEditAction.self,
        ContactsDeleteAction.self,
        // messages
        MessagesReadAction.self,
        MessagesFindAction.self,
        MessagesDraftAction.self,
        MessagesSendAction.self,
        // calendar
        CalendarListAction.self,
        CalendarCalCreateAction.self,
        CalendarCalEditAction.self,
        CalendarCalDeleteAction.self,
        CalendarReadAction.self,
        CalendarFindAction.self,
        CalendarFreeAction.self,
        CalendarConflictsAction.self,
        CalendarAddAction.self,
        CalendarPlaceAction.self,
        CalendarEditAction.self,
        CalendarMoveAction.self,
        CalendarDeleteAction.self,
        CalendarClearAction.self,
        CalendarUndoAction.self,
        CalendarBatchAction.self,
        // reminders
        RemindersListsAction.self,
        RemindersReadAction.self,
        RemindersFindAction.self,
        RemindersAddAction.self,
        RemindersEditAction.self,
        RemindersMoveAction.self,
        RemindersDoneAction.self,
        RemindersUndoAction.self,
        RemindersDeleteAction.self,
        // mail
        MailReadAction.self,
        MailFindAction.self,
        MailOpenAction.self,
        MailDraftAction.self,
        MailReplyAction.self,
        MailSendAction.self,
        MailMarkAction.self,
        MailMoveAction.self,
        MailDeleteAction.self,
        // files
        FileTreeAction.self,
        GrepAction.self,
        ReadAction.self,
        DocsAction.self,
        DocOpsAction.self,
        DocAddAction.self,
        DocTocAction.self,
        FullAction.self,
        ReplaceAction.self,
        InsertAction.self,
        MoveAction.self,
        DeleteAction.self,
        RestoreAction.self,
        // shell
        CommandAction.self,
        TerminalAction.self,
        GitAction.self,
        // plans / goals
        PlanTreeAction.self,
        PlanReadAction.self,
        PlanNextAction.self,
        PlanSearchAction.self,
        PlanCreateAction.self,
        GoalChildAction.self,
        GoalLinkAction.self,
        GoalUnlinkAction.self,
        PlanCheckAction.self,
        PlanUncheckAction.self,
        PlanToggleAction.self,
        PlanAddAction.self,
        PlanGroupAction.self,
        PlanTasksAction.self,
        PlanScheduleAction.self,
        PlanUnscheduleAction.self,
        PlanRemindAction.self,
        PlanSyncAction.self,
        PlanTimeReportAction.self,
        PlanReplaceAction.self,
        PlanInsertAction.self,
        PlanMoveAction.self,
        PlanDeleteAction.self,
        // skills
        SkillTreeAction.self,
        SkillReadAction.self,
        SkillSearchAction.self,
        SkillCreateAction.self,
        SkillEditAction.self,
        SkillInsertAction.self,
        SkillMoveAction.self,
        SkillDeleteAction.self,
        SkillEnableAction.self,
        SkillDisableAction.self
    ]
static func normalizeAlias(_ raw: String) -> String {
return raw
.folding(options: .diacriticInsensitive, locale: nil)
.lowercased()
.trimmingCharacters(in: .whitespacesAndNewlines)
}
private static let lookup: [String: ClipDumpAction.Type] = {
var map: [String: ClipDumpAction.Type] = [:]
for action in all {
map[normalizeAlias(action.kind)] = action
for alias in action.aliases {
map[normalizeAlias(alias)] = action
}
}
return map
}()
static let readKinds: Set<String> = Set(all.filter { $0.isReadAction }.map { $0.kind })
static func resolve(_ rawKind: String) -> ClipDumpAction.Type? {
return lookup[normalizeAlias(rawKind)]
}
static func canonicalKind(for rawKind: String) -> String? {
return resolve(rawKind)?.kind
}
static func isReadAction(_ rawKind: String) -> Bool {
return resolve(rawKind)?.isReadAction ?? false
}
static func permissionCategory(for rawKind: String) -> AIPermissionCategory? {
return resolve(rawKind)?.permission
}
static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome? {
guard let action = resolve(ctx.kind) else { return nil }
return action.execute(ctx, env: env)
}
}
