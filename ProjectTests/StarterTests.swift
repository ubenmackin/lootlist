//
//  StarterTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import CloudKit
import Foundation
@testable import LootList
import XCTest

@MainActor
final class StarterTests: XCTestCase {
    func testStarterPackSeedsFromUI() async throws {
        // WHY button contract: starter entry point stays discoverable behind a stable identifier.
        let testFileURL = URL(fileURLWithPath: #filePath)
        let workspaceRoot = testFileURL.deletingLastPathComponent().deletingLastPathComponent()
        let managerURL = workspaceRoot.appendingPathComponent("Project/Views/Guild/TemplateManagerView.swift")
        let managerSource = try String(contentsOf: managerURL, encoding: .utf8)
        XCTAssertTrue(managerSource.contains("templates.addStartersButton"))
        XCTAssertTrue(managerSource.contains("func seedStarters()"))
        XCTAssertTrue(managerSource.contains("pendingStarters(existingNames:"))
        let seeds = SampleData.starterPack()
        XCTAssertEqual(seeds.count, 8)
        XCTAssertEqual(seeds.map(\.effort).sorted(), [1, 1, 1, 2, 2, 2, 3, 3])
        let zoneID = ExhaustiveCacheFixtures.sharedZoneID
        let cloudKit = MockCloudKitService()
        cloudKit.activeFamilyZoneID = zoneID
        cloudKit.activeIsOwner = true
        let cache = try CacheService(inMemory: true)
        let appState = AppState()
        let family = ExhaustiveCacheFixtures.sharedFamily(zoneID: zoneID, creatorUserRecordName: "parent1")
        let parent = ExhaustiveCacheFixtures.sharedParent(zoneID: zoneID, displayName: "Parent", iCloudRecordName: "parent1")
        appState.family = family
        appState.familyZoneID = zoneID
        appState.isZoneOwner = true
        appState.currentProfile = parent
        let xp = XPService(cloudKit: cloudKit)
        let questService = QuestService(
            cloudKit: cloudKit,
            xpService: xp,
            cacheService: cache,
            appState: appState,
            syncCoordinator: NoopSyncEnqueuing()
        )
        let viewModel = QuestManagerViewModel(questService: questService, appState: appState)
        // WHY seeding contract: production helper owns skip logic so both taps share one path.
        let firstExisting = Set(viewModel.templates.map {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
        let firstPending = TemplateManagerView.pendingStarters(existingNames: firstExisting)
        XCTAssertEqual(firstPending.count, 8)
        for seed in firstPending {
            try await viewModel.createTemplate(
                name: seed.name,
                description: seed.desc,
                defaultGold: seed.gold,
                xpReward: seed.xp,
                schedule: seed.sched,
                specificDays: [],
                targetCount: 1,
                isAllOrNothing: false,
                approvalMode: seed.approval,
                effort: seed.effort
            )
        }
        viewModel.rebuildLists(
            templates: cache.fetchQuestTemplates(family: family.id.recordName),
            assignments: []
        )
        XCTAssertEqual(viewModel.templates.count, 8)
        XCTAssertEqual(viewModel.templates.map(\.effortLevel).sorted(), [1, 1, 1, 2, 2, 2, 3, 3])
        for seed in seeds {
            XCTAssertTrue(viewModel.templates.contains { $0.name.lowercased() == seed.name.lowercased() })
        }
        XCTAssertEqual(cache.fetchQuestTemplates(family: family.id.recordName).count, 8)
        // WHY idempotent: production helper leaves nothing pending on the second tap.
        let secondExisting = Set(viewModel.templates.map {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
        let secondPending = TemplateManagerView.pendingStarters(existingNames: secondExisting)
        XCTAssertEqual(secondPending.count, 0)
        viewModel.rebuildLists(
            templates: cache.fetchQuestTemplates(family: family.id.recordName),
            assignments: []
        )
        XCTAssertEqual(viewModel.templates.count, 8)
        XCTAssertEqual(cache.fetchQuestTemplates(family: family.id.recordName).count, 8)
        // WHY clamp: view-model degrades legacy effort to the 1-3 display range.
        try await viewModel.createTemplate(
            name: "Clamp High",
            description: "High",
            defaultGold: 100,
            xpReward: 10,
            schedule: .weeklyFlexible,
            specificDays: [],
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: .autoApprove,
            effort: 99
        )
        let clamped = cache.fetchQuestTemplates(family: family.id.recordName).first { $0.name == "Clamp High" }
        XCTAssertEqual(clamped?.effortLevel, 3)
    }

    func testStarterPackSeedsLibrary() {
        let seeds = SampleData.starterPack()
        XCTAssertEqual(seeds.count, 8)
        XCTAssertTrue(seeds.allSatisfy { !$0.name.isEmpty })
        for seed in seeds {
            XCTAssertTrue((1 ... 3).contains(seed.effort))
        }

        // WHY clamp: legacy effort values degrade to the 1-3 display range.
        let clampedLow = SampleData.TemplateSeed(
            name: "Low",
            desc: "Low effort",
            gold: 100,
            xp: 10,
            sched: .weeklyFlexible,
            approval: .autoApprove,
            effort: 0
        )
        XCTAssertEqual(clampedLow.effort, 1)
        let clampedHigh = SampleData.TemplateSeed(
            name: "High",
            desc: "High effort",
            gold: 100,
            xp: 10,
            sched: .weeklyFlexible,
            approval: .autoApprove,
            effort: 99
        )
        XCTAssertEqual(clampedHigh.effort, 3)
        let legacyDefault = SampleData.TemplateSeed(
            name: "Legacy",
            desc: "No effort stored",
            gold: 100,
            xp: 10,
            sched: .weeklyFlexible,
            approval: .autoApprove
        )
        XCTAssertEqual(legacyDefault.effort, 1)
    }
}
