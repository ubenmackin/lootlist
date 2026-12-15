//
//  AppLifecycleCoordinator+RolloverNudge.swift
//  LootList
//
//  Created by Ben Mackin on 9/26/26.
//

import Foundation

@MainActor
extension AppLifecycleCoordinator {
    /// WHY split by role: parents own payout settlement so only parents keep the weekly nudge; heroes own daily chores so only heroes keep the daily reminder.
    func scheduleRolloverNudgeIfParent(now: Date = Date()) async {
        guard let appState,
              let profile = appState.currentProfile,
              let family = appState.family
        else {
            cancelRolloverNudge()
            return
        }
        // WHY clear stale: parent-hero flips must not leave the other role's request behind.
        cancelRolloverNudge()
        if profile.role.isParent {
            await RolloverNudgeScheduler.scheduleWeeklyRolloverNudge(payoutDay: family.payoutDay, now: now)
        } else {
            await RolloverNudgeScheduler.scheduleDailyChoreReminder()
        }
    }

    /// WHY sync cancel: role changes and session clears must not leave stale parent nudges behind.
    func cancelRolloverNudge() {
        RolloverNudgeScheduler.cancelRolloverNudge()
    }
}
