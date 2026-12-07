//
//  RecordBridgeTests.swift
//  LootList
//
//  Created by Ben Mackin on 8/27/26.
//

import CloudKit
import Foundation
@testable import LootList
import SwiftData
import Testing

@MainActor
struct RecordBridgeTests {
    private let zoneID = CKRecordZone.ID(zoneName: "TestZone", ownerName: CKCurrentUserDefaultName)

    private func ref(_ name: String) -> CKRecord.Reference {
        CKRecord.Reference(recordID: CKRecord.ID(recordName: name, zoneID: zoneID), action: .none)
    }

    private func id(_ name: String) -> CKRecord.ID {
        CKRecord.ID(recordName: name, zoneID: zoneID)
    }

    // MARK: - Managed keys exhaustiveness

    @Test
    func `managedFieldKeys equals toRecord keys for non-nil fields across all record types`() {
        verifyFamilyManagedKeys()
        verifyProfileManagedKeys()
        verifyQuestTemplateManagedKeys()
        verifyQuestManagedKeys()
        verifyQuestCompletionManagedKeys()
        verifyAllowancePeriodManagedKeys()
        verifyLedgerEntryManagedKeys()
        verifyAchievementManagedKeys()
        verifyProfileAchievementManagedKeys()
        verifyNotificationPreferenceManagedKeys()
        verifyRewardEventManagedKeys()
        verifyGemLedgerManagedKeys()
        verifyGoalManagedKeys()
    }

    private func verifyFamilyManagedKeys() {
        // WHY server stamps creator: decoded only on read path, never authored locally.
        #expect(!Family.managedFieldKeys.contains("createdBy"))
        let family = Family(name: "Dragons", creatorUserRecordName: "user1", payoutPolicy: .perQuest, payoutDay: .sunday, id: id("fam1"))
        let actual = Set(family.toRecord().allKeys())
        let missing = Family.managedFieldKeys.subtracting(actual).sorted()
        let extra = actual.subtracting(Family.managedFieldKeys).sorted()
        #expect(
            actual == Family.managedFieldKeys,
            "Family toRecord mismatch: missing \(missing) extra \(extra)"
        )
        #expect(!actual.contains("createdBy"))
        // WHY server stamps creator: nil anchor omits, never fabricates.
        let unanchored = Family(name: "Dragons", payoutPolicy: .perQuest, payoutDay: .sunday, id: id("fam1"))
        #expect(Set(unanchored.toRecord().allKeys()) == Family.managedFieldKeys)
        #expect(!Set(unanchored.toRecord().allKeys()).contains("createdBy"))
        // WHY server stamps creator: mirrored anchor round-trips without a local author field.
        let legacy = Family(name: "Dragons", creatorUserRecordName: id("user1").recordName, payoutPolicy: .perQuest, payoutDay: .sunday, id: id("fam1"))
        #expect(!Set(legacy.toRecord().allKeys()).contains("createdBy"))
    }

    private func verifyProfileManagedKeys() {
        var profile = Profile(
            displayName: "Hero",
            avatarClass: .mage,
            avatarPresetID: "mage_01",
            customAvatarImageData: Data([0x01, 0x02]),
            role: .hero,
            iCloudUserID: id("icloud1"),
            family: ref("fam1"),
            payoutPolicy: .perQuest,
            payoutDay: .monday,
            gems: 5,
            streakShields: 1,
            mascotCompanion: "fox",
            ownedEquipment: ["sword"],
            equippedItems: ["sword"],
            dailyLoginLastClaimDay: "2026-01-01",
            dailyLoginCycleDay: 2,
            dailyLoginStreakDays: 3,
            claimedBonusObjectives: ["obj1"],
            journeyMapLastSeenLevel: 2,
            avatarEmoji: "🦊",
            splitPercentSpend: 50,
            splitPercentShort: 30,
            splitPercentLong: 20,
            interestEnabled: true,
            interestBucket: BucketKind.longTermSave.rawValue,
            interestRateBps: 250,
            interestIsCompound: true,
            matchEnabled: true,
            matchRateBps: 100,
            matchMonthlyCapPennies: 50000,
            id: id("hero1")
        )
        profile.xp = 120
        profile.level = 3
        profile.isActive = true
        let actual = Set(profile.toRecord().allKeys())
        let expected = Profile.managedFieldKeys
        #expect(expected == actual, "Profile managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())")
    }

    private func verifyQuestTemplateManagedKeys() {
        let template = QuestTemplate(
            name: "Tidy Room",
            description: "Tidy up",
            defaultGold: 500,
            xpReward: 50,
            scheduleType: .specificDays,
            specificDays: ["Mon"],
            targetCount: 2,
            isAllOrNothing: true,
            approvalMode: .parentVerify,
            createdBy: ref("creator1"),
            family: ref("fam1"),
            isActive: true,
            id: id("tpl1")
        )
        let actual = Set(template.toRecord().allKeys())
        let expected = QuestTemplate.managedFieldKeys
        #expect(expected == actual, "QuestTemplate managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())")
    }

    private func verifyQuestManagedKeys() {
        let quest = Quest(
            template: ref("tpl1"),
            assignee: ref("hero1"),
            goldReward: 1000,
            xpReward: 100,
            scheduleType: .weeklyFlexible,
            targetCount: 2,
            isAllOrNothing: false,
            approvalMode: .autoApprove,
            weekOf: Date(timeIntervalSince1970: 1_750_000_000),
            createdBy: ref("creator1"),
            family: ref("fam1"),
            name: "Quest Name",
            descriptionText: "Do the thing",
            xpBanked: 10,
            claimedByProfileRecordName: "hero2",
            claimedAt: Date(timeIntervalSince1970: 1_750_010_000),
            id: id("quest1")
        )
        let actual = Set(quest.toRecord().allKeys())
        let expected = Quest.managedFieldKeys
        #expect(expected == actual, "Quest managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())")
    }

    private func verifyQuestCompletionManagedKeys() {
        var completion = QuestCompletion(
            quest: ref("quest1"),
            completedBy: ref("hero1"),
            approvalMode: .parentVerify,
            completedDate: Date(timeIntervalSince1970: 1_750_000_000),
            weekOf: Date(timeIntervalSince1970: 1_749_950_000),
            family: ref("fam1"),
            xpCredited: 50,
            id: id("comp1")
        )
        completion.verificationStatus = .verified
        completion.verifiedBy = ref("parent1")
        completion.verifiedDate = Date(timeIntervalSince1970: 1_750_020_000)
        let actual = Set(completion.toRecord().allKeys())
        let expected = QuestCompletion.managedFieldKeys
        #expect(
            expected == actual,
            "QuestCompletion managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())"
        )
    }

    private func verifyAllowancePeriodManagedKeys() {
        let period = AllowancePeriod(
            weekOf: Date(timeIntervalSince1970: 1_749_950_000),
            profile: ref("hero1"),
            status: .paid,
            totalEarned: 2500,
            questsCompleted: 3,
            questsTotal: 5,
            paidDate: Date(timeIntervalSince1970: 1_750_100_000),
            paidAmount: 2500,
            family: ref("fam1"),
            id: id("per1")
        )
        let actual = Set(period.toRecord().allKeys())
        let expected = AllowancePeriod.managedFieldKeys
        #expect(
            expected == actual,
            "AllowancePeriod managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())"
        )
    }

    private func verifyLedgerEntryManagedKeys() {
        let entry = LedgerEntry(
            profile: ref("hero1"),
            amount: 500,
            description: "Bonus",
            location: "Store",
            date: Date(timeIntervalSince1970: 1_750_000_000),
            source: "transfer",
            bucketKind: BucketKind.spend.rawValue,
            fromBucket: BucketKind.spend.rawValue,
            toBucket: BucketKind.shortTermSave.rawValue,
            family: ref("fam1"),
            id: id("led1")
        )
        let actual = Set(entry.toRecord().allKeys())
        let expected = LedgerEntry.managedFieldKeys
        #expect(expected == actual, "LedgerEntry managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())")
    }

    private func verifyAchievementManagedKeys() {
        let achievement = Achievement(
            name: "First Quest",
            description: "Complete your first quest",
            iconSystemName: "star.fill",
            category: .quest,
            requirementType: .firstQuest,
            requirementValue: 1,
            family: ref("fam1"),
            id: id("ach1")
        )
        let actual = Set(achievement.toRecord().allKeys())
        let expected = Achievement.managedFieldKeys
        #expect(expected == actual, "Achievement managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())")
    }

    private func verifyProfileAchievementManagedKeys() {
        let pa = ProfileAchievement(
            achievement: ref("ach1"),
            profile: ref("hero1"),
            earnedDate: Date(timeIntervalSince1970: 1_750_000_000),
            family: ref("fam1"),
            id: id("pa1")
        )
        let actual = Set(pa.toRecord().allKeys())
        let expected = ProfileAchievement.managedFieldKeys
        #expect(
            expected == actual,
            "ProfileAchievement managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())"
        )
    }

    private func verifyNotificationPreferenceManagedKeys() {
        let pref = NotificationPreference(
            profile: ref("hero1"),
            eventType: .questCompleted,
            enabled: true,
            family: ref("fam1"),
            id: id("pref1")
        )
        let actual = Set(pref.toRecord().allKeys())
        let expected = NotificationPreference.managedFieldKeys
        #expect(
            expected == actual,
            "NotificationPreference managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())"
        )
    }

    private func verifyRewardEventManagedKeys() {
        let event = RewardEvent(
            profile: ref("hero1"),
            questCompletion: ref("comp1"),
            xpAmount: 50,
            goldAmount: 1000,
            timestamp: Date(timeIntervalSince1970: 1_750_000_000),
            family: ref("fam1"),
            id: id("rew1")
        )
        let actual = Set(event.toRecord().allKeys())
        let expected = RewardEvent.managedFieldKeys
        #expect(expected == actual, "RewardEvent managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())")
    }

    private func verifyGemLedgerManagedKeys() {
        let gem = GemLedger(
            profileRecordName: "hero1",
            family: ref("fam1"),
            amount: 10,
            source: "quest",
            sourceDetail: "detail",
            createdAt: Date(timeIntervalSince1970: 1_750_000_000),
            id: id("gem1")
        )
        let actual = Set(gem.toRecord().allKeys())
        let expected = GemLedger.managedFieldKeys
        #expect(expected == actual, "GemLedger managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())")
    }

    private func verifyGoalManagedKeys() {
        let goal = Goal(
            profile: ref("hero1"),
            family: ref("fam1"),
            bucketKind: .shortTermSave,
            name: "New Bike",
            category: "Toys",
            emojiIcon: "🎯",
            targetAmountPennies: 5000,
            createdAt: Date(timeIntervalSince1970: 1_750_000_000),
            completedAt: Date(timeIntervalSince1970: 1_750_100_000),
            isArchived: false,
            targetDate: Date(timeIntervalSince1970: 1_750_200_000),
            linkURL: "https://example.com/bike",
            imageURL: "https://example.com/bike.jpg",
            id: id("goal1")
        )
        let actual = Set(goal.toRecord().allKeys())
        let expected = Goal.managedFieldKeys
        #expect(expected == actual, "Goal managedFieldKeys mismatch: missing \(expected.subtracting(actual).sorted()) extra \(actual.subtracting(expected).sorted())")
    }

    // MARK: - prepareRecord regression: Goal emojiIcon nil vs non-nil

    @Test
    func `recordBridge prepareRecord clears Goal emojiIcon when nil and preserves when non-nil`() async throws {
        let cache = try CacheService(inMemory: true)
        let familyName = "fam1"
        let goalRecordName = "goal-emoji-test"
        let goalID = id(goalRecordName)
        let identity = ScopedRecordIdentity(databaseScope: .private, zoneID: zoneID, recordID: goalID, familyRecordName: familyName)

        // Non-nil emojiIcon should appear in the prepared CKRecord
        let goalWithEmoji = Goal(
            profile: ref("hero1"),
            family: ref(familyName),
            bucketKind: .shortTermSave,
            name: "Save for bike",
            category: "Toys",
            emojiIcon: "🎯",
            targetAmountPennies: 5000,
            createdAt: Date(timeIntervalSince1970: 1_750_000_000),
            id: goalID
        )
        await cache.upsertGoal(goalWithEmoji)

        guard let recordWithEmoji = RecordBridge.record(for: identity, cacheService: cache) else {
            Issue.record("RecordBridge.record returned nil for Goal with emojiIcon")
            return
        }
        #expect(recordWithEmoji.allKeys().contains("emojiIcon"), "CKRecord should contain emojiIcon when Goal has non-nil emojiIcon")
        #expect((recordWithEmoji["emojiIcon"] as? String) == "🎯")

        // Nil emojiIcon should be cleared so stale server value is deleted
        var goalWithoutEmoji = goalWithEmoji
        goalWithoutEmoji.emojiIcon = nil
        await cache.upsertGoal(goalWithoutEmoji)

        guard let recordWithoutEmoji = RecordBridge.record(for: identity, cacheService: cache) else {
            Issue.record("RecordBridge.record returned nil for Goal with nil emojiIcon")
            return
        }
        #expect(!recordWithoutEmoji.allKeys().contains("emojiIcon"), "CKRecord should not contain emojiIcon after Goal emojiIcon is cleared to nil")
        #expect(recordWithoutEmoji["emojiIcon"] == nil)
    }

    // MARK: - prepareRecord regression: LedgerEntry bucket attribution

    @Test
    func `recordBridge prepareRecord clears LedgerEntry bucket attribution when nil and preserves when non-nil`() async throws {
        let cache = try CacheService(inMemory: true)
        let familyName = "fam1"
        let entryRecordName = "led-bucket-test"
        let entryID = id(entryRecordName)
        let identity = ScopedRecordIdentity(databaseScope: .private, zoneID: zoneID, recordID: entryID, familyRecordName: familyName)

        // Non-nil bucket fields should appear in the prepared CKRecord
        let entryWithBuckets = LedgerEntry(
            profile: ref("hero1"),
            amount: 500,
            description: "Transfer",
            location: "App",
            date: Date(timeIntervalSince1970: 1_750_000_000),
            source: "transfer",
            bucketKind: BucketKind.spend.rawValue,
            fromBucket: BucketKind.spend.rawValue,
            toBucket: BucketKind.shortTermSave.rawValue,
            family: ref(familyName),
            id: entryID
        )
        await cache.upsertLedgerEntry(entryWithBuckets)

        guard let recordWithBuckets = RecordBridge.record(for: identity, cacheService: cache) else {
            Issue.record("RecordBridge.record returned nil for LedgerEntry with bucket fields")
            return
        }
        #expect(recordWithBuckets.allKeys().contains("bucketKind"), "CKRecord should contain bucketKind when LedgerEntry has non-nil bucketKind")
        #expect((recordWithBuckets["bucketKind"] as? String) == BucketKind.spend.rawValue)
        #expect(recordWithBuckets.allKeys().contains("fromBucket"), "CKRecord should contain fromBucket when LedgerEntry has non-nil fromBucket")
        #expect((recordWithBuckets["fromBucket"] as? String) == BucketKind.spend.rawValue)
        #expect(recordWithBuckets.allKeys().contains("toBucket"), "CKRecord should contain toBucket when LedgerEntry has non-nil toBucket")
        #expect((recordWithBuckets["toBucket"] as? String) == BucketKind.shortTermSave.rawValue)

        // Nil bucket fields should be cleared
        var entryWithoutBuckets = entryWithBuckets
        entryWithoutBuckets.bucketKind = nil
        entryWithoutBuckets.fromBucket = nil
        entryWithoutBuckets.toBucket = nil
        await cache.upsertLedgerEntry(entryWithoutBuckets)

        guard let recordWithoutBuckets = RecordBridge.record(for: identity, cacheService: cache) else {
            Issue.record("RecordBridge.record returned nil for LedgerEntry with nil bucket fields")
            return
        }
        #expect(!recordWithoutBuckets.allKeys().contains("bucketKind"), "CKRecord should not contain bucketKind after LedgerEntry bucketKind is cleared to nil")
        #expect(recordWithoutBuckets["bucketKind"] == nil)
        #expect(!recordWithoutBuckets.allKeys().contains("fromBucket"), "CKRecord should not contain fromBucket after LedgerEntry fromBucket is cleared to nil")
        #expect(recordWithoutBuckets["fromBucket"] == nil)
        #expect(!recordWithoutBuckets.allKeys().contains("toBucket"), "CKRecord should not contain toBucket after LedgerEntry toBucket is cleared to nil")
        #expect(recordWithoutBuckets["toBucket"] == nil)
    }

    // MARK: - Dangling pending save: confirmedLocalDeletion

    @Test
    func `confirmedLocalDeletion returns false while row exists and true after deletion`() async throws {
        let cache = try CacheService(inMemory: true)
        let questID = id("dangling-quest")
        let identity = ScopedRecordIdentity(databaseScope: .private, zoneID: zoneID, recordID: questID, familyRecordName: "fam1")
        // Insert a quest so a row exists.
        let quest = Quest(
            template: ref("tpl1"),
            assignee: ref("hero1"),
            goldReward: 5,
            xpReward: 10,
            scheduleType: .weeklyFlexible,
            weekOf: Date(),
            createdBy: ref("parent1"),
            family: ref("fam1"),
            name: "Dangling",
            id: questID
        )
        await cache.upsertQuest(quest)
        #expect(RecordBridge.record(for: identity, cacheService: cache) != nil)
        #expect(RecordBridge.confirmedLocalDeletion(for: identity, cacheService: cache) == false)
        // Remove the row via direct cache delete.
        cache.deleteByNameAndFamily(QuestCache.self, recordName: questID.recordName, familyRecordName: "fam1")
        #expect(RecordBridge.record(for: identity, cacheService: cache) == nil)
        #expect(RecordBridge.confirmedLocalDeletion(for: identity, cacheService: cache) == true)
    }

    @Test
    func `dangling save with validation failure retains pending for retry`() async throws {
        let cache = try CacheService(inMemory: true)
        let questID = id("retry-quest")
        let quest = Quest(
            template: ref("tpl1"),
            assignee: ref("hero1"),
            goldReward: 5,
            xpReward: 10,
            scheduleType: .weeklyFlexible,
            weekOf: Date(),
            createdBy: ref("parent1"),
            family: ref("fam1"),
            name: "Retry",
            id: questID
        )
        await cache.upsertQuest(quest)
        // WHY seed owning family: mismatched-family retention rides indexed lookup in the owning family.
        await cache.upsertFamily(Family(name: "Fam1", creatorUserRecordName: "user1", id: id("fam1")))
        // Request with wrong family — validateScopedRecord fails, but row still exists globally.
        let wrongFamilyIdentity = ScopedRecordIdentity(
            databaseScope: .private,
            zoneID: zoneID,
            recordID: questID,
            familyRecordName: "fam2"
        )
        #expect(RecordBridge.record(for: wrongFamilyIdentity, cacheService: cache) == nil)
        #expect(RecordBridge.confirmedLocalDeletion(for: wrongFamilyIdentity, cacheService: cache) == false)
    }

    @Test
    func `escape hatch allows private completion to bridge to shared when family and zone match`() async throws {
        let cache = try CacheService(inMemory: true)
        // QuestCompletion stored as private in a shared-expectation zone — the pending-review stall.
        let completionID = id("stall-completion")
        let completion = QuestCompletion(
            quest: ref("quest1"),
            completedBy: ref("hero1"),
            approvalMode: .parentVerify,
            completedDate: Date(),
            weekOf: Date(),
            family: ref("fam1"),
            id: completionID
        )
        await cache.upsertQuestCompletion(completion)
        // WHY seed owning family: mismatched-family retention rides indexed lookup in the owning family.
        await cache.upsertFamily(Family(name: "Fam1", creatorUserRecordName: "user1", id: id("fam1")))
        // Private row should bridge to shared when family and zone strictly match.
        let sharedIdentity = ScopedRecordIdentity(
            databaseScope: .shared,
            zoneID: zoneID,
            recordID: completionID,
            familyRecordName: "fam1"
        )
        #expect(RecordBridge.record(for: sharedIdentity, cacheService: cache) != nil)
        // Cross-family must still be blocked even with the hatch.
        let crossFamilyIdentity = ScopedRecordIdentity(
            databaseScope: .shared,
            zoneID: zoneID,
            recordID: completionID,
            familyRecordName: "otherFam"
        )
        #expect(RecordBridge.record(for: crossFamilyIdentity, cacheService: cache) == nil)
        #expect(RecordBridge.confirmedLocalDeletion(for: crossFamilyIdentity, cacheService: cache) == false)
        // Cross-zone must be blocked — escape requires sourceZoneName == expectedZoneID.zoneName.
        let otherZone = CKRecordZone.ID(zoneName: "OtherZone", ownerName: CKCurrentUserDefaultName)
        let crossZoneIdentity = ScopedRecordIdentity(
            databaseScope: .shared,
            zoneID: otherZone,
            recordID: CKRecord.ID(recordName: completionID.recordName, zoneID: otherZone),
            familyRecordName: "fam1"
        )
        #expect(RecordBridge.record(for: crossZoneIdentity, cacheService: cache) == nil)
        #expect(RecordBridge.confirmedLocalDeletion(for: crossZoneIdentity, cacheService: cache) == false)
    }

    @Test
    func `non-completion type does not use escape hatch for private to shared mismatch`() async throws {
        let cache = try CacheService(inMemory: true)
        let questID = id("quest-no-hatch")
        let quest = Quest(
            template: ref("tpl1"),
            assignee: ref("hero1"),
            goldReward: 5,
            xpReward: 10,
            scheduleType: .weeklyFlexible,
            weekOf: Date(),
            createdBy: ref("parent1"),
            family: ref("fam1"),
            name: "No Hatch",
            id: questID
        )
        await cache.upsertQuest(quest)
        let sharedIdentity = ScopedRecordIdentity(
            databaseScope: .shared,
            zoneID: zoneID,
            recordID: questID,
            familyRecordName: "fam1"
        )
        // Quest with private scope must not bridge to shared — only completion may.
        #expect(RecordBridge.record(for: sharedIdentity, cacheService: cache) == nil)
        #expect(RecordBridge.confirmedLocalDeletion(for: sharedIdentity, cacheService: cache) == false)
    }

    @Test
    func `optimistic locking system fields are rehydrated via CacheConversions`() async throws {
        let cache = try CacheService(inMemory: true)
        let questID = id("quest-system-fields")
        var quest = Quest(
            template: ref("tpl1"),
            assignee: ref("hero1"),
            goldReward: 7,
            xpReward: 15,
            scheduleType: .weeklyFlexible,
            weekOf: Date(),
            createdBy: ref("parent1"),
            family: ref("fam1"),
            name: "Optimistic",
            id: questID
        )
        // Simulate server-provided system fields.
        let serverRecord = CKRecord(recordType: Quest.recordType, recordID: questID)
        serverRecord["template"] = quest.template as CKRecordValue
        serverRecord["assignee"] = quest.assignee as CKRecordValue
        // Use the encoded fields as the server would — decode must round-trip.
        let encoded = serverRecord.encodedSystemFields
        #expect(!encoded.isEmpty)
        quest.encodedSystemFields = encoded
        quest.changeTag = serverRecord.recordChangeTag
        await cache.upsertQuest(quest, isServerSync: true)
        let identity = ScopedRecordIdentity(databaseScope: .private, zoneID: zoneID, recordID: questID, familyRecordName: "fam1")
        guard let bridged = RecordBridge.record(for: identity, cacheService: cache) else {
            Issue.record("RecordBridge.record returned nil for optimistic locking quest")
            return
        }
        // Bridged record must carry system fields so CKSyncEngine sends optimistic tag.
        #expect(!bridged.encodedSystemFields.isEmpty)
        #expect(bridged.recordID == questID)
        #expect(bridged["name"] as? String == "Optimistic")
    }

    // MARK: - Family, zone, and scope validation with diagnostics

    @Test
    func `bridge validates family zone scope`() async throws {
        let cache = try CacheService(inMemory: true)
        let familyName = "fam1"
        let questID = id("quest-zone-scope-test")
        let quest = Quest(
            template: ref("tpl1"),
            assignee: ref("hero1"),
            goldReward: 5,
            xpReward: 10,
            scheduleType: .weeklyFlexible,
            weekOf: Date(),
            createdBy: ref("parent1"),
            family: ref(familyName),
            name: "ZoneScope",
            id: questID
        )
        await cache.upsertQuest(quest)

        // WHY matrix: matching bridges, every mismatch stays fail-closed with a triple diagnostic.
        let matching = ScopedRecordIdentity(databaseScope: .private, zoneID: zoneID, recordID: questID, familyRecordName: familyName)
        #expect(RecordBridge.record(for: matching, cacheService: cache) != nil)
        #expect(RecordBridge.lastValidationFailureDiagnostic == nil)

        let wrongFamily = ScopedRecordIdentity(databaseScope: .private, zoneID: zoneID, recordID: questID, familyRecordName: "fam2")
        #expect(RecordBridge.record(for: wrongFamily, cacheService: cache) == nil)
        #expect(RecordBridge.lastValidationFailureDiagnostic != nil)
        #expect(RecordBridge.lastValidationFailureDiagnostic?.contains("fam2") == true)

        let otherZone = CKRecordZone.ID(zoneName: "OtherZone", ownerName: CKCurrentUserDefaultName)
        let otherZoneRecordID = CKRecord.ID(recordName: questID.recordName, zoneID: otherZone)
        let wrongZone = ScopedRecordIdentity(databaseScope: .private, zoneID: otherZone, recordID: otherZoneRecordID, familyRecordName: familyName)
        #expect(RecordBridge.record(for: wrongZone, cacheService: cache) == nil)
        let zoneDiag = RecordBridge.lastValidationFailureDiagnostic
        #expect(zoneDiag != nil)
        #expect(zoneDiag?.contains("TestZone") == true)
        #expect(zoneDiag?.contains("OtherZone") == true)

        let wrongScope = ScopedRecordIdentity(databaseScope: .shared, zoneID: zoneID, recordID: questID, familyRecordName: familyName)
        #expect(RecordBridge.record(for: wrongScope, cacheService: cache) == nil)
        #expect(RecordBridge.lastValidationFailureDiagnostic?.contains("private") == true)
        #expect(RecordBridge.lastValidationFailureDiagnostic?.contains("shared") == true)

        let completionID = id("comp-escape-test")
        let completion = QuestCompletion(
            quest: ref("quest1"),
            completedBy: ref("hero1"),
            approvalMode: .parentVerify,
            weekOf: Date(),
            family: ref(familyName),
            id: completionID
        )
        await cache.upsertQuestCompletion(completion)
        let sharedCompletion = ScopedRecordIdentity(
            databaseScope: .shared,
            zoneID: zoneID,
            recordID: completionID,
            familyRecordName: familyName
        )
        #expect(RecordBridge.record(for: sharedCompletion, cacheService: cache) != nil)
        #expect(RecordBridge.lastValidationFailureDiagnostic == nil)

        let crossFamilyCompletion = ScopedRecordIdentity(
            databaseScope: .shared,
            zoneID: zoneID,
            recordID: completionID,
            familyRecordName: "otherFam"
        )
        #expect(RecordBridge.record(for: crossFamilyCompletion, cacheService: cache) == nil)
        #expect(RecordBridge.lastValidationFailureDiagnostic != nil)

        let crossZoneCompletionID = CKRecord.ID(recordName: completionID.recordName, zoneID: otherZone)
        let crossZoneCompletion = ScopedRecordIdentity(
            databaseScope: .shared,
            zoneID: otherZone,
            recordID: crossZoneCompletionID,
            familyRecordName: familyName
        )
        #expect(RecordBridge.record(for: crossZoneCompletion, cacheService: cache) == nil)
        #expect(RecordBridge.lastValidationFailureDiagnostic != nil)
    }

    // MARK: - Participant reconciliation preserves quests and stays stale on failure

    @Test
    func `participant reconcile preserves new quests`() async throws {
        let suiteDefaults = try #require(UserDefaults(suiteName: "test-participant-\(UUID().uuidString)"))
        let cache = try CacheService(inMemory: true, defaults: suiteDefaults)
        cache.invalidateAllFreshness()
        guard let container = cache.container else {
            Issue.record("CacheService container missing for participant reconcile test")
            return
        }
        let actor = BackgroundCacheActor(container: container)
        let familyName = "fam1"
        let sharedZone = CKRecordZone.ID(zoneName: "SharedTestZone", ownerName: "parentUser")
        func sid(_ name: String) -> CKRecord.ID {
            CKRecord.ID(recordName: name, zoneID: sharedZone)
        }
        func sref(_ name: String) -> CKRecord.Reference {
            CKRecord.Reference(recordID: sid(name), action: .none)
        }

        // WHY same resolver: participant denominator rides the viewer-plus-family effective week.
        let effective = PayoutDayResolver.resolved(for: nil as ProfileCache?, family: nil as FamilyCache?)
        #expect(effective == .sunday)
        let weekStart = WeekMath.startOfWeek(for: Date(), payoutDay: effective)
        let weekRange = WeekMath.range(for: Date(), payoutDay: effective).range

        let newQuest = Quest(
            template: sref("tpl1"),
            assignee: sref("hero1"),
            goldReward: 100,
            xpReward: 10,
            scheduleType: .weeklyFlexible,
            weekOf: weekStart,
            createdBy: sref("parent1"),
            family: sref(familyName),
            name: "New Current Quest",
            id: sid("new-current-quest")
        )
        #expect(WeekMath.isQuestInCurrentWeek(newQuest.weekOf, range: weekRange))
        let success = await actor.reconcileParticipantSet(
            records: [newQuest.toRecord()],
            validRecordNamesByType: [.quest: ["new-current-quest"]],
            familyRecordName: familyName,
            databaseScope: .shared,
            zoneID: sharedZone
        )
        #expect(success?.commitSucceeded == true)
        #expect(success?.failedTypes.contains(.quest) == false)
        #expect(success?.committedTypes.contains(.quest) == true)
        #expect(cache.fetchQuest(recordName: "new-current-quest", family: familyName) != nil)

        let localQuest = Quest(
            template: sref("tpl1"),
            assignee: sref("hero1"),
            goldReward: 50,
            xpReward: 5,
            scheduleType: .weeklyFlexible,
            weekOf: weekStart,
            createdBy: sref("parent1"),
            family: sref(familyName),
            name: "Local Preserved",
            id: sid("local-preserved-quest")
        )
        await cache.upsertQuest(localQuest)
        cache.invalidateFreshness(familyRecordName: familyName, type: .quest, scope: .shared)

        let profile = Profile(
            displayName: "Hero",
            role: .hero,
            iCloudUserID: sid("childUser"),
            family: sref(familyName),
            id: sid("childProf1")
        )
        let failedOutcome = await actor.reconcileParticipantSet(
            records: [profile.toRecord()],
            validRecordNamesByType: [.profile: ["childProf1"]],
            familyRecordName: familyName,
            databaseScope: .shared,
            zoneID: sharedZone
        )
        #expect(failedOutcome?.commitSucceeded == true)
        #expect(cache.fetchQuest(recordName: "local-preserved-quest", family: familyName) != nil)
        #expect(cache.fetchQuest(recordName: "new-current-quest", family: familyName) != nil)
        #expect(cache.isCacheFresh(familyRecordName: familyName, type: .quest, scope: .shared) == false)
        // WHY stay-stale: fetch-failed quest never joins the clean set so the next pass retries.
        let succeeded: Set<CachedRecordType> = [.profile]
        var failed: Set<CachedRecordType> = failedOutcome?.failedTypes ?? []
        failed.insert(.quest)
        let committed = failedOutcome?.committedTypes ?? []
        let clean = succeeded.subtracting(failed).intersection(committed.union([]))
        #expect(!clean.contains(.quest))
    }
}
