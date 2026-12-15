//
//  SwapTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import CloudKit
import Foundation
@testable import LootList
import XCTest

@MainActor
final class SwapTests: XCTestCase {
    func testSwapOpensFromBoard() async throws {
        // WHY menu contract: HeroBoardView swapButton stages via requestSwap then approveSwap for same-family heroes.
        let testFileURL = URL(fileURLWithPath: #filePath)
        let workspaceRoot = testFileURL.deletingLastPathComponent().deletingLastPathComponent()
        let boardURL = workspaceRoot.appendingPathComponent("Project/Views/Quests/HeroBoardView.swift")
        let boardSource = try String(contentsOf: boardURL, encoding: .utf8)
        XCTAssertTrue(boardSource.contains("heroBoard.swapButton"))
        XCTAssertTrue(boardSource.contains("requestSwap"))
        XCTAssertTrue(boardSource.contains("approveSwap"))
        XCTAssertTrue(boardSource.contains("eligibleSwapHeroes"))
        let zoneID = ExhaustiveCacheFixtures.sharedZoneID
        let cloudKit = MockCloudKitService()
        cloudKit.activeFamilyZoneID = zoneID
        cloudKit.activeIsOwner = true
        let cache = try CacheService(inMemory: true)
        let appState = AppState()
        let family = ExhaustiveCacheFixtures.sharedFamily(zoneID: zoneID, creatorUserRecordName: "parent1")
        let parent = ExhaustiveCacheFixtures.sharedParent(zoneID: zoneID, displayName: "Parent", iCloudRecordName: "parent1")
        let heroA = ExhaustiveCacheFixtures.sharedHero(zoneID: zoneID, displayName: "Ava", iCloudRecordName: "heroA", recordName: "heroA")
        let heroB = ExhaustiveCacheFixtures.sharedHero(zoneID: zoneID, displayName: "Ben", iCloudRecordName: "heroB", recordName: "heroB")
        let otherHero = ExhaustiveCacheFixtures.sharedHero(
            zoneID: zoneID,
            displayName: "Other",
            iCloudRecordName: "heroOther",
            recordName: "heroOther",
            familyRecordName: "famOther"
        )
        appState.family = family
        appState.familyZoneID = zoneID
        appState.isZoneOwner = true
        appState.currentProfile = parent
        cache.context?.insert(FamilyCache(from: family))
        cache.context?.insert(ProfileCache(from: parent))
        cache.context?.insert(ProfileCache(from: heroA))
        cache.context?.insert(ProfileCache(from: heroB))
        _ = cache.saveContext()
        let xp = XPService(cloudKit: cloudKit)
        let notification = NotificationService(cloudKit: cloudKit, appState: appState, cacheService: cache)
        let treasury = TreasuryService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let questService = QuestService(
            cloudKit: cloudKit,
            xpService: xp,
            notificationService: notification,
            cacheService: cache,
            treasuryService: treasury,
            appState: appState
        )
        let assignment = QuestAssignmentService(
            cloudKit: cloudKit,
            cacheService: cache,
            appState: appState,
            syncCoordinator: NoopSyncEnqueuing()
        )
        let board = HeroBoardService(questService: questService)
        let weekOf = WeekMath.startOfWeek(for: Date(), payoutDay: .sunday)
        let template = QuestTemplate(
            name: "Board swap chore",
            description: "Swap me",
            defaultGold: 300,
            xpReward: 30,
            scheduleType: .weeklyFlexible,
            createdBy: CKRecord.Reference(recordID: parent.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            id: CKRecord.ID(recordName: "tmpl-board-swap", zoneID: zoneID)
        )
        await cache.upsertQuestTemplate(template)
        let quest = Quest(
            template: CKRecord.Reference(recordID: template.id, action: .none),
            assignee: CKRecord.Reference(recordID: heroA.id, action: .none),
            goldReward: 300,
            xpReward: 30,
            scheduleType: .weeklyFlexible,
            weekOf: weekOf,
            createdBy: CKRecord.Reference(recordID: parent.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            name: "Board swap chore",
            id: CKRecord.ID(recordName: "quest-board-swap", zoneID: zoneID)
        )
        await cache.upsertQuest(quest)
        try await assignment.requestSwap(questRecordName: quest.id.recordName, fromHero: heroA, toHero: heroB, family: family)
        try await board.approveSwap(questRecordName: quest.id.recordName, newAssignee: heroB)
        let moved = try XCTUnwrap(cache.fetchQuest(recordName: quest.id.recordName, family: family.id.recordName))
        XCTAssertEqual(moved.assigneeRecordName, heroB.id.recordName)
        do {
            try await assignment.requestSwap(questRecordName: quest.id.recordName, fromHero: heroB, toHero: otherHero, family: family)
            XCTFail("Cross-family swap must be rejected")
        } catch {
            XCTAssertTrue(error is FamilyServiceError || error is ScopeViolation)
        }
    }

    func testSwapMovesAssignee() async throws {
        let zoneID = ExhaustiveCacheFixtures.sharedZoneID
        let cloudKit = MockCloudKitService()
        cloudKit.activeFamilyZoneID = zoneID
        cloudKit.activeIsOwner = true
        let cache = try CacheService(inMemory: true)
        let appState = AppState()
        let family = ExhaustiveCacheFixtures.sharedFamily(zoneID: zoneID, creatorUserRecordName: "parent1")
        let parent = ExhaustiveCacheFixtures.sharedParent(zoneID: zoneID, displayName: "Parent", iCloudRecordName: "parent1")
        let heroA = ExhaustiveCacheFixtures.sharedHero(zoneID: zoneID, displayName: "Ava", iCloudRecordName: "heroA", recordName: "heroA")
        let heroB = ExhaustiveCacheFixtures.sharedHero(zoneID: zoneID, displayName: "Ben", iCloudRecordName: "heroB", recordName: "heroB")
        var heroC = ExhaustiveCacheFixtures.sharedHero(zoneID: zoneID, displayName: "Cara", iCloudRecordName: "heroC", recordName: "heroC")
        heroC.isActive = false
        let otherFamily = ExhaustiveCacheFixtures.sharedFamily(
            zoneID: zoneID,
            name: "Other",
            creatorUserRecordName: "parent1",
            recordName: "famOther"
        )
        let otherHero = ExhaustiveCacheFixtures.sharedHero(
            zoneID: zoneID,
            displayName: "Other",
            iCloudRecordName: "heroOther",
            recordName: "heroOther",
            familyRecordName: "famOther"
        )
        appState.family = family
        appState.familyZoneID = zoneID
        appState.isZoneOwner = true
        appState.currentProfile = parent

        cache.context?.insert(FamilyCache(from: family))
        cache.context?.insert(ProfileCache(from: parent))
        cache.context?.insert(ProfileCache(from: heroA))
        cache.context?.insert(ProfileCache(from: heroB))
        _ = cache.saveContext()

        let xp = XPService(cloudKit: cloudKit)
        let notification = NotificationService(cloudKit: cloudKit, appState: appState, cacheService: cache)
        let treasury = TreasuryService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let questService = QuestService(
            cloudKit: cloudKit,
            xpService: xp,
            notificationService: notification,
            cacheService: cache,
            treasuryService: treasury,
            appState: appState
        )
        let assignment = QuestAssignmentService(
            cloudKit: cloudKit,
            cacheService: cache,
            appState: appState,
            syncCoordinator: NoopSyncEnqueuing()
        )
        let board = HeroBoardService(questService: questService)

        let weekOf = WeekMath.startOfWeek(for: Date(), payoutDay: .sunday)
        let template = QuestTemplate(
            name: "Swap chore",
            description: "Swap me",
            defaultGold: 300,
            xpReward: 30,
            scheduleType: .weeklyFlexible,
            createdBy: CKRecord.Reference(recordID: parent.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            id: CKRecord.ID(recordName: "tmpl-swap", zoneID: zoneID)
        )
        await cache.upsertQuestTemplate(template)
        let quest = Quest(
            template: CKRecord.Reference(recordID: template.id, action: .none),
            assignee: CKRecord.Reference(recordID: heroA.id, action: .none),
            goldReward: 300,
            xpReward: 30,
            scheduleType: .weeklyFlexible,
            weekOf: weekOf,
            createdBy: CKRecord.Reference(recordID: parent.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            name: "Swap chore",
            id: CKRecord.ID(recordName: "quest-swap", zoneID: zoneID)
        )
        await cache.upsertQuest(quest)

        try await assignment.requestSwap(questRecordName: quest.id.recordName, fromHero: heroA, toHero: heroB, family: family)
        let staged = try XCTUnwrap(cache.fetchQuest(recordName: quest.id.recordName, family: family.id.recordName))
        XCTAssertTrue(staged.descriptionText?.contains("Swap requested") == true)

        try await board.approveSwap(questRecordName: quest.id.recordName, newAssignee: heroB)
        let moved = try XCTUnwrap(cache.fetchQuest(recordName: quest.id.recordName, family: family.id.recordName))
        XCTAssertEqual(moved.assigneeRecordName, heroB.id.recordName)
        XCTAssertNil(moved.claimedByProfileRecordName)

        do {
            _ = try await assignment.requestSwap(questRecordName: quest.id.recordName, fromHero: heroB, toHero: otherHero, family: family)
            XCTFail("Cross-family swap must be rejected")
        } catch {
            XCTAssertTrue(error is FamilyServiceError || error is ScopeViolation)
        }
        _ = otherFamily

        do {
            try await board.approveSwap(questRecordName: quest.id.recordName, newAssignee: heroC)
            XCTFail("Inactive hero swap must be rejected")
        } catch let error as QuestServiceError {
            XCTAssertEqual(error, QuestServiceError.staleData("Swap target must be active"))
        }

        // WHY last-writer-wins: the freshest server copy decides the assignee.
        var serverQuest = moved.toQuest(zoneID: zoneID)
        serverQuest.assignee = CKRecord.Reference(recordID: heroA.id, action: .none)
        await cache.upsertQuest(serverQuest, isServerSync: true)
        try await board.approveSwap(questRecordName: quest.id.recordName, newAssignee: heroB)
        let winner = try XCTUnwrap(cache.fetchQuest(recordName: quest.id.recordName, family: family.id.recordName))
        XCTAssertEqual(winner.assigneeRecordName, heroB.id.recordName)
    }
}
