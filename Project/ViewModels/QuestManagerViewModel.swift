//
//  QuestManagerViewModel.swift
//  LootList
//
//  Created by Ben Mackin on 7/21/26.
//

import Foundation
import Observation
import OSLog

enum QuestEditLockedError: LocalizedError {
    case lockedFields

    var errorDescription: String? {
        switch self {
        case .lockedFields:
            "This quest has log entries. Reward, bonus, schedule, and assignee are locked."
        }
    }
}

@MainActor
@Observable
final class QuestManagerViewModel {
    private let logger = Logger(category: "QuestManagerVM")
    private(set) var templates: [QuestTemplateCache] = []

    private(set) var activeAssignments: [QuestCache] = []

    // WHY: when sweepExpiredQuests defers due to incomplete paid-week data, banner signals stale expiry until next sync.
    private(set) var sweepDeferred: Bool = false

    private(set) var isLoading: Bool = false

    private(set) var loadError: String?

    private let questService: QuestService
    private let appState: AppState
    private let heroBoardService: HeroBoardService

    init(questService: QuestService, familyService _: FamilyService? = nil, appState: AppState) {
        self.questService = questService
        self.appState = appState
        heroBoardService = HeroBoardService(questService: questService)
        sweepDeferred = questService.sweepDeferred
        questService.onSweepDeferred = { [weak self] deferred in
            self?.sweepDeferred = deferred
        }
    }

    func load() async {
        guard appState.family != nil else {
            templates = []
            activeAssignments = []
            return
        }
        // Non-nil family: rely on `.onChange(of: cached*)` → `rebuildLists`.
    }

    func rebuildLists(templates: [QuestTemplateCache], assignments: [QuestCache]) {
        self.templates = templates
        activeAssignments = assignments
    }

    func createTemplate(name: String,
                        description: String,
                        defaultGold: Int64,
                        xpReward: Int,
                        schedule: QuestSchedule,
                        specificDays: [String],
                        targetCount: Int = 1,
                        isAllOrNothing: Bool = false,
                        approvalMode: ApprovalMode,
                        effort: Int = 1) async throws
    {
        guard let parent = appState.currentProfile,
              let family = appState.family
        else {
            throw QuestServiceError.missingSession
        }
        // WHY clamp: display-only effort stays in 1-3 dots; legacy values degrade safely.
        let clampedEffort = min(max(effort, 1), 3)
        _ = try await questService.templateService.createTemplate(
            name: name,
            description: description,
            defaultGold: defaultGold,
            xpReward: xpReward,
            schedule: schedule,
            specificDays: specificDays,
            targetCount: targetCount,
            isAllOrNothing: isAllOrNothing,
            approvalMode: approvalMode,
            effortLevel: clampedEffort,
            createdBy: parent,
            family: family
        )
    }

    func updateTemplate(_ template: QuestTemplate) async throws {
        _ = try await questService.updateTemplate(template)
    }

    func deactivateTemplate(_ template: QuestTemplate) async throws {
        _ = try await questService.deactivateTemplate(template)
    }

    func reactivateTemplate(_ template: QuestTemplate) async throws {
        var active = template
        active.isActive = true
        _ = try await questService.updateTemplate(active)
    }

    func assignQuest(template: QuestTemplate,
                     assignee: Profile,
                     goldOverride: Int64?,
                     xpOverride: Int?,
                     approvalOverride: ApprovalMode?,
                     isAllOrNothingOverride: Bool? = nil,
                     nameOverride: String? = nil,
                     weekOf: Date) async throws
    {
        guard let parent = appState.currentProfile,
              let family = appState.family
        else {
            throw QuestServiceError.missingSession
        }
        _ = try await questService.assignQuest(
            template: template,
            assignee: assignee,
            goldOverride: goldOverride,
            xpOverride: xpOverride,
            approvalOverride: approvalOverride,
            isAllOrNothingOverride: isAllOrNothingOverride,
            nameOverride: nameOverride,
            weekOf: weekOf,
            createdBy: parent,
            family: family
        )
    }

    struct QuickQuestInput {
        var name: String
        var description: String
        var assignee: Profile
        var goldReward: Int64
        var xpReward: Int
        var scheduleType: QuestSchedule
        var specificDays: [String] = []
        var targetCount: Int = 1
        var isAllOrNothing: Bool = false
        var approvalMode: ApprovalMode
        var weekOf: Date
    }

    struct UpdateQuestInput {
        var name: String?
        var descriptionText: String?
        var goldReward: Int64
        var xpReward: Int
        var scheduleType: QuestSchedule
        var specificDays: [String] = []
        var targetCount: Int = 1
        var isAllOrNothing: Bool
        var approvalMode: ApprovalMode
        /// nil leaves the assignee untouched: a Hero Board quest keeps its placeholder assignee.
        var assignee: Profile?
        var allowLockedFieldsOverride: Bool = false
        var propagateToTemplate: Bool = false
    }

    func assignQuickQuest(_ input: QuickQuestInput) async throws {
        guard let parent = appState.currentProfile,
              let family = appState.family
        else {
            throw QuestServiceError.missingSession
        }
        _ = try await questService.assignQuickQuest(
            name: input.name,
            description: input.description,
            assignee: input.assignee,
            goldReward: input.goldReward,
            xpReward: input.xpReward,
            scheduleType: input.scheduleType,
            specificDays: input.specificDays,
            targetCount: input.targetCount,
            isAllOrNothing: input.isAllOrNothing,
            approvalMode: input.approvalMode,
            weekOf: input.weekOf,
            createdBy: parent,
            family: family
        )
    }

    func updateQuest(_ quest: Quest, input: UpdateQuestInput) async throws {
        guard appState.family != nil else {
            throw QuestServiceError.missingSession
        }

        // If quest has logs, only name and descriptionText may change
        if !input.allowLockedFieldsOverride {
            // WHY cache-only: edit lock must hold offline without network cost.
            let logs = questService.cachedQuestLogs(forQuest: quest)
            if !logs.isEmpty {
                // nil assignee means "no change", so a board quest never trips the lock for reassignment.
                let assigneeChanged = input.assignee.map { quest.assignee.recordID != $0.id } ?? false
                let fieldsChanged = quest.goldReward != input.goldReward
                    || quest.xpReward != input.xpReward
                    || quest.scheduleType != input.scheduleType
                    || quest.targetCount != input.targetCount
                    || assigneeChanged
                    || quest.isAllOrNothing != input.isAllOrNothing
                if fieldsChanged {
                    throw QuestEditLockedError.lockedFields
                }
            }
        }

        var updated = quest
        updated.name = input.name
        updated.descriptionText = input.descriptionText
        updated.goldReward = input.goldReward
        updated.xpReward = input.xpReward
        updated.scheduleType = input.scheduleType
        updated.targetCount = input.targetCount
        updated.isAllOrNothing = input.isAllOrNothing
        updated.approvalMode = input.approvalMode
        // Assignee is updated by passing the record name to the service; nil keeps
        // the current assignee so a board quest cannot drift off the Hero Board.

        _ = try await questService.updateQuest(updated, newAssigneeRecordName: input.assignee?.id.recordName)

        let zoneID = quest.id.zoneID
        if input.propagateToTemplate, let templateCache = templates.first(where: { $0.recordName == quest.template.recordID.recordName }) {
            var template = templateCache.toQuestTemplate(zoneID: zoneID)
            template.scheduleType = input.scheduleType
            template.specificDays = input.scheduleType.requiresSpecificDays ? input.specificDays : []
            do {
                _ = try await questService.updateTemplate(template)
            } catch {
                logger.error("Failed to propagate template update: \(error, privacy: .private)")
            }
        }
    }

    func unassignQuest(_ quest: Quest) async throws {
        try await questService.unassignQuest(quest)
        activeAssignments.removeAll { $0.recordName == quest.id.recordName }
    }

    /// Posts an unassigned quest to the Hero Board — any hero can claim it,
    /// and it carries no due date.
    func postQuestToBoard(name: String,
                          description: String,
                          goldReward: Int64,
                          xpReward: Int,
                          approvalMode: ApprovalMode) async throws
    {
        guard let parent = appState.currentProfile,
              let family = appState.family
        else {
            throw QuestServiceError.missingSession
        }
        _ = try await heroBoardService.postToBoard(
            name: name,
            description: description,
            goldReward: goldReward,
            xpReward: xpReward,
            approvalMode: approvalMode,
            createdBy: parent,
            family: family
        )
    }

    private(set) var heroes: [ProfileCache] = []

    func rebuildHeroes(profiles: [ProfileCache]) {
        heroes = profiles.filter { $0.role == UserRole.hero.rawValue }
    }

    // MARK: - List Transforms (pure, no CloudKit)

    /// WHY single owner: the "__heroboard__" board placeholder must render as
    /// "Hero Board" everywhere; views consume this mapping, never re-implement it.
    static func heroDisplayTitle(forRecordName recordName: String, heroes: [ProfileCache]) -> String {
        recordName == HeroBoardService.boardAssigneeRecordName
            ? "Hero Board"
            : heroes.first { $0.recordName == recordName }?.displayName ?? "Unknown Hero"
    }

    /// WHY ViewModel-owned: hero-name lookup and hero grouping lived in the
    /// view body; one helper keeps table, list, and sidebar counts identical.
    func heroName(for recordName: String) -> String {
        Self.heroDisplayTitle(forRecordName: recordName, heroes: heroes)
    }

    /// Assignments grouped by hero with stable sorted keys for sectioned lists.
    func groupedAssignments(_ quests: [QuestCache]) -> [(key: String, quests: [QuestCache])] {
        let grouped = Dictionary(grouping: quests) { $0.assigneeRecordName }
        return grouped.keys.sorted().map { key in (key: key, quests: grouped[key] ?? []) }
    }
}
