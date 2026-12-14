//
//  HeroBoardService.swift
//  LootList
//
//  Created by Ben Mackin on 8/24/26.
//

import CloudKit
import Foundation
import os
import Synchronization

/// Outcome of a board-claim attempt. A lost race is not an error: server-wins
/// conflict resolution reveals the other claimer via ingest, so the loser
/// simply re-renders.
enum HeroBoardClaimOutcome: Equatable, Sendable {
    case claimed
    case lostToAnotherHero
}

/// Domain error for Hero Board claim failures. Services map `CKError`/
/// `CloudKitServiceError.serverRecordChanged` to this type so ViewModels never
/// observe the CloudKit error taxonomy.
enum BoardClaimError: Error, Equatable, Sendable, LocalizedError {
    case lostToAnotherHero

    var errorDescription: String? {
        switch self {
        case .lostToAnotherHero:
            "Another hero claimed this quest"
        }
    }
}

@MainActor
@Observable
final class HeroBoardService {
    /// Placeholder assignee for unassigned Hero Board quests.
    static let boardAssigneeRecordName = "__heroboard__"

    /// True when the quest is posted on the Hero Board (unassigned).
    static func isBoardQuest(_ quest: Quest) -> Bool {
        quest.assignee.recordID.recordName == boardAssigneeRecordName
    }

    /// WHY single source: cache rows carry the assignee as a record-name string,
    /// so route the board check through the same predicate as the domain type.
    static func isBoardQuest(_ cached: QuestCache) -> Bool {
        cached.assigneeRecordName == boardAssigneeRecordName
    }

    /// Count of AVAILABLE board quests (active, placeholder assignee, no claim
    /// stamp) from rows a view already queried. WHY single owner: child views
    /// pass their @Query rows and read the count — board derivation lives here
    /// and is never reimplemented downstream.
    static func availableBoardQuestCount(from rows: [QuestCache]) -> Int {
        rows.filter { row in
            row.isActive && Self.isBoardQuest(row) && row.claimedByProfileRecordName == nil
        }.count
    }

    /// WHY boundary-only: snapshots rebuild the domain for claim/revoke without touching live storage.
    static func domainQuest(from snapshot: BoardQuestSnapshot, zoneID: CKRecordZone.ID) -> Quest {
        var quest = Quest(
            template: CKRecord.Reference(recordID: CKRecord.ID(recordName: snapshot.templateRecordName, zoneID: zoneID), action: .none),
            assignee: CKRecord.Reference(recordID: CKRecord.ID(recordName: snapshot.assigneeRecordName, zoneID: zoneID), action: .none),
            goldReward: snapshot.goldReward,
            xpReward: snapshot.xpReward,
            scheduleType: QuestSchedule(rawValue: snapshot.scheduleType) ?? .weeklyFlexible,
            targetCount: snapshot.targetCount,
            isAllOrNothing: snapshot.isAllOrNothing,
            approvalMode: ApprovalMode(rawValue: snapshot.approvalMode) ?? .autoApprove,
            weekOf: snapshot.weekOf,
            createdBy: CKRecord.Reference(recordID: CKRecord.ID(recordName: snapshot.createdByRecordName, zoneID: zoneID), action: .none),
            family: CKRecord.Reference(recordID: CKRecord.ID(recordName: snapshot.familyRecordName, zoneID: zoneID), action: .none),
            name: snapshot.questName,
            descriptionText: snapshot.descriptionText,
            xpBanked: snapshot.xpBanked,
            claimedByProfileRecordName: snapshot.claimedByProfileRecordName,
            claimedAt: snapshot.claimedAt,
            id: CKRecord.ID(recordName: snapshot.recordName, zoneID: zoneID)
        )
        quest.changeTag = snapshot.changeTag
        return quest
    }

    /// WHY instance shim: view models hold the service but should not reimplement snapshot conversion.
    func domainQuest(from snapshot: BoardQuestSnapshot, zoneID: CKRecordZone.ID) -> Quest {
        Self.domainQuest(from: snapshot, zoneID: zoneID)
    }

    private let logger = Logger(category: "HeroBoard")

    private let questService: QuestService
    let cacheService: CacheService
    let syncCoordinator: any SyncEnqueuing
    let appState: AppState

    private var cloudKit: any CloudKitServiceProtocol {
        questService.cloudKitReference
    }

    var toastManager: ToastManager? {
        questService.toastManager
    }

    /// Record names of quests with a claim save currently in flight. Local
    /// double-submit guard: a second tap for the same quest while the first
    /// save is pending is a no-op instead of a duplicate write.
    private let inFlightClaims = Mutex<Set<String>>([])

    init(
        questService: QuestService,
        cacheService: CacheService,
        syncCoordinator: any SyncEnqueuing,
        appState: AppState
    ) {
        self.questService = questService
        self.cacheService = cacheService
        self.syncCoordinator = syncCoordinator
        self.appState = appState
    }

    /// Convenience for read-only callers and legacy ViewModel init paths that
    /// construct via QuestService alone. Resolves mandatory dependencies from
    /// the already-wired QuestService instance.
    convenience init(questService: QuestService) {
        self.init(
            questService: questService,
            cacheService: questService.cacheService,
            syncCoordinator: questService.syncCoordinator,
            appState: questService.appState
        )
    }

    // MARK: - Reads

    /// Fetches active unassigned quests available on the Hero Board.
    func fetchBoardQuests(family: Family) -> [Quest] {
        cacheService.fetchQuests(family: family.id.recordName)
            .filter(\.isActive)
            .map { $0.toQuest(zoneID: family.id.zoneID) }
            .filter(Self.isBoardQuest)
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Unclaimed board quests available for any hero to grab.
    func fetchAvailableBoardQuests(family: Family) -> [Quest] {
        fetchBoardQuests(family: family).filter { $0.claimedByProfileRecordName == nil }
    }

    /// Board quests already claimed, grouped by claiming hero's record name.
    /// Claim reassignment moves claimed quests off the board placeholder, so
    /// they surface through the claim stamp instead of the board predicate.
    func fetchClaimedBoardQuests(family: Family) -> [String: [Quest]] {
        var grouped: [String: [Quest]] = [:]
        let activeQuests = cacheService.fetchQuests(family: family.id.recordName)
            .filter(\.isActive)
            .map { $0.toQuest(zoneID: family.id.zoneID) }
        for quest in activeQuests {
            if let claimer = quest.claimedByProfileRecordName, !claimer.isEmpty {
                grouped[claimer, default: []].append(quest)
            }
        }
        for claimant in grouped.keys {
            grouped[claimant]?.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
        return grouped
    }

    // MARK: - Claims

    /// Optimistically stamps quest claim in local cache and enqueues CloudKit
    /// save. The claim also reassigns the quest to the hero so it leaves the
    /// board predicate and arrives on the hero's checklist.
    @discardableResult
    func claim(_ quest: Quest, by hero: Profile) async throws -> HeroBoardClaimOutcome {
        do {
            try ActiveFamilyScopeGuard.requireActiveFamilyScope(
                familyRef: quest.family,
                zoneID: quest.id.zoneID,
                appState: appState,
                cloudKit: cloudKit
            )

            let key = quest.id.recordName
            let inserted = inFlightClaims.withLock { $0.insert(key).inserted }
            guard inserted else {
                // Same-device double-tap while the first save is pending: the
                // optimistic row is already ours.
                return .claimed
            }
            defer { _ = inFlightClaims.withLock { $0.remove(key) } }

            var current = quest
            if let cached = cacheService.fetchQuest(recordName: key, family: quest.family.recordID.recordName) {
                current = cached.toQuest(zoneID: quest.id.zoneID)
            }

            if let claimer = current.claimedByProfileRecordName, !claimer.isEmpty {
                if claimer == hero.id.recordName {
                    return .claimed
                }
                logger.info("Claim race lost for \(key, privacy: .private)")
                return .lostToAnotherHero
            }

            current.claimedByProfileRecordName = hero.id.recordName
            current.claimedAt = Date()
            // Claim reassignment: leaving the board placeholder places the quest
            // on the claimer's checklist and removes it from every board surface.
            current.assignee = CKRecord.Reference(recordID: hero.id, action: .none)

            await cacheService.upsertQuest(current)
            ActiveFamilyScopeGuard.enqueueWithCorrectedOwner(syncCoordinator, id: current.id, appState: appState, logger: logger, context: "HeroBoardService.claim")
            return .claimed
        } catch let ckError as CKError where ckError.code == .serverRecordChanged {
            throw BoardClaimError.lostToAnotherHero
        } catch let serviceError as CloudKitServiceError where serviceError == .serverRecordChanged {
            throw BoardClaimError.lostToAnotherHero
        } catch {
            if let ckError = error as? CKError, ckError.code == .serverRecordChanged {
                throw BoardClaimError.lostToAnotherHero
            }
            throw error
        }
    }

    /// Parent-only: releases a claimed quest back to the board by clearing its
    /// claim fields and restoring the placeholder assignee, so the quest
    /// re-derives as board membership and leaves the hero's checklist.
    func revoke(_ quest: Quest) async throws {
        guard let acting = appState.currentProfile,
              acting.role.isParent
        else {
            throw FamilyServiceError.unauthorized
        }
        try ActiveFamilyScopeGuard.requireActiveFamilyScope(
            familyRef: quest.family,
            zoneID: quest.id.zoneID,
            appState: appState,
            cloudKit: cloudKit
        )

        var released = quest
        // Revoke against the freshest cached copy so unrelated field edits
        // that synced since this view loaded are not clobbered.
        if let cached = cacheService.fetchQuest(recordName: quest.id.recordName, family: quest.family.recordID.recordName) {
            released = cached.toQuest(zoneID: quest.id.zoneID)
        }
        // WHY claim-stamp guard: only a genuine claim may leave the claimer's
        // checklist — revoking a quest without a stamp would silently strip a
        // direct assignment or duplicate an already-released board row, so the
        // call is a safe no-op instead.
        guard let claimer = released.claimedByProfileRecordName, !claimer.isEmpty else {
            return
        }
        released.claimedByProfileRecordName = nil
        released.claimedAt = nil
        released.assignee = CKRecord.Reference(
            recordID: CKRecord.ID(
                recordName: Self.boardAssigneeRecordName,
                zoneID: released.id.zoneID
            ),
            action: .none
        )

        await cacheService.upsertQuest(released)
        ActiveFamilyScopeGuard.enqueueWithCorrectedOwner(syncCoordinator, id: released.id, appState: appState, logger: logger, context: "HeroBoardService.revoke")
    }

    /// Parent-only: approves a staged chore swap by moving the assignee and
    /// clearing claim fields so the quest lands on the new hero's checklist.
    func approveSwap(questRecordName: String, newAssignee: Profile) async throws {
        guard let acting = appState.currentProfile,
              acting.role.isParent
        else {
            throw FamilyServiceError.unauthorized
        }

        let familyRecordName = newAssignee.family.recordID.recordName
        guard let cached = cacheService.fetchQuest(recordName: questRecordName, family: familyRecordName) else {
            throw QuestServiceError.missingRecord("Quest \(questRecordName) not found")
        }
        var current = cached.toQuest(zoneID: newAssignee.id.zoneID)
        try ActiveFamilyScopeGuard.requireActiveFamilyScope(
            familyRef: current.family,
            zoneID: current.id.zoneID,
            appState: appState,
            cloudKit: cloudKit
        )
        guard newAssignee.isActive else {
            throw QuestServiceError.staleData("Swap target must be active")
        }
        guard newAssignee.family.recordID.recordName == current.family.recordID.recordName,
              newAssignee.family.recordID.zoneID == current.id.zoneID,
              newAssignee.id.zoneID == current.id.zoneID
        else {
            throw FamilyServiceError.unauthorized
        }

        do {
            // WHY freshest-copy: a claim that synced since this view loaded
            // must not be clobbered by a stale assignee write.
            if let fresh = cacheService.fetchQuest(recordName: questRecordName, family: familyRecordName) {
                current = fresh.toQuest(zoneID: current.id.zoneID)
                guard current.family.recordID.recordName == newAssignee.family.recordID.recordName else {
                    throw FamilyServiceError.unauthorized
                }
            }
            current.assignee = CKRecord.Reference(recordID: newAssignee.id, action: .none)
            current.claimedByProfileRecordName = nil
            current.claimedAt = nil

            await cacheService.upsertQuest(current)
            ActiveFamilyScopeGuard.enqueueWithCorrectedOwner(syncCoordinator, id: current.id, appState: appState, logger: logger, context: "HeroBoardService.approveSwap")
        } catch let ckError as CKError where ckError.code == .serverRecordChanged {
            throw BoardClaimError.lostToAnotherHero
        } catch let serviceError as CloudKitServiceError where serviceError == .serverRecordChanged {
            throw BoardClaimError.lostToAnotherHero
        } catch {
            if let ckError = error as? CKError, ckError.code == .serverRecordChanged {
                throw BoardClaimError.lostToAnotherHero
            }
            throw error
        }
    }

    /// Parent-only: deletes an unclaimed board quest together with the inactive
    /// ad-hoc template minted for it by `postToBoard`. Each row rides the single
    /// invalidate-then-enqueue step so its tombstone id is captured before the
    /// cache row is removed.
    func removeFromBoard(_ quest: Quest) async throws {
        guard let acting = appState.currentProfile,
              acting.role.isParent
        else {
            throw FamilyServiceError.unauthorized
        }
        try ActiveFamilyScopeGuard.requireActiveFamilyScope(
            familyRef: quest.family,
            zoneID: quest.id.zoneID,
            appState: appState,
            cloudKit: cloudKit
        )

        let familyRecordName = quest.family.recordID.recordName
        // Precondition checks run against the freshest cached copy so a claim or
        // reassignment that synced since this view loaded is never clobbered.
        var current = quest
        if let cached = cacheService.fetchQuest(recordName: quest.id.recordName, family: familyRecordName) {
            current = cached.toQuest(zoneID: quest.id.zoneID)
        }
        // WHY preconditions: removal is defined for unclaimed board quests only —
        // a claimed quest has a live owner (revoke first) and a non-placeholder
        // assignee is a direct assignment the board never minted.
        if let claimer = current.claimedByProfileRecordName, !claimer.isEmpty {
            throw QuestServiceError.staleData("Revoke the claim before removing this quest from the board")
        }
        guard Self.isBoardQuest(current) else {
            throw QuestServiceError.staleData("Only board quests can be removed from the board")
        }
        // WHY template existence: postToBoard always mints one inactive ad-hoc
        // template per board quest, so a missing row means stale cache — refuse
        // rather than tombstone a template the server may still hold.
        guard cacheService.fetchQuestTemplate(
            recordName: current.template.recordID.recordName,
            family: familyRecordName
        ) != nil else {
            throw QuestServiceError.staleData("Board quest template row is missing")
        }
        await ActiveFamilyScopeGuard.deleteAndEnqueue(
            cacheService: cacheService,
            target: .init(recordID: quest.id, familyRecordName: familyRecordName),
            type: .quest,
            deleteContext: .init(
                coordinator: syncCoordinator,
                appState: appState,
                logger: logger,
                context: "HeroBoardService.removeFromBoard",
                expectedActiveZone: appState.familyZoneID
            )
        )
        await ActiveFamilyScopeGuard.deleteAndEnqueue(
            cacheService: cacheService,
            target: .init(recordID: current.template.recordID, familyRecordName: familyRecordName),
            type: .questTemplate,
            deleteContext: .init(
                coordinator: syncCoordinator,
                appState: appState,
                logger: logger,
                context: "HeroBoardService.removeFromBoard.template",
                expectedActiveZone: appState.familyZoneID
            )
        )
    }

    // MARK: - Posting

    /// Creates unassigned board quest with nil assignee (parent only).
    @discardableResult
    func postToBoard(name: String,
                     description: String = "",
                     goldReward: Int64,
                     xpReward: Int,
                     approvalMode: ApprovalMode = .autoApprove,
                     createdBy: Profile,
                     family: Family) async throws -> Quest
    {
        guard let acting = appState.currentProfile,
              acting.id == createdBy.id,
              acting.role.isParent, createdBy.family.recordID == family.id,
              createdBy.id.zoneID == family.id.zoneID
        else {
            throw FamilyServiceError.unauthorized
        }
        try ActiveFamilyScopeGuard.requireActiveFamilyScope(
            family: family,
            cloudKit: cloudKit,
            appState: appState
        )

        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else {
            throw QuestServiceError.staleData("Board quest name must not be empty")
        }

        let adhocTemplate = QuestTemplate(
            name: trimmedName,
            description: description,
            defaultGold: goldReward,
            xpReward: xpReward,
            scheduleType: .weeklyFlexible,
            specificDays: [],
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: approvalMode,
            createdBy: CKRecord.Reference(recordID: createdBy.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            isActive: false,
            id: CKRecord.ID(recordName: UUID().uuidString, zoneID: family.id.zoneID)
        )

        await cacheService.upsertQuestTemplate(adhocTemplate)
        ActiveFamilyScopeGuard.enqueueWithCorrectedOwner(
            syncCoordinator,
            id: adhocTemplate.id,
            appState: appState,
            logger: logger,
            context: "HeroBoardService.postToBoard.template"
        )

        let quest = Quest(
            template: CKRecord.Reference(recordID: adhocTemplate.id, action: .none),
            assignee: CKRecord.Reference(
                recordID: CKRecord.ID(recordName: Self.boardAssigneeRecordName, zoneID: family.id.zoneID),
                action: .none
            ),
            goldReward: goldReward,
            xpReward: xpReward,
            scheduleType: .weeklyFlexible,
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: approvalMode,
            weekOf: WeekMath.startOfWeek(for: Date(), payoutDay: family.payoutDay),
            createdBy: CKRecord.Reference(recordID: createdBy.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            name: trimmedName,
            descriptionText: description,
            id: CKRecord.ID(recordName: UUID().uuidString, zoneID: family.id.zoneID)
        )

        await cacheService.upsertQuest(quest)
        ActiveFamilyScopeGuard.enqueueWithCorrectedOwner(syncCoordinator, id: quest.id, appState: appState, logger: logger, context: "HeroBoardService.postToBoard")
        return quest
    }
}
