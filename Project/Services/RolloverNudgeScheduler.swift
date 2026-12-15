//
//  RolloverNudgeScheduler.swift
//  LootList
//
//  Created by Ben Mackin on 9/26/26.
//

import Foundation
import os
import UserNotifications

/// WHY seam: tests drive the production schedule path with a deterministic center.
protocol ChoreReminderCenter: Sendable {
    func authorizationStatus() async -> UNAuthorizationStatus
    func removePendingRequests(withIdentifiers identifiers: [String])
    func add(_ request: UNNotificationRequest) async throws
}

/// WHY live: production forwards to the shared center so defaults preserve behavior.
struct LiveChoreReminderCenter: ChoreReminderCenter, Sendable {
    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func removePendingRequests(withIdentifiers identifiers: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await UNUserNotificationCenter.current().add(request)
    }
}

/// WHY single pending nudge: one payout-anchored reminder avoids badge stacking across foreground passes.
nonisolated enum RolloverNudgeScheduler {
    private static let logger = Logger(category: "RolloverNudgeScheduler")
    static let identifier = "com.volcrypt.lootlist.rollovernudge"
    static let choreDueIdentifier = "com.volcrypt.lootlist.choredue"
    private static let title = "New week is ready — open Loot List."
    private static let body = "Payouts plus quests rolled over. Open the app to settle the new week."
    // WHY shared copy: NotificationService reuses these so the two nudge paths cannot drift.
    static let choreDueTitle = "Chores due soon — check today's list."
    static let choreDueBody = "Some chores are due soon. Open Loot List to stay on track."

    /// WHY parent device: payout settlement is parent-owned, so the weekly nudge never fires on hero devices.
    static func scheduleWeeklyRolloverNudge(
        payoutDay: PayoutDay,
        now: Date,
        center: any ChoreReminderCenter = LiveChoreReminderCenter()
    ) async {
        // WHY no prompt: the nudge rides existing permission so foreground sync never interrupts.
        let authorizationStatus = await center.authorizationStatus()
        guard authorizationStatus == .authorized else { return }

        // WHY current calendar: fire components must match the device wall clock, not the UTC week math.
        let fireDate = WeekMath.scheduledRolloverDate(for: now, payoutDay: payoutDay)
        var calendar = Calendar.current
        calendar.timeZone = .current
        var components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: fireDate
        )
        components.timeZone = .current

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = NotificationEventType.rolloverNudge.rawValue
        content.userInfo = ["eventType": NotificationEventType.rolloverNudge.rawValue]

        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        // WHY remove-before-add: rescheduling each foreground keeps exactly one pending request.
        center.removePendingRequests(withIdentifiers: [identifier, choreDueIdentifier])
        do {
            try await center.add(request)
        } catch {
            // WHY silent skip: a throttled center must not fail the foreground sync.
            logger.warning("Failed to schedule rollover nudge: \(error.localizedDescription)")
        }
    }

    /// WHY both identifiers: role changes must not leave the other role's nudge behind.
    static func cancelRolloverNudge(center: any ChoreReminderCenter = LiveChoreReminderCenter()) {
        center.removePendingRequests(withIdentifiers: [identifier, choreDueIdentifier])
    }

    /// WHY hero device: daily chores belong to heroes, so the daily reminder never fires on parent devices.
    static func scheduleDailyChoreReminder(
        hour: Int = 17,
        minute: Int = 0,
        center: any ChoreReminderCenter = LiveChoreReminderCenter(),
        defaults: UserDefaults = .standard,
        refreshWidget: WidgetSnapshot? = nil
    ) async {
        // WHY no prompt: the reminder rides existing permission so foreground sync never interrupts.
        let authorizationStatus = await center.authorizationStatus()
        guard authorizationStatus == .authorized else { return }
        // WHY preference gate: a disabled daily toggle must not leave a stale request behind.
        guard defaults.object(forKey: NotificationEventType.choreDueReminder.userDefaultsKey) as? Bool ?? true else {
            center.removePendingRequests(withIdentifiers: [identifier, choreDueIdentifier])
            return
        }

        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        components.timeZone = .current

        let content = UNMutableNotificationContent()
        content.title = choreDueTitle
        content.body = choreDueBody
        content.sound = .default
        content.categoryIdentifier = NotificationEventType.choreDueReminder.rawValue
        content.userInfo = ["eventType": NotificationEventType.choreDueReminder.rawValue]

        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: choreDueIdentifier, content: content, trigger: trigger)

        // WHY remove-before-add: rescheduling each foreground keeps exactly one pending request.
        center.removePendingRequests(withIdentifiers: [identifier, choreDueIdentifier])
        do {
            try await center.add(request)
        } catch {
            // WHY silent skip: a throttled center must not fail the foreground sync.
            logger.warning("Failed to schedule chore due reminder: \(error.localizedDescription)")
        }

        // WHY explicit refresh: the hub owns widget content, so the scheduler only writes when given a snapshot.
        if let refreshWidget {
            WidgetDataBridge.saveSnapshot(refreshWidget)
        }
    }
}
