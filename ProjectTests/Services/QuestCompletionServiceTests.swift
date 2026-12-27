//
//  QuestCompletionServiceTests.swift
//  LootList
//
//  Created by Ben Mackin on 9/9/26.
//

import CloudKit
import Foundation
@testable import LootList
import Testing

@MainActor
struct QuestCompletionServiceTests {
    private struct TestStack {
        let zoneID: CKRecordZone.ID
        let mock: MockCloudKitService
        let cloudKit: any CloudKitServiceProtocol
        let cache: CacheService
        let appState: AppState
        let hero: Profile
        let family: Family
    }

    private func makeStack() throws -> TestStack {
        let zoneID = CKRecordZone.ID(zoneName: "TestZone", ownerName: "TestOwner")
        let mock = MockCloudKitService()
        mock.activeFamilyZoneID = zoneID
        mock.activeIsOwner = true
        let cloudKit: any CloudKitServiceProtocol = mock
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
        return TestStack(zoneID: zoneID, mock: mock, cloudKit: cloudKit, cache: cache, appState: appState, hero: hero, family: family)
    }

    private func makeCompletionService(
        cloudKit: any CloudKitServiceProtocol,
        cache: CacheService,
        appState: AppState
    ) -> QuestCompletionService {
        let xpService = XPService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let rewardService = QuestRewardService(
            cloudKit: cloudKit,
            cacheService: cache,
            appState: appState,
            syncCoordinator: NoopSyncEnqueuing(),
            xpService: xpService
        )
        return QuestCompletionService(
            cloudKit: cloudKit,
            cacheService: cache,
            appState: appState,
            syncCoordinator: NoopSyncEnqueuing(),
            xpService: xpService,
            rewardService: rewardService
        )
    }

    @Test
    func `push delivered completion double ingest awards trophy exactly once`() async throws {
        let stack = try makeStack()
        let zoneID = stack.zoneID
        let cloudKit = stack.cloudKit
        let cache = stack.cache
        let appState = stack.appState
        let hero = stack.hero
        let family = stack.family
        let completionService = makeCompletionService(cloudKit: cloudKit, cache: cache, appState: appState)
        let achievementService = AchievementService(cloudKit: cloudKit, cacheService: cache, appState: appState)

        let familyRef = ExhaustiveCacheFixtures.sharedFamilyRef(zoneID: zoneID)
        let heroRef = CKRecord.Reference(recordID: hero.id, action: .none)
        let weekOf = WeekMath.mondayOfWeek(for: Date())
        let quest = Quest(
            template: CKRecord.Reference(recordID: CKRecord.ID(recordName: "tmpl-push-1", zoneID: zoneID), action: .none),
            assignee: heroRef,
            goldReward: 2500,
            xpReward: 50,
            scheduleType: .weeklyFlexible,
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: .autoApprove,
            weekOf: weekOf,
            createdBy: CKRecord.Reference(recordID: family.id, action: .none),
            family: familyRef,
            name: "Push Quest",
            id: CKRecord.ID(recordName: "quest-push-1", zoneID: zoneID)
        )
        let achievement = Achievement(
            id: CKRecord.ID(recordName: "fam1-\(AchievementRequirement.firstQuest.rawValue)", zoneID: zoneID),
            name: "First Steps",
            description: "Complete your first quest",
            iconSystemName: "shoeprints.fill",
            category: .quest,
            requirementType: .firstQuest,
            requirementValue: 1,
            family: familyRef
        )
        let completion = QuestCompletion(
            quest: CKRecord.Reference(recordID: quest.id, action: .none),
            completedBy: heroRef,
            approvalMode: .autoApprove,
            completedDate: weekOf,
            weekOf: weekOf,
            family: familyRef,
            id: CKRecord.ID(recordName: "log-push-1", zoneID: zoneID)
        )
        let reward = RewardEvent(
            profile: heroRef,
            questCompletion: CKRecord.Reference(recordID: completion.id, action: .none),
            xpAmount: 50,
            goldAmount: 2500,
            timestamp: weekOf,
            family: familyRef,
            id: RewardEvent.recordID(completionRecordName: completion.id.recordName, zoneID: zoneID)
        )

        let container = try #require(cache.container)
        let background = BackgroundCacheActor(container: container)
        let resolver = CKSyncConflictResolver(cacheService: cache, appState: appState)
        let handler = CKSyncEngineDelegateHandler(
            backgroundCache: background,
            conflictResolver: resolver,
            cacheService: cache,
            appState: appState
        )
        let pushRecords = [quest.toRecord(), completion.toRecord(), achievement.toRecord(), reward.toRecord()]
        // WHY duplicate push: redelivery must collapse to one cached row per deterministic ID.
        await handler.ingest(records: pushRecords, databaseScope: .private, zoneID: zoneID, notifiesOnCompletion: false)
        await handler.ingest(records: pushRecords, databaseScope: .private, zoneID: zoneID, notifiesOnCompletion: false)

        #expect(cache.fetchQuestCompletions(family: family.id.recordName).count == 1)
        #expect(cache.fetchRewardEvents(family: family.id.recordName).count == 1)
        #expect(completionService.cachedQuestLogs(forQuest: quest).count == 1)

        for type in [CachedRecordType.quest, .questCompletion, .achievement, .profileAchievement, .ledgerEntry, .goal] {
            cache.markCacheFreshForTests(familyRecordName: family.id.recordName, type: type)
        }

        // WHY foreground catchup rides evaluateAll so terminated pushes still award.
        let first = try await achievementService.evaluateAll(for: hero, family: family)
        #expect(first.contains { $0.requirementType == .firstQuest })
        let second = try await achievementService.evaluateAll(for: hero, family: family)
        #expect(second.isEmpty)

        let earned = cache.fetchProfileAchievements(profileRecordName: hero.id.recordName, family: family.id.recordName)
        #expect(earned.count == 1)
        let expectedID = ProfileAchievement.recordID(profileID: hero.id, achievementID: achievement.id, zoneID: zoneID)
        #expect(earned.first?.recordName == expectedID.recordName)
        #expect(cache.fetchRewardEvents(family: family.id.recordName).count == 1)
    }

    @Test
    func `offline empty cache falls back to cached helpers`() async throws {
        let stack = try makeStack()
        let mock = stack.mock
        let cloudKit = stack.cloudKit
        let cache = stack.cache
        let appState = stack.appState
        let hero = stack.hero
        let family = stack.family
        let completionService = makeCompletionService(cloudKit: cloudKit, cache: cache, appState: appState)
        let achievementService = AchievementService(cloudKit: cloudKit, cacheService: cache, appState: appState)

        // WHY offline first: empty cache must render seeded catalog and empty logs without CloudKit.
        #expect(achievementService.cachedOrSeededAchievementCaches(for: family).count == 12)
        let weekOf = WeekMath.mondayOfWeek(for: Date())
        let quest = Quest(
            template: CKRecord.Reference(recordID: CKRecord.ID(recordName: "tmpl-offline", zoneID: hero.id.zoneID), action: .none),
            assignee: CKRecord.Reference(recordID: hero.id, action: .none),
            goldReward: 1000,
            xpReward: 20,
            scheduleType: .weeklyFlexible,
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: .autoApprove,
            weekOf: weekOf,
            createdBy: CKRecord.Reference(recordID: family.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            name: "Offline Quest",
            id: CKRecord.ID(recordName: "quest-offline", zoneID: hero.id.zoneID)
        )
        #expect(completionService.cachedQuestLogs(forQuest: quest).isEmpty)

        mock.fetchError = CloudKitServiceError.networkUnavailable
        cache.markCacheFreshForTests(familyRecordName: family.id.recordName, type: .questCompletion)
        let logs = try await completionService.fetchQuestLogs(for: hero)
        #expect(logs.isEmpty)
    }

    @Test
    func `parent marking child autoApprove quest complete credits child fully`() async throws {
        let stack = try makeStack()
        let zoneID = stack.zoneID
        let cloudKit = stack.cloudKit
        let cache = stack.cache
        let appState = stack.appState
        var family = stack.family
        family.payoutPolicy = .realTime
        var hero = stack.hero
        hero.payoutPolicy = .realTime
        let parentID = CKRecord.ID(recordName: "parent-on-behalf", zoneID: zoneID)
        let parent = Profile(
            displayName: "Dad",
            role: .guildMaster,
            iCloudUserID: parentID,
            family: CKRecord.Reference(recordID: family.id, action: .none),
            id: parentID
        )

        await cache.upsertFamily(family)
        await cache.upsertProfile(hero)
        await cache.upsertProfile(parent)
        appState.family = family
        appState.currentProfile = parent

        let xpService = XPService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let treasuryService = TreasuryService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let rewardService = QuestRewardService(
            cloudKit: cloudKit,
            cacheService: cache,
            appState: appState,
            syncCoordinator: NoopSyncEnqueuing(),
            xpService: xpService,
            treasuryService: treasuryService
        )
        let completionService = QuestCompletionService(
            cloudKit: cloudKit,
            cacheService: cache,
            appState: appState,
            syncCoordinator: NoopSyncEnqueuing(),
            xpService: xpService,
            rewardService: rewardService
        )

        let weekOf = WeekMath.startOfWeek(for: Date(), payoutDay: family.payoutDay)
        let quest = Quest(
            template: CKRecord.Reference(recordID: CKRecord.ID(recordName: "tmpl-parent-auto", zoneID: zoneID), action: .none),
            assignee: CKRecord.Reference(recordID: hero.id, action: .none),
            goldReward: 1000,
            xpReward: 40,
            scheduleType: .weeklyFlexible,
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: .autoApprove,
            weekOf: weekOf,
            createdBy: CKRecord.Reference(recordID: parent.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            name: "Keep Room Clean",
            id: CKRecord.ID(recordName: "quest-parent-auto", zoneID: zoneID)
        )
        await cache.upsertQuest(quest)

        // Parent calls markComplete even when supplying their own parent profile (or the child's).
        let completion = try await completionService.markComplete(quest: quest, by: parent, note: "Checked room")

        #expect(completion.completedBy.recordID == hero.id)
        #expect(completion.verificationStatus == .autoApproved)
        #expect(completion.xpCredited == 40)
        #expect(completion.note == "Checked room")

        let cachedHero = try #require(cache.fetchProfile(recordName: hero.id.recordName, family: family.id.recordName))
        let cachedParent = try #require(cache.fetchProfile(recordName: parent.id.recordName, family: family.id.recordName))
        #expect(cachedHero.xpTotal == hero.xp + 40)
        #expect(cachedParent.xpTotal == 0)

        let rewardID = RewardEvent.recordID(completionRecordName: completion.id.recordName, zoneID: zoneID)
        let rewardRow = try #require(cache.fetchRewardEvent(recordName: rewardID.recordName, family: family.id.recordName))
        #expect(rewardRow.profileRecordName == hero.id.recordName)
        #expect(rewardRow.goldAmount == 1000)

        let ledgers = cache.fetchLedgerEntries(family: family.id.recordName)
        #expect(BucketService.totalBalance(for: ledgers, profileRecordName: hero.id.recordName) == 1000)
        #expect(BucketService.totalBalance(for: ledgers, profileRecordName: parent.id.recordName) == 0)
    }

    @Test
    func `parent marking child parentVerify quest complete verifies immediately and credits child`() async throws {
        try await RPGFlagGate.withRPGFlag(true) {
            let stack = try makeStack()
            let zoneID = stack.zoneID
            let cloudKit = stack.cloudKit
            let cache = stack.cache
            let appState = stack.appState
            var family = stack.family
            family.payoutPolicy = .realTime
            var hero = stack.hero
            hero.payoutPolicy = .realTime
            let parentID = CKRecord.ID(recordName: "parent-verify-behalf", zoneID: zoneID)
            let parent = Profile(
                displayName: "Mom",
                role: .guildMaster,
                iCloudUserID: parentID,
                family: CKRecord.Reference(recordID: family.id, action: .none),
                id: parentID
            )

            await cache.upsertFamily(family)
            await cache.upsertProfile(hero)
            await cache.upsertProfile(parent)
            appState.family = family
            appState.currentProfile = parent
            appState.authStatus = .authenticated

            let xpService = XPService(cloudKit: cloudKit, cacheService: cache, appState: appState)
            let treasuryService = TreasuryService(cloudKit: cloudKit, cacheService: cache, appState: appState)
            let gemService = GemService(
                cloudKitService: cloudKit,
                cacheService: cache,
                appState: appState
            )
            let lootDropService = LootDropService(gemService: gemService)
            lootDropService.rollProvider = { rarity, _ in
                LootDrop(gemAmount: 12, description: "Test Gem Pouch", rarity: rarity)
            }
            let rewardService = QuestRewardService(
                cloudKit: cloudKit,
                cacheService: cache,
                appState: appState,
                syncCoordinator: NoopSyncEnqueuing(),
                xpService: xpService,
                treasuryService: treasuryService,
                lootDropService: lootDropService
            )
            let completionService = QuestCompletionService(
                cloudKit: cloudKit,
                cacheService: cache,
                appState: appState,
                syncCoordinator: NoopSyncEnqueuing(),
                xpService: xpService,
                rewardService: rewardService
            )

            let weekOf = WeekMath.startOfWeek(for: Date(), payoutDay: family.payoutDay)
            let quest = Quest(
                template: CKRecord.Reference(recordID: CKRecord.ID(recordName: "tmpl-parent-verify", zoneID: zoneID), action: .none),
                assignee: CKRecord.Reference(recordID: hero.id, action: .none),
                goldReward: 1000,
                xpReward: 50,
                scheduleType: .weeklyFlexible,
                targetCount: 1,
                isAllOrNothing: false,
                approvalMode: .parentVerify,
                weekOf: weekOf,
                createdBy: CKRecord.Reference(recordID: parent.id, action: .none),
                family: CKRecord.Reference(recordID: family.id, action: .none),
                name: "Keep Bathroom Clean",
                id: CKRecord.ID(recordName: "quest-parent-verify", zoneID: zoneID)
            )
            await cache.upsertQuest(quest)

            let completedAt = Date()
            let completion = try await completionService.markComplete(quest: quest, by: hero, at: completedAt)

            #expect(completion.completedBy.recordID == hero.id)
            #expect(completion.verificationStatus == .verified)
            #expect(completion.verifiedBy?.recordID == parent.id)
            #expect(completion.verifiedDate == completedAt)
            #expect(completion.xpCredited == 50)

            let cachedHero = try #require(cache.fetchProfile(recordName: hero.id.recordName, family: family.id.recordName))
            let cachedParent = try #require(cache.fetchProfile(recordName: parent.id.recordName, family: family.id.recordName))
            #expect(cachedHero.xpTotal == hero.xp + 50)
            #expect(cachedParent.xpTotal == 0)

            let gemLedgerID = GemLedger.deterministicRecordID(
                profileRecordName: hero.id.recordName,
                eventKey: completion.id.recordName,
                source: "lootDrop",
                zoneID: zoneID
            )
            let gemRow = try #require(cache.fetchGemLedger(recordName: gemLedgerID.recordName, family: family.id.recordName))
            #expect(gemRow.amount == 12)
            #expect(gemRow.profileRecordName == hero.id.recordName)

            let ledgers = cache.fetchLedgerEntries(family: family.id.recordName)
            #expect(BucketService.totalBalance(for: ledgers, profileRecordName: hero.id.recordName) == 1000)
            #expect(BucketService.totalBalance(for: ledgers, profileRecordName: parent.id.recordName) == 0)
        }
    }

    @Test
    func `parent supplying unrelated sibling profile throws unauthorized`() async throws {
        let stack = try makeStack()
        let zoneID = stack.zoneID
        let cloudKit = stack.cloudKit
        let cache = stack.cache
        let appState = stack.appState
        let family = stack.family
        let hero = stack.hero
        let parentID = CKRecord.ID(recordName: "parent-sibling-guard", zoneID: zoneID)
        let parent = Profile(
            displayName: "Dad",
            role: .guildMaster,
            iCloudUserID: parentID,
            family: CKRecord.Reference(recordID: family.id, action: .none),
            id: parentID
        )
        let siblingID = CKRecord.ID(recordName: "hero-sibling", zoneID: zoneID)
        let sibling = Profile(
            displayName: "Sibling",
            role: .hero,
            iCloudUserID: siblingID,
            family: CKRecord.Reference(recordID: family.id, action: .none),
            id: siblingID
        )
        await cache.upsertFamily(family)
        await cache.upsertProfile(hero)
        await cache.upsertProfile(parent)
        await cache.upsertProfile(sibling)
        appState.family = family
        appState.currentProfile = parent

        let completionService = makeCompletionService(cloudKit: cloudKit, cache: cache, appState: appState)
        let weekOf = WeekMath.startOfWeek(for: Date(), payoutDay: family.payoutDay)
        let quest = Quest(
            template: CKRecord.Reference(recordID: CKRecord.ID(recordName: "tmpl-sib", zoneID: zoneID), action: .none),
            assignee: CKRecord.Reference(recordID: hero.id, action: .none),
            goldReward: 500,
            xpReward: 15,
            scheduleType: .weeklyFlexible,
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: .autoApprove,
            weekOf: weekOf,
            createdBy: CKRecord.Reference(recordID: parent.id, action: .none),
            family: CKRecord.Reference(recordID: family.id, action: .none),
            name: "Arya Only Chore",
            id: CKRecord.ID(recordName: "quest-sib", zoneID: zoneID)
        )

        await #expect(throws: FamilyServiceError.unauthorized) {
            try await completionService.markComplete(quest: quest, by: sibling)
        }
    }
}
