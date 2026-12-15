//
//  RotationTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/13/26.
//

import CloudKit
import Foundation
@testable import LootList
import XCTest

@MainActor
final class RotationTests: XCTestCase {
    func testRotationToggleEnablesCarry() async throws {
        // WHY device-local toggle: mirrors GuildSettingsView fair-rotation
        // @AppStorage default off; off carries verbatim, on picks least-recent.
        let testFileURL = URL(fileURLWithPath: #filePath)
        let workspaceRoot = testFileURL.deletingLastPathComponent().deletingLastPathComponent()
        let settingsURL = workspaceRoot.appendingPathComponent("Project/Views/Guild/GuildSettingsView.swift")
        let settingsSource = try String(contentsOf: settingsURL, encoding: .utf8)
        XCTAssertTrue(settingsSource.contains("fairRotationSection"))
        XCTAssertTrue(settingsSource.contains(".accessibilityIdentifier(\"guildSettings.rotationToggle\")"))
        XCTAssertTrue(settingsSource.contains("@AppStorage(\"guildSettings.rotationToggle\")"))
        XCTAssertTrue(settingsSource.contains("isFairRotationEnabled = false"))
        let suiteName = "test.rotation-toggle-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let key = "guildSettings.rotationToggle"
        defaults.removeObject(forKey: key)
        XCTAssertFalse(defaults.bool(forKey: key))
        let currentWeek = WeekMath.startOfWeek(for: Date(), payoutDay: .sunday)
        let pastWeek = WeekMath.weekStart(byAddingWeeks: -1, to: currentWeek)
        let disabled = try makeRotationHarness(heroNames: ["alice", "bob", "cara"])
        await seedRotationTemplate(in: disabled, recordName: "tmpl-toggle-verbatim")
        await seedRotationQuest(
            in: disabled,
            templateRecordName: "tmpl-toggle-verbatim",
            assigneeRecordName: "bob",
            weekOf: pastWeek,
            questRecordName: "past-toggle-bob-0"
        )
        let offOutcome = await disabled.coordinator.forceCarryForwardCurrentWeek(
            family: disabled.family,
            heroes: disabled.heroes,
            now: currentWeek,
            rotationEnabled: defaults.bool(forKey: key)
        )
        XCTAssertEqual(offOutcome.carried, 1)
        let offCurrent = disabled.cache.fetchQuests(
            family: disabled.family.id.recordName,
            weekInRange: WeekMath.weekRange(starting: currentWeek)
        )
        XCTAssertEqual(offCurrent.first?.assigneeRecordName, "bob")
        defaults.set(true, forKey: key)
        let enabled = try makeRotationHarness(heroNames: ["alice", "bob", "cara"])
        await seedRotationTemplate(in: enabled, recordName: "tmpl-toggle-fair")
        for index in 0 ..< 3 {
            await seedRotationQuest(
                in: enabled,
                templateRecordName: "tmpl-toggle-fair",
                assigneeRecordName: "alice",
                weekOf: pastWeek,
                questRecordName: "hist-toggle-alice-\(index)"
            )
        }
        await seedRotationQuest(
            in: enabled,
            templateRecordName: "tmpl-toggle-fair",
            assigneeRecordName: "bob",
            weekOf: pastWeek,
            questRecordName: "hist-toggle-bob-0"
        )
        let onOutcome = await enabled.coordinator.forceCarryForwardCurrentWeek(
            family: enabled.family,
            heroes: enabled.heroes,
            now: currentWeek,
            rotationEnabled: defaults.bool(forKey: key)
        )
        XCTAssertEqual(onOutcome.carried, 1)
        let onCurrent = enabled.cache.fetchQuests(
            family: enabled.family.id.recordName,
            weekInRange: WeekMath.weekRange(starting: currentWeek)
        )
        XCTAssertEqual(onCurrent.first?.assigneeRecordName, "cara")
        let relaunched = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        XCTAssertTrue(relaunched.bool(forKey: key))
        defaults.removeObject(forKey: key)
    }

    func testRotationTogglePicksFair() async throws {
        verifyPureRotationSelections()
        try await verifyEnabledRotationCarry()
        let disabledHarness = try await verifyDisabledRotationVerbatim()
        await verifyEmptyRosterCarriesNothing(
            using: disabledHarness.harness,
            currentWeek: disabledHarness.currentWeek
        )
    }

    private func verifyPureRotationSelections() {
        // Equal history resolves alphabetically for cross-device stability.
        XCTAssertEqual(
            ChoreRotationService.nextAssignee(
                templateRecordName: "tmpl",
                history: [:],
                eligibleHeroes: ["c", "a", "b"]
            ),
            "a"
        )

        // Skewed history picks the least frequent hero.
        let skewed: [String: [String]] = ["tmpl": ["alice", "alice", "bob"]]
        XCTAssertEqual(
            ChoreRotationService.nextAssignee(
                templateRecordName: "tmpl",
                history: skewed,
                eligibleHeroes: ["alice", "bob", "cara"]
            ),
            "cara"
        )

        // Empty eligibility has no assignee.
        XCTAssertNil(
            ChoreRotationService.nextAssignee(
                templateRecordName: "tmpl",
                history: [:],
                eligibleHeroes: []
            )
        )

        // A single eligible hero is always picked.
        XCTAssertEqual(
            ChoreRotationService.nextAssignee(
                templateRecordName: "tmpl",
                history: ["tmpl": ["solo", "solo"]],
                eligibleHeroes: ["solo"]
            ),
            "solo"
        )

        // WHY carry-forward integration: the weekly carry builds history from
        // cached quests plus completions then picks via nextAssignee, so the
        // combined path must favor the least-frequent hero when enabled.
        let carryTemplate = "tmpl-carry"
        var carryHistory: [String: [String]] = [:]
        for assignee in ["alice", "alice", "bob"] {
            carryHistory[carryTemplate, default: []].append(assignee)
        }
        for assignee in ["alice"] {
            carryHistory[carryTemplate, default: []].append(assignee)
        }
        // alice x3, bob x1, cara x0 carries to cara.
        XCTAssertEqual(
            ChoreRotationService.nextAssignee(
                templateRecordName: carryTemplate,
                history: carryHistory,
                eligibleHeroes: ["alice", "bob", "cara"]
            ),
            "cara"
        )
        // After cara takes one, bob beats alice with alphabetical tie-break.
        carryHistory[carryTemplate, default: []].append("cara")
        XCTAssertEqual(
            ChoreRotationService.nextAssignee(
                templateRecordName: carryTemplate,
                history: carryHistory,
                eligibleHeroes: ["alice", "bob", "cara"]
            ),
            "bob"
        )
    }

    private func verifyEnabledRotationCarry() async throws {
        // Coordinator integration rides the public force-carry seam so the
        // private carry path is exercised with rotationEnabled true.
        let currentWeek = WeekMath.startOfWeek(for: Date(), payoutDay: .sunday)
        let pastWeek = WeekMath.weekStart(byAddingWeeks: -1, to: currentWeek)

        // Enabled picks the least-frequent hero per template.
        let enabled = try makeRotationHarness(heroNames: ["alice", "bob", "cara"])
        await seedRotationTemplate(in: enabled, recordName: "tmpl-dishes")
        await seedRotationTemplate(in: enabled, recordName: "tmpl-trash")
        // tmpl-dishes: alice x3, bob x1, cara x0 -> cara wins with zero counts.
        for index in 0 ..< 3 {
            await seedRotationQuest(
                in: enabled,
                templateRecordName: "tmpl-dishes",
                assigneeRecordName: "alice",
                weekOf: pastWeek,
                questRecordName: "hist-dishes-alice-\(index)"
            )
        }
        await seedRotationQuest(
            in: enabled,
            templateRecordName: "tmpl-dishes",
            assigneeRecordName: "bob",
            weekOf: pastWeek,
            questRecordName: "hist-dishes-bob-0"
        )
        // tmpl-trash: bob x3, alice x2, cara x2 -> alice wins alphabetical tie.
        for index in 0 ..< 3 {
            await seedRotationQuest(
                in: enabled,
                templateRecordName: "tmpl-trash",
                assigneeRecordName: "bob",
                weekOf: pastWeek,
                questRecordName: "hist-trash-bob-\(index)"
            )
        }
        for index in 0 ..< 2 {
            await seedRotationQuest(
                in: enabled,
                templateRecordName: "tmpl-trash",
                assigneeRecordName: "alice",
                weekOf: pastWeek,
                questRecordName: "hist-trash-alice-\(index)"
            )
            await seedRotationQuest(
                in: enabled,
                templateRecordName: "tmpl-trash",
                assigneeRecordName: "cara",
                weekOf: pastWeek,
                questRecordName: "hist-trash-cara-\(index)"
            )
        }
        let enabledOutcome = await enabled.coordinator.forceCarryForwardCurrentWeek(
            family: enabled.family,
            heroes: enabled.heroes,
            now: currentWeek,
            rotationEnabled: true
        )
        XCTAssertEqual(enabledOutcome.carried, 2)
        let enabledCurrent = enabled.cache.fetchQuests(
            family: enabled.family.id.recordName,
            weekInRange: WeekMath.weekRange(starting: currentWeek)
        )
        XCTAssertEqual(
            enabledCurrent.first { $0.templateRecordName == "tmpl-dishes" }?.assigneeRecordName,
            "cara"
        )
        XCTAssertEqual(
            enabledCurrent.first { $0.templateRecordName == "tmpl-trash" }?.assigneeRecordName,
            "alice"
        )
    }

    private func verifyDisabledRotationVerbatim() async throws -> (harness: RotationHarness, currentWeek: Date) {
        let currentWeek = WeekMath.startOfWeek(for: Date(), payoutDay: .sunday)
        let pastWeek = WeekMath.weekStart(byAddingWeeks: -1, to: currentWeek)

        // Disabled preserves the verbatim previous-week pair even when history
        // is skewed toward another hero.
        let disabled = try makeRotationHarness(heroNames: ["alice", "bob", "cara"])
        let olderWeek = WeekMath.weekStart(byAddingWeeks: -2, to: currentWeek)
        await seedRotationTemplate(in: disabled, recordName: "tmpl-verbatim")
        for index in 0 ..< 3 {
            await seedRotationQuest(
                in: disabled,
                templateRecordName: "tmpl-verbatim",
                assigneeRecordName: "alice",
                weekOf: olderWeek,
                questRecordName: "hist-verbatim-alice-\(index)"
            )
        }
        await seedRotationQuest(
            in: disabled,
            templateRecordName: "tmpl-verbatim",
            assigneeRecordName: "bob",
            weekOf: pastWeek,
            questRecordName: "past-verbatim-bob-0"
        )
        let disabledOutcome = await disabled.coordinator.forceCarryForwardCurrentWeek(
            family: disabled.family,
            heroes: disabled.heroes,
            now: currentWeek,
            rotationEnabled: false
        )
        XCTAssertEqual(disabledOutcome.carried, 1)
        let disabledCurrent = disabled.cache.fetchQuests(
            family: disabled.family.id.recordName,
            weekInRange: WeekMath.weekRange(starting: currentWeek)
        )
        XCTAssertEqual(disabledCurrent.count, 1)
        XCTAssertEqual(disabledCurrent.first?.templateRecordName, "tmpl-verbatim")
        XCTAssertEqual(disabledCurrent.first?.assigneeRecordName, "bob")
        return (disabled, currentWeek)
    }

    private func verifyEmptyRosterCarriesNothing(using harness: RotationHarness, currentWeek: Date) async {
        // WHY fail-closed roster: no eligible heroes carries nothing and mints nothing.
        let emptyOutcome = await harness.coordinator.forceCarryForwardCurrentWeek(
            family: harness.family,
            heroes: [],
            now: currentWeek,
            rotationEnabled: true
        )
        XCTAssertEqual(emptyOutcome.carried, 0)
        let afterEmpty = harness.cache.fetchQuests(
            family: harness.family.id.recordName,
            weekInRange: WeekMath.weekRange(starting: currentWeek)
        )
        XCTAssertEqual(afterEmpty.count, 1)
    }

    private struct RotationHarness {
        let coordinator: AutoPayoutCoordinator
        let cache: CacheService
        let family: Family
        let parent: Profile
        let heroes: [Profile]
    }

    private func makeRotationHarness(heroNames: [String]) throws -> RotationHarness {
        let zoneID = CKRecordZone.ID(zoneName: "RotationZone", ownerName: "Owner")
        let cloudKit = MockCloudKitService(zoneID: zoneID)
        let cache = try CacheService(inMemory: true)
        let appState = AppState()
        appState.cacheService = cache
        let toast = ToastManager()
        let notification = NotificationService(cloudKit: cloudKit, appState: appState, cacheService: cache)
        let xp = XPService(
            cloudKit: cloudKit,
            notificationService: notification,
            cacheService: cache,
            appState: appState
        )
        let treasury = TreasuryService(
            cloudKit: cloudKit,
            notificationService: notification,
            cacheService: cache,
            appState: appState
        )
        let quest = QuestService(
            cloudKit: cloudKit,
            xpService: xp,
            notificationService: notification,
            cacheService: cache,
            treasuryService: treasury,
            toastManager: toast,
            appState: appState
        )
        let familyService = FamilyService(
            cloudKit: cloudKit,
            appState: appState,
            questService: quest,
            cacheService: cache
        )
        let userID = CKRecord.ID(recordName: "user-rotation", zoneID: zoneID)
        let family = Family(
            name: "Rotation Guild",
            creatorUserRecordName: userID.recordName,
            payoutDay: .sunday,
            id: CKRecord.ID(recordName: "family-rotation", zoneID: zoneID)
        )
        let parent = Profile(
            displayName: "Parent",
            role: .guildMaster,
            iCloudUserID: userID,
            family: CKRecord.Reference(recordID: family.id, action: .none),
            id: CKRecord.ID(recordName: "parent-rotation", zoneID: zoneID)
        )
        var heroes: [Profile] = []
        for name in heroNames {
            heroes.append(
                Profile(
                    displayName: name.capitalized,
                    role: .hero,
                    iCloudUserID: CKRecord.ID(recordName: "user-\(name)", zoneID: zoneID),
                    family: CKRecord.Reference(recordID: family.id, action: .none),
                    id: CKRecord.ID(recordName: name, zoneID: zoneID)
                )
            )
        }
        appState.currentProfile = parent
        appState.family = family
        appState.familyZoneID = zoneID
        appState.isZoneOwner = cloudKit.activeIsOwner
        appState.authStatus = .authenticated
        cache.context?.insert(FamilyCache(from: family))
        cache.context?.insert(ProfileCache(from: parent))
        for hero in heroes {
            cache.context?.insert(ProfileCache(from: hero))
        }
        _ = cache.saveContext()
        let coordinator = AutoPayoutCoordinator(
            treasuryService: treasury,
            questService: quest,
            familyService: familyService,
            appState: appState,
            toastManager: toast
        )
        return RotationHarness(
            coordinator: coordinator,
            cache: cache,
            family: family,
            parent: parent,
            heroes: heroes
        )
    }

    private func seedRotationTemplate(in harness: RotationHarness, recordName: String) async {
        let template = QuestTemplate(
            name: recordName,
            description: "Rotation chore",
            defaultGold: 500,
            xpReward: 50,
            scheduleType: .weeklyFlexible,
            createdBy: CKRecord.Reference(recordID: harness.parent.id, action: .none),
            family: CKRecord.Reference(recordID: harness.family.id, action: .none),
            id: CKRecord.ID(recordName: recordName, zoneID: harness.family.id.zoneID)
        )
        await harness.cache.upsertQuestTemplate(template)
    }

    private func seedRotationQuest(
        in harness: RotationHarness,
        templateRecordName: String,
        assigneeRecordName: String,
        weekOf: Date,
        questRecordName: String
    ) async {
        let zoneID = harness.family.id.zoneID
        let quest = Quest(
            template: CKRecord.Reference(
                recordID: CKRecord.ID(recordName: templateRecordName, zoneID: zoneID),
                action: .none
            ),
            assignee: CKRecord.Reference(
                recordID: CKRecord.ID(recordName: assigneeRecordName, zoneID: zoneID),
                action: .none
            ),
            goldReward: 500,
            xpReward: 50,
            scheduleType: .weeklyFlexible,
            weekOf: weekOf,
            createdBy: CKRecord.Reference(recordID: harness.parent.id, action: .none),
            family: CKRecord.Reference(recordID: harness.family.id, action: .none),
            name: templateRecordName,
            id: CKRecord.ID(recordName: questRecordName, zoneID: zoneID)
        )
        await harness.cache.upsertQuest(quest)
    }
}
