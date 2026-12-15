//
//  CompletionNoteTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/13/26.
//

import CloudKit
import Foundation
@testable import LootList
import XCTest

@MainActor
final class CompletionNoteTests: XCTestCase {
    func testNoteEditorSavesTrimmed() async throws {
        // WHY editor contract: QuestDetailView noteField trims to nil-or-280 with counter then forwards via markComplete.
        let detailSource = try productionSource(relativePath: "Project/Views/Hero/QuestDetailView.swift")
        XCTAssertTrue(detailSource.contains("questDetail.noteField"))
        XCTAssertTrue(detailSource.contains("completionNote.count"))
        XCTAssertTrue(detailSource.contains("/280"))
        XCTAssertTrue(detailSource.contains("prefix(280)"))
        XCTAssertTrue(detailSource.contains("markComplete"))
        XCTAssertTrue(detailSource.contains("noteToSave"))
        let long = String(repeating: "n", count: 300)
        let zoneID = CKRecordZone.ID(zoneName: "NoteUITest", ownerName: "Owner")
        let mock = MockCloudKitService()
        mock.activeFamilyZoneID = zoneID
        mock.activeIsOwner = true
        let defaults = UserDefaults.ephemeral()
        let cache = try CacheService(inMemory: true, defaults: defaults)
        let appState = AppState.testState(defaults: defaults)
        appState.cacheService = cache
        let family = ExhaustiveCacheFixtures.sharedFamily(zoneID: zoneID)
        let hero = ExhaustiveCacheFixtures.sharedHero(zoneID: zoneID)
        appState.family = family
        appState.familyZoneID = zoneID
        appState.currentProfile = hero
        appState.isZoneOwner = true
        cache.context?.insert(ProfileCache(from: hero))
        cache.context?.insert(FamilyCache(from: family))
        _ = cache.saveContext()
        let xp = XPService(cloudKit: mock)
        let notification = NotificationService(cloudKit: mock, appState: appState, cacheService: cache)
        let treasury = TreasuryService(cloudKit: mock, cacheService: cache, appState: appState)
        let questService = QuestService(
            cloudKit: mock,
            xpService: xp,
            notificationService: notification,
            cacheService: cache,
            treasuryService: treasury,
            appState: appState
        )
        let quest = Quest(
            template: CKRecord.Reference(recordID: CKRecord.ID(recordName: "tmpl-note-ui", zoneID: zoneID), action: .none),
            assignee: CKRecord.Reference(recordID: hero.id, action: .none),
            goldReward: 1000,
            xpReward: 20,
            scheduleType: .weeklyFlexible,
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: .parentVerify,
            weekOf: Date(timeIntervalSince1970: 1_749_950_000),
            createdBy: CKRecord.Reference(recordID: hero.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            name: "quest-note-ui",
            id: CKRecord.ID(recordName: "quest-note-ui", zoneID: zoneID)
        )
        let savedShort = try await questService.markComplete(quest: quest, by: hero, note: "Did dishes well")
        XCTAssertEqual(savedShort.note, "Did dishes well")
        XCTAssertEqual("\(savedShort.note?.count ?? 0)/280", "15/280")
        let savedNil = try await questService.markComplete(
            quest: renamedQuest(quest, recordName: "quest-note-ui-nil"),
            by: hero,
            note: nil
        )
        XCTAssertNil(savedNil.note)
        let savedLong = try await questService.markComplete(
            quest: renamedQuest(quest, recordName: "quest-note-ui-long"),
            by: hero,
            note: long
        )
        XCTAssertEqual(savedLong.note?.count, 280)
        XCTAssertEqual(savedLong.note, String(long.prefix(280)))
        XCTAssertEqual("\(savedLong.note?.count ?? 0)/280", "280/280")
    }

    private func renamedQuest(_ quest: Quest, recordName: String) -> Quest {
        Quest(
            template: quest.template,
            assignee: quest.assignee,
            goldReward: quest.goldReward,
            xpReward: quest.xpReward,
            scheduleType: quest.scheduleType,
            targetCount: quest.targetCount,
            isAllOrNothing: quest.isAllOrNothing,
            approvalMode: quest.approvalMode,
            weekOf: quest.weekOf,
            createdBy: quest.createdBy,
            family: quest.family,
            name: recordName,
            id: CKRecord.ID(recordName: recordName, zoneID: quest.id.zoneID)
        )
    }

    private struct Refs {
        let quest: CKRecord.Reference
        let hero: CKRecord.Reference
        let family: CKRecord.Reference
    }

    private func refs(zoneID: CKRecordZone.ID) -> Refs {
        Refs(
            quest: CKRecord.Reference(recordID: CKRecord.ID(recordName: "quest1", zoneID: zoneID), action: .none),
            hero: CKRecord.Reference(recordID: CKRecord.ID(recordName: "hero1", zoneID: zoneID), action: .none),
            family: CKRecord.Reference(recordID: CKRecord.ID(recordName: "fam1", zoneID: zoneID), action: .none)
        )
    }

    func testCompletionNoteRoundTrips() async throws {
        try verifyNilNoteRoundTrip()
        try verifyShortNoteRoundTrip()
        try verifyLongNoteTrimsTo280()
        try verifyBridgeRoundTripPreservesNote()
        verifyServerNilPreservesLocalNote()
        try await verifyServiceTrimsNoteTo280()
    }

    private func verifyNilNoteRoundTrip() throws {
        let zoneID = CKRecordZone.ID(zoneName: "TestZone", ownerName: "TestOwner")
        let references = refs(zoneID: zoneID)
        let weekOf = Date(timeIntervalSince1970: 1_749_950_000)

        // Nil defaults to nil through init and record round-trip.
        let nilNote = QuestCompletion(
            quest: references.quest,
            completedBy: references.hero,
            approvalMode: .parentVerify,
            weekOf: weekOf,
            family: references.family,
            note: nil,
            id: CKRecord.ID(recordName: "log-nil", zoneID: zoneID)
        )
        XCTAssertNil(nilNote.note)
        XCTAssertNil(try QuestCompletion(record: nilNote.toRecord()).note)
    }

    private func verifyShortNoteRoundTrip() throws {
        let zoneID = CKRecordZone.ID(zoneName: "TestZone", ownerName: "TestOwner")
        let references = refs(zoneID: zoneID)
        let weekOf = Date(timeIntervalSince1970: 1_749_950_000)

        // Short text persists verbatim.
        let short = QuestCompletion(
            quest: references.quest,
            completedBy: references.hero,
            approvalMode: .parentVerify,
            weekOf: weekOf,
            family: references.family,
            note: "Did dishes well",
            id: CKRecord.ID(recordName: "log-short", zoneID: zoneID)
        )
        XCTAssertEqual(short.note, "Did dishes well")
        XCTAssertEqual(try QuestCompletion(record: short.toRecord()).note, "Did dishes well")
    }

    private func verifyLongNoteTrimsTo280() throws {
        let zoneID = CKRecordZone.ID(zoneName: "TestZone", ownerName: "TestOwner")
        let references = refs(zoneID: zoneID)
        let weekOf = Date(timeIntervalSince1970: 1_749_950_000)

        // WHY init trims: the 280-char cap lives in QuestCompletion.init, so the
        // raw 300-char string must trim through init plus the record round-trip.
        let long = String(repeating: "n", count: 300)
        XCTAssertEqual(long.count, 300)
        let capped = QuestCompletion(
            quest: references.quest,
            completedBy: references.hero,
            approvalMode: .parentVerify,
            weekOf: weekOf,
            family: references.family,
            note: long,
            id: CKRecord.ID(recordName: "log-capped", zoneID: zoneID)
        )
        XCTAssertEqual(capped.note?.count, 280)
        XCTAssertEqual(capped.note, String(long.prefix(280)))
        XCTAssertEqual(try QuestCompletion(record: capped.toRecord()).note?.count, 280)
        XCTAssertEqual(try QuestCompletion(record: capped.toRecord()).note, String(long.prefix(280)))
    }

    private func verifyBridgeRoundTripPreservesNote() throws {
        let zoneID = CKRecordZone.ID(zoneName: "TestZone", ownerName: "TestOwner")
        let references = refs(zoneID: zoneID)
        let weekOf = Date(timeIntervalSince1970: 1_749_950_000)
        let short = QuestCompletion(
            quest: references.quest,
            completedBy: references.hero,
            approvalMode: .parentVerify,
            weekOf: weekOf,
            family: references.family,
            note: "Did dishes well",
            id: CKRecord.ID(recordName: "log-short", zoneID: zoneID)
        )
        let nilNote = QuestCompletion(
            quest: references.quest,
            completedBy: references.hero,
            approvalMode: .parentVerify,
            weekOf: weekOf,
            family: references.family,
            note: nil,
            id: CKRecord.ID(recordName: "log-nil", zoneID: zoneID)
        )

        // Legacy rows without the key decode to nil.
        let legacy = CKRecord(recordType: QuestCompletion.recordType, recordID: CKRecord.ID(recordName: "legacy1", zoneID: zoneID))
        legacy["quest"] = references.quest
        legacy["completedBy"] = references.hero
        legacy["completedDate"] = Date(timeIntervalSince1970: 1_750_000_000)
        legacy["verificationStatus"] = VerificationStatus.pending.rawValue
        legacy["weekOf"] = weekOf
        legacy["family"] = references.family
        XCTAssertNil(try QuestCompletion(record: legacy).note)

        // Record to cache to record preserves note nil-safe.
        let shortCache = QuestCompletionCache(from: short)
        XCTAssertEqual(shortCache.note, "Did dishes well")
        let shortBridged = shortCache.toQuestCompletion(zoneID: zoneID)
        XCTAssertEqual(shortBridged.note, "Did dishes well")
        XCTAssertEqual(try QuestCompletion(record: shortBridged.toRecord()).note, "Did dishes well")
        let nilCache = QuestCompletionCache(from: nilNote)
        XCTAssertNil(nilCache.note)
        XCTAssertNil(nilCache.toQuestCompletion(zoneID: zoneID).note)
        XCTAssertNil(try QuestCompletion(record: nilCache.toQuestCompletion(zoneID: zoneID).toRecord()).note)
    }

    private func verifyServerNilPreservesLocalNote() {
        let zoneID = CKRecordZone.ID(zoneName: "TestZone", ownerName: "TestOwner")
        let references = refs(zoneID: zoneID)
        let weekOf = Date(timeIntervalSince1970: 1_749_950_000)
        let short = QuestCompletion(
            quest: references.quest,
            completedBy: references.hero,
            approvalMode: .parentVerify,
            weekOf: weekOf,
            family: references.family,
            note: "Did dishes well",
            id: CKRecord.ID(recordName: "log-short", zoneID: zoneID)
        )

        // WHY server rows predate the note field: a nil server note must keep local text.
        let preserved = QuestCompletionCache(from: short)
        var serverMissing = short
        serverMissing.note = nil
        preserved.update(from: serverMissing, isServerSync: true)
        XCTAssertEqual(preserved.note, "Did dishes well")
        let localOverwrite = QuestCompletionCache(from: short)
        localOverwrite.update(from: serverMissing, isServerSync: false)
        XCTAssertNil(localOverwrite.note)
        var serverWins = short
        serverWins.note = "Parent edit"
        let winsCache = QuestCompletionCache(from: short)
        winsCache.update(from: serverWins, isServerSync: true)
        XCTAssertEqual(winsCache.note, "Parent edit")
    }

    private func verifyServiceTrimsNoteTo280() async throws {
        let zoneID = CKRecordZone.ID(zoneName: "TestZone", ownerName: "TestOwner")
        let weekOf = Date(timeIntervalSince1970: 1_749_950_000)

        // Service trims 300 to 280, nil stays nil.
        let defaults = UserDefaults.ephemeral()
        let cacheService = try CacheService(inMemory: true, defaults: defaults)
        let appState = AppState.testState(defaults: defaults)
        let mock = MockCloudKitService()
        mock.activeFamilyZoneID = zoneID
        mock.activeIsOwner = true
        appState.cacheService = cacheService
        let family = ExhaustiveCacheFixtures.sharedFamily(zoneID: zoneID)
        let hero = ExhaustiveCacheFixtures.sharedHero(zoneID: zoneID)
        appState.family = family
        appState.familyZoneID = zoneID
        appState.currentProfile = hero
        appState.isZoneOwner = true
        cacheService.context?.insert(ProfileCache(from: hero))
        cacheService.context?.insert(FamilyCache(from: family))
        _ = cacheService.saveContext()
        let xpService = XPService(cloudKit: mock, cacheService: cacheService, appState: appState)
        let rewardService = QuestRewardService(
            cloudKit: mock,
            cacheService: cacheService,
            appState: appState,
            syncCoordinator: NoopSyncEnqueuing(),
            xpService: xpService
        )
        let completionService = QuestCompletionService(
            cloudKit: mock,
            cacheService: cacheService,
            appState: appState,
            syncCoordinator: NoopSyncEnqueuing(),
            xpService: xpService,
            rewardService: rewardService
        )
        func serviceQuest(named name: String) -> Quest {
            Quest(
                template: CKRecord.Reference(recordID: CKRecord.ID(recordName: "tmpl-note", zoneID: zoneID), action: .none),
                assignee: CKRecord.Reference(recordID: hero.id, action: .none),
                goldReward: 1000,
                xpReward: 20,
                scheduleType: .weeklyFlexible,
                targetCount: 1,
                isAllOrNothing: false,
                approvalMode: .parentVerify,
                weekOf: weekOf,
                createdBy: CKRecord.Reference(recordID: hero.id, action: .none),
                family: CKRecord.Reference(recordID: family.id, action: .none),
                name: name,
                id: CKRecord.ID(recordName: name, zoneID: zoneID)
            )
        }
        let serviceLong = String(repeating: "s", count: 300)
        let savedLong = try await completionService.markComplete(quest: serviceQuest(named: "quest-note-long"), by: hero, note: serviceLong)
        XCTAssertEqual(savedLong.note?.count, 280)
        XCTAssertEqual(savedLong.note, String(serviceLong.prefix(280)))
        let savedNil = try await completionService.markComplete(quest: serviceQuest(named: "quest-note-nil"), by: hero, note: nil)
        XCTAssertNil(savedNil.note)
        let savedShort = try await completionService.markComplete(quest: serviceQuest(named: "quest-note-short"), by: hero, note: "Did dishes well")
        XCTAssertEqual(savedShort.note, "Did dishes well")
    }

    /// WHY file location: tests resolve production sources from the workspace root via the test file path.
    private func productionSource(relativePath: String) throws -> String {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let projectRoot = testFileURL.deletingLastPathComponent().deletingLastPathComponent()
        let targetURL = projectRoot.appendingPathComponent(relativePath)
        return try String(contentsOf: targetURL, encoding: .utf8)
    }
}
