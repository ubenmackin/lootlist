//
//  WidgetBridgeTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import Foundation
@testable import LootList
import Testing
import UserNotifications

@MainActor
struct WidgetBridgeTests {
    @Test
    func `widget fresh after nudge`() async throws {
        #expect(WidgetDataBridge.appGroupID == "group.com.volcrypt.lootlist")
        #expect(NotificationEventType.choreDueReminder.isRelevantForHero)
        #expect(!NotificationEventType.choreDueReminder.isRelevantForParent)

        let mapped = WidgetDataBridge.snapshotForHero(todayCompleted: 3, todayTotal: 5, streak: 7, goal: "Bike")
        #expect(mapped.todayCompletedQuests == 3)
        #expect(mapped.todayTotalQuests == 5)
        #expect(mapped.dailyQuestStreak == 7)
        #expect(mapped.activeGoalName == "Bike")

        let ungoal = WidgetDataBridge.snapshotForHero(todayCompleted: 1, todayTotal: 2, streak: 0)
        #expect(ungoal.activeGoalName == nil)

        var first = WidgetDataBridge.snapshotForHero(
            todayCompleted: 11,
            todayTotal: 13,
            streak: 17,
            goal: "BridgeNudgeGoal-008"
        )
        first.lastUpdated = Date(timeIntervalSince1970: 1_700_000_000)
        WidgetDataBridge.saveSnapshot(first)
        let loadedFirst = WidgetDataBridge.loadSnapshot()
        #expect(loadedFirst.todayCompletedQuests == 11)
        #expect(loadedFirst.todayTotalQuests == 13)
        #expect(loadedFirst.dailyQuestStreak == 17)
        #expect(loadedFirst.activeGoalName == "BridgeNudgeGoal-008")

        // WHY timestamp probe: identical content must skip re-encode, leaving the stored date untouched.
        var duplicate = first
        duplicate.lastUpdated = Date(timeIntervalSince1970: 1_700_003_600)
        #expect(duplicate.hasSameContent(as: first))
        WidgetDataBridge.saveSnapshot(duplicate)
        let afterDuplicate = WidgetDataBridge.loadSnapshot()
        #expect(afterDuplicate.lastUpdated == first.lastUpdated)
        #expect(afterDuplicate.hasSameContent(as: first))

        var fresh = WidgetDataBridge.snapshotForHero(
            todayCompleted: 12,
            todayTotal: 13,
            streak: 17,
            goal: "BridgeNudgeGoal-008"
        )
        fresh.lastUpdated = Date(timeIntervalSince1970: 1_700_007_200)
        WidgetDataBridge.saveSnapshot(fresh)
        let loadedFresh = WidgetDataBridge.loadSnapshot()
        #expect(loadedFresh.todayCompletedQuests == 12)
        #expect(loadedFresh.lastUpdated == fresh.lastUpdated)

        let defaults = UserDefaults.ephemeral()
        let zoneID = ExhaustiveCacheFixtures.sharedZoneID
        let cloudKit = MockCloudKitService()
        cloudKit.activeFamilyZoneID = zoneID
        let cache = try CacheService(inMemory: true, defaults: defaults)
        let app = AppState(defaults: defaults)
        let hero = ExhaustiveCacheFixtures.sharedHero(zoneID: zoneID)
        let family = ExhaustiveCacheFixtures.sharedFamily(zoneID: zoneID)
        app.currentProfile = hero
        app.family = family
        let service = NotificationService(cloudKit: cloudKit, appState: app, cacheService: cache, defaults: defaults)

        try await service.sendDailyChoreNudge(to: hero, todayCompleted: 2, todayTotal: 6, streak: 3, goal: "NudgeRefresh")
        let afterNudge = WidgetDataBridge.loadSnapshot()
        #expect(afterNudge.todayCompletedQuests == 2)
        #expect(afterNudge.todayTotalQuests == 6)
        #expect(afterNudge.dailyQuestStreak == 3)
        #expect(afterNudge.activeGoalName == "NudgeRefresh")

        let schedulerDefaults = UserDefaults.ephemeral()
        schedulerDefaults.set(true, forKey: NotificationEventType.choreDueReminder.userDefaultsKey)
        let reminderCenter = TestChoreCenter(authorization: .authorized)
        var seeded = WidgetDataBridge.snapshotForHero(
            todayCompleted: 11,
            todayTotal: 13,
            streak: 17,
            goal: "BridgeNudgeGoal-008"
        )
        seeded.lastUpdated = Date(timeIntervalSince1970: 1_700_010_000)
        WidgetDataBridge.saveSnapshot(seeded)
        let beforeScheduler = WidgetDataBridge.loadSnapshot()
        #expect(beforeScheduler.todayCompletedQuests == 11)
        // WHY production path: the no-arg scheduler must schedule without touching the widget.
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(
            center: reminderCenter,
            defaults: schedulerDefaults
        )
        let scheduled = reminderCenter.request(for: RolloverNudgeScheduler.choreDueIdentifier)
        #expect(reminderCenter.count == 1)
        #expect(scheduled?.content.title == RolloverNudgeScheduler.choreDueTitle)
        #expect(scheduled?.content.body == RolloverNudgeScheduler.choreDueBody)
        let afterNoArgScheduler = WidgetDataBridge.loadSnapshot()
        #expect(afterNoArgScheduler.hasSameContent(as: beforeScheduler))
        #expect(afterNoArgScheduler.todayCompletedQuests == 11)
        #expect(afterNoArgScheduler.todayTotalQuests == 13)
        #expect(afterNoArgScheduler.dailyQuestStreak == 17)
        #expect(afterNoArgScheduler.activeGoalName == "BridgeNudgeGoal-008")
        #expect(afterNoArgScheduler.lastUpdated == beforeScheduler.lastUpdated)

        var explicit = WidgetDataBridge.snapshotForHero(
            todayCompleted: 4,
            todayTotal: 9,
            streak: 6,
            goal: "SchedulerNudge"
        )
        explicit.lastUpdated = Date(timeIntervalSince1970: 1_700_020_000)
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(
            center: reminderCenter,
            defaults: schedulerDefaults,
            refreshWidget: explicit
        )
        let afterSchedulerNudge = WidgetDataBridge.loadSnapshot()
        #expect(afterSchedulerNudge.todayCompletedQuests == 4)
        #expect(afterSchedulerNudge.todayTotalQuests == 9)
        #expect(afterSchedulerNudge.dailyQuestStreak == 6)
        #expect(afterSchedulerNudge.activeGoalName == "SchedulerNudge")
        #expect(afterSchedulerNudge.lastUpdated == explicit.lastUpdated)

        // WHY timestamp probe: identical explicit content must skip re-encode.
        var duplicateExplicit = explicit
        duplicateExplicit.lastUpdated = Date(timeIntervalSince1970: 1_700_030_000)
        #expect(duplicateExplicit.hasSameContent(as: explicit))
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(
            center: reminderCenter,
            defaults: schedulerDefaults,
            refreshWidget: duplicateExplicit
        )
        let afterDuplicateExplicit = WidgetDataBridge.loadSnapshot()
        #expect(afterDuplicateExplicit.hasSameContent(as: explicit))
        #expect(afterDuplicateExplicit.lastUpdated == explicit.lastUpdated)
    }
}
