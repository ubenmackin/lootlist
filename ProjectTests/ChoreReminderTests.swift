//
//  ChoreReminderTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/13/26.
//

import Foundation
@testable import LootList
import Synchronization
import UserNotifications
import XCTest

final class TestChoreCenter: ChoreReminderCenter, Sendable {
    let authorization: UNAuthorizationStatus
    private let store: Mutex<[String: StoredChoreRequest]>

    /// WHY snapshot: UNNotificationRequest is non-Sendable so the Mutex holds Sendable fields and rebuilds.
    private struct StoredChoreRequest: Sendable {
        let identifier: String
        let title: String
        let body: String
        let categoryIdentifier: String
        let eventType: String?
        let triggerComponents: DateComponents?
        let triggerRepeats: Bool
        let isCalendar: Bool
    }

    init(authorization: UNAuthorizationStatus, seeded: [UNNotificationRequest] = []) {
        self.authorization = authorization
        self.store = Mutex<[String: StoredChoreRequest]>([:])
        let converted = seeded.map { Self.makeStored(from: $0) }
        store.withLock { pending in
            for stored in converted {
                pending[stored.identifier] = stored
            }
        }
    }

    private static func makeStored(from request: UNNotificationRequest) -> StoredChoreRequest {
        let content = request.content
        let eventType = content.userInfo["eventType"] as? String
        if let calendar = request.trigger as? UNCalendarNotificationTrigger {
            return StoredChoreRequest(
                identifier: request.identifier,
                title: content.title,
                body: content.body,
                categoryIdentifier: content.categoryIdentifier,
                eventType: eventType,
                triggerComponents: calendar.dateComponents,
                triggerRepeats: calendar.repeats,
                isCalendar: true
            )
        } else {
            return StoredChoreRequest(
                identifier: request.identifier,
                title: content.title,
                body: content.body,
                categoryIdentifier: content.categoryIdentifier,
                eventType: eventType,
                triggerComponents: nil,
                triggerRepeats: false,
                isCalendar: false
            )
        }
    }

    private static func makeRequest(from stored: StoredChoreRequest) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = stored.title
        content.body = stored.body
        content.categoryIdentifier = stored.categoryIdentifier
        if let eventType = stored.eventType {
            content.userInfo = ["eventType": eventType]
        }
        let trigger: UNNotificationTrigger? = if stored.isCalendar {
            UNCalendarNotificationTrigger(
                dateMatching: stored.triggerComponents ?? DateComponents(),
                repeats: stored.triggerRepeats
            )
        } else {
            nil
        }
        return UNNotificationRequest(identifier: stored.identifier, content: content, trigger: trigger)
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        authorization
    }

    func removePendingRequests(withIdentifiers identifiers: [String]) {
        store.withLock { pending in
            for identifier in identifiers {
                pending.removeValue(forKey: identifier)
            }
        }
    }

    func add(_ request: UNNotificationRequest) async throws {
        let stored = Self.makeStored(from: request)
        store.withLock { pending in
            pending.removeValue(forKey: stored.identifier)
            pending[stored.identifier] = stored
        }
    }

    var count: Int {
        store.withLock { $0.count }
    }

    var isEmpty: Bool {
        store.withLock { $0.isEmpty }
    }

    func request(for identifier: String) -> UNNotificationRequest? {
        let stored = store.withLock { $0[identifier] }
        guard let stored else {
            return nil
        }
        return Self.makeRequest(from: stored)
    }
}

@MainActor
final class ChoreReminderTests: XCTestCase {
    private func makeRequest(identifier: String, repeats: Bool = false) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "seed"
        content.body = "seed"
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: 9, minute: 0),
            repeats: repeats
        )
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    func testChoreDueReminderScheduled() async {
        XCTAssertEqual(RolloverNudgeScheduler.choreDueIdentifier, "com.volcrypt.lootlist.choredue")
        XCTAssertEqual(
            NotificationEventType.choreDueReminder.userDefaultsKey,
            "choreDueReminderNotificationsEnabled"
        )

        // WHY remove-before-add: production rescheduling keeps exactly one pending request.
        let defaults = UserDefaults.ephemeral()
        defaults.set(true, forKey: NotificationEventType.choreDueReminder.userDefaultsKey)
        let center = TestChoreCenter(authorization: .authorized)
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(center: center, defaults: defaults)
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(center: center, defaults: defaults)
        XCTAssertEqual(center.count, 1)
        let scheduled = center.request(for: RolloverNudgeScheduler.choreDueIdentifier)
        XCTAssertNotNil(scheduled)
        XCTAssertEqual(scheduled?.identifier, RolloverNudgeScheduler.choreDueIdentifier)
        XCTAssertEqual(scheduled?.content.categoryIdentifier, NotificationEventType.choreDueReminder.rawValue)
        XCTAssertEqual(scheduled?.content.userInfo["eventType"] as? String, NotificationEventType.choreDueReminder.rawValue)
        XCTAssertTrue(scheduled?.trigger is UNCalendarNotificationTrigger)
        XCTAssertEqual((scheduled?.trigger as? UNCalendarNotificationTrigger)?.repeats, true)

        // WHY preference gate: a disabled toggle removes stale instead of scheduling.
        defaults.set(false, forKey: NotificationEventType.choreDueReminder.userDefaultsKey)
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(center: center, defaults: defaults)
        XCTAssertTrue(center.isEmpty)

        // Enabled plus authorized reschedules exactly one request.
        defaults.set(true, forKey: NotificationEventType.choreDueReminder.userDefaultsKey)
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(center: center, defaults: defaults)
        XCTAssertEqual(center.count, 1)

        // WHY denied no-op: without permission the scheduler leaves stale untouched.
        let deniedCenter = TestChoreCenter(
            authorization: .denied,
            seeded: [makeRequest(identifier: RolloverNudgeScheduler.choreDueIdentifier)]
        )
        XCTAssertEqual(deniedCenter.count, 1)
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(center: deniedCenter, defaults: defaults)
        XCTAssertEqual(deniedCenter.count, 1)

        // Denied on an empty center schedules nothing.
        let emptyDenied = TestChoreCenter(authorization: .denied)
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(center: emptyDenied, defaults: defaults)
        XCTAssertTrue(emptyDenied.isEmpty)

        // WHY sync cancel: role changes clear both the weekly and daily nudges.
        let cancelCenter = TestChoreCenter(
            authorization: .authorized,
            seeded: [
                makeRequest(identifier: RolloverNudgeScheduler.identifier),
                makeRequest(identifier: RolloverNudgeScheduler.choreDueIdentifier)
            ]
        )
        XCTAssertEqual(cancelCenter.count, 2)
        RolloverNudgeScheduler.cancelRolloverNudge(center: cancelCenter)
        XCTAssertTrue(cancelCenter.isEmpty)
    }

    func testDailyReminderDeviceRouting() async {
        // WHY daily chores belong to heroes, so the daily reminder never fires on parent devices.
        XCTAssertFalse(NotificationEventType.choreDueReminder.isRelevantForParent)
        XCTAssertTrue(NotificationEventType.choreDueReminder.isRelevantForHero)
        XCTAssertFalse(NotificationEventType.choreDueReminder.defaultEnabledForParent)
        XCTAssertTrue(NotificationEventType.choreDueReminder.defaultEnabledForHero)
        XCTAssertTrue(NotificationEventType.rolloverNudge.isRelevantForParent)
        XCTAssertFalse(NotificationEventType.rolloverNudge.isRelevantForHero)
        XCTAssertTrue(NotificationEventType.rolloverNudge.defaultEnabledForParent)
        XCTAssertFalse(NotificationEventType.rolloverNudge.defaultEnabledForHero)

        // WHY parent weekly-only: scheduling weekly clears a stale daily on parent-hero flip.
        let parentCenter = TestChoreCenter(
            authorization: .authorized,
            seeded: [makeRequest(identifier: RolloverNudgeScheduler.choreDueIdentifier)]
        )
        await RolloverNudgeScheduler.scheduleWeeklyRolloverNudge(
            payoutDay: .sunday,
            now: Date(),
            center: parentCenter
        )
        XCTAssertNotNil(parentCenter.request(for: RolloverNudgeScheduler.identifier))
        XCTAssertNil(parentCenter.request(for: RolloverNudgeScheduler.choreDueIdentifier))
        XCTAssertEqual(parentCenter.count, 1)

        // WHY hero daily-only: scheduling daily clears a stale weekly on parent-hero flip.
        let heroDefaults = UserDefaults.ephemeral()
        heroDefaults.set(true, forKey: NotificationEventType.choreDueReminder.userDefaultsKey)
        let heroCenter = TestChoreCenter(
            authorization: .authorized,
            seeded: [makeRequest(identifier: RolloverNudgeScheduler.identifier)]
        )
        await RolloverNudgeScheduler.scheduleDailyChoreReminder(center: heroCenter, defaults: heroDefaults)
        XCTAssertNotNil(heroCenter.request(for: RolloverNudgeScheduler.choreDueIdentifier))
        XCTAssertNil(heroCenter.request(for: RolloverNudgeScheduler.identifier))
        XCTAssertEqual(heroCenter.count, 1)

        // WHY sync cancel: role changes clear both the weekly and daily nudges.
        let cancelBothCenter = TestChoreCenter(
            authorization: .authorized,
            seeded: [
                makeRequest(identifier: RolloverNudgeScheduler.identifier),
                makeRequest(identifier: RolloverNudgeScheduler.choreDueIdentifier)
            ]
        )
        XCTAssertEqual(cancelBothCenter.count, 2)
        RolloverNudgeScheduler.cancelRolloverNudge(center: cancelBothCenter)
        XCTAssertTrue(cancelBothCenter.isEmpty)
    }
}
