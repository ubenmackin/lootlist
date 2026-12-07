//
//  AppLifecycleCoordinatorTests+ForceRollover.swift
//  LootList
//
//  Created by Ben Mackin on 12/07/26.
//

import CloudKit
import Foundation
@testable import LootList
import Testing

@MainActor
extension AppLifecycleCoordinatorTests {
    // MARK: - Force Rollover Matrix

    @Test
    func `manual force carry is idempotent`() async throws {
        let defaults = UserDefaults.ephemeral()
        let appState = AppState(defaults: defaults)
        let zoneID = CKRecordZone.ID(zoneName: "ForceCarryZone", ownerName: "Owner")
        let family = Family(
            name: "Force Family",
            creatorUserRecordName: MockCloudKitService.mockUserRecordName,
            payoutDay: .sunday,
            id: CKRecord.ID(recordName: "fam-force", zoneID: zoneID)
        )
        let parent = Profile(
            displayName: "GM",
            role: .guildMaster,
            iCloudUserID: CKRecord.ID(recordName: MockCloudKitService.mockUserRecordName, zoneID: zoneID),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            id: CKRecord.ID(recordName: "parent-force", zoneID: zoneID)
        )
        let hero = Profile(
            displayName: "Hero",
            role: .hero,
            iCloudUserID: CKRecord.ID(recordName: "hero-user", zoneID: zoneID),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            id: CKRecord.ID(recordName: "hero-force", zoneID: zoneID)
        )
        appState.family = family
        appState.currentProfile = parent
        appState.familyZoneID = zoneID
        appState.isZoneOwner = true
        appState.authStatus = .authenticated

        let cloudKit = MockCloudKitService()
        cloudKit.seedMockRecords([family, parent, hero])
        let counting = CountingSyncCoordinator()
        let lifecycle = try makeLifecycle(appState: appState, cloudKit: cloudKit, sync: counting, defaults: defaults)
        lifecycle.setHasCompletedInitialBootstrapForTests(true)

        let cache = try #require(appState.cacheService)
        await cache.upsertFamily(family)
        await cache.upsertProfile(parent)
        await cache.upsertProfile(hero)
        let template = QuestTemplate(
            name: "Clean Room",
            description: "Tidy",
            defaultGold: 500,
            xpReward: 50,
            scheduleType: .weeklyFlexible,
            createdBy: CKRecord.Reference(recordID: parent.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            isActive: true,
            id: CKRecord.ID(recordName: "tmpl-force", zoneID: zoneID)
        )
        await cache.upsertQuestTemplate(template)
        cloudKit.seedMockRecords([template])
        let currentWeek = WeekMath.startOfWeek(for: Date(), payoutDay: .sunday)
        let pastWeek = WeekMath.weekStart(byAddingWeeks: -1, to: currentWeek)
        let pastQuest = Quest(
            template: CKRecord.Reference(recordID: template.id, action: .none),
            assignee: CKRecord.Reference(recordID: hero.id, action: .none),
            goldReward: 500,
            xpReward: 50,
            scheduleType: .weeklyFlexible,
            weekOf: pastWeek,
            createdBy: CKRecord.Reference(recordID: parent.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            name: "Clean Room",
            id: CKRecord.ID(recordName: "past-force", zoneID: zoneID)
        )
        await cache.upsertQuest(pastQuest)
        cloudKit.seedMockRecords([pastQuest])
        // WHY missing-week precondition: current week starts empty so force must mint exactly one pair.
        let empty = cache.fetchQuests(family: family.id.recordName, weekInRange: WeekMath.weekRange(starting: currentWeek))
        #expect(empty.isEmpty)

        let first = await lifecycle.requestForceRollover(now: currentWeek)
        #expect(first.skipReason == nil)
        #expect(first.carried == 1)
        let actives = cache.fetchQuests(family: family.id.recordName, weekInRange: WeekMath.weekRange(starting: currentWeek))
            .filter { $0.isActive && $0.templateRecordName == template.id.recordName && $0.assigneeRecordName == hero.id.recordName }
        #expect(actives.count == 1)

        let second = await lifecycle.requestForceRollover(now: currentWeek)
        #expect(second.carried == 0)
        let activesAfter = cache.fetchQuests(family: family.id.recordName, weekInRange: WeekMath.weekRange(starting: currentWeek))
            .filter { $0.isActive && $0.templateRecordName == template.id.recordName && $0.assigneeRecordName == hero.id.recordName }
        #expect(activesAfter.count == 1)
    }

    @Test
    func `manual sync surfaces pending identity`() throws {
        let defaults = UserDefaults.ephemeral()
        let appState = AppState(defaults: defaults)
        let zoneID = CKRecordZone.ID(zoneName: "StuckZone", ownerName: "Owner")
        let family = Family(
            name: "Stuck Family",
            creatorUserRecordName: MockCloudKitService.mockUserRecordName,
            payoutDay: .sunday,
            id: CKRecord.ID(recordName: "fam-stuck", zoneID: zoneID)
        )
        let parent = Profile(
            displayName: "GM",
            role: .guildMaster,
            iCloudUserID: CKRecord.ID(recordName: MockCloudKitService.mockUserRecordName, zoneID: zoneID),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            id: CKRecord.ID(recordName: "parent-stuck", zoneID: zoneID)
        )
        appState.family = family
        appState.currentProfile = parent
        appState.familyZoneID = zoneID
        appState.isZoneOwner = true
        appState.authStatus = .authenticated

        let cloudKit = MockCloudKitService()
        cloudKit.seedMockRecords([family, parent])
        let cache = try CacheService(inMemory: true, defaults: defaults)
        appState.cacheService = cache
        if let container = cache.container {
            appState.backgroundCacheActor = BackgroundCacheActor(container: container)
        }
        let background = try BackgroundCacheActor(container: #require(cache.container))
        let resolver = CKSyncConflictResolver(cacheService: cache, appState: appState)
        let handler = CKSyncEngineDelegateHandler(
            backgroundCache: background,
            conflictResolver: resolver,
            cacheService: cache,
            appState: appState
        )
        let realCoordinator = CKSyncEngineCoordinator(
            cloudKitService: cloudKit,
            delegateHandler: handler,
            appState: appState,
            defaults: defaults
        )
        let appSync = AppSyncCoordinator()
        let migrations = DataMigrationsCoordinator(defaults: defaults)
        let toast = ToastManager()
        let notification = NotificationService(cloudKit: cloudKit, appState: appState, cacheService: cache, defaults: defaults)
        let xp = XPService(cloudKit: cloudKit, notificationService: notification, cacheService: cache, appState: appState)
        let treasury = TreasuryService(cloudKit: cloudKit, notificationService: notification, cacheService: cache, appState: appState)
        let quest = QuestService(
            cloudKit: cloudKit,
            xpService: xp,
            notificationService: notification,
            cacheService: cache,
            treasuryService: treasury,
            toastManager: toast,
            appState: appState
        )
        let familyService = FamilyService(cloudKit: cloudKit, appState: appState, questService: quest, cacheService: cache)
        let autoPayout = AutoPayoutCoordinator(treasuryService: treasury, questService: quest, familyService: familyService, appState: appState, toastManager: toast)
        let lifecycle = AppLifecycleCoordinator(
            appState: appState,
            cloudKitService: cloudKit,
            syncCoordinator: realCoordinator,
            appSyncCoordinator: appSync,
            dataMigrationsCoordinator: migrations,
            autoPayoutCoordinator: autoPayout
        )
        lifecycle.setHasCompletedInitialBootstrapForTests(true)

        realCoordinator.noteStuckSaveDiagnostic(
            recordName: "stuck-quest-1",
            type: "quest",
            reason: "local row still present",
            family: family.id.recordName
        )
        // WHY display-truth: footnote names the stall without promoting cache freshness.
        #expect(lifecycle.stuckRecordDiagnostic?.contains("stuck-quest-1") == true)
        #expect(cache.isCacheFresh(familyRecordName: family.id.recordName, type: .quest, scope: .private) == false)
        #expect(cache.isCacheFresh(familyRecordName: family.id.recordName, type: .quest, scope: .shared) == false)
    }
}
