//
//  NotificationEventType.swift
//  LootList
//
//  Created by Ben Mackin on 7/21/26.
//

import Foundation

enum NotificationCategory: String, CaseIterable, Sendable {
    case quests = "Quests"
    case rewards = "Rewards & Progress"
    case treasury = "Treasury"

    var icon: String {
        switch self {
        case .quests: "⚔️"
        case .rewards: "🏆"
        case .treasury: "🏛️"
        }
    }

    var footer: String {
        switch self {
        case .quests: "Alerts for quest lifecycle — assignments, reviews, and outcomes."
        case .rewards: "Celebrate milestones, achievements, and streaks."
        case .treasury: "Allowance payouts and spending activity."
        }
    }
}

enum NotificationEventType: String, Codable, CaseIterable, Sendable {
    case questAssigned
    case questCompleted
    case questNeedsReview
    case questRejected
    case questMissed
    case levelUp
    case goldEarned
    case spendingLogged
    case spendDailyDigest
    case trophyEarned
    case streakMilestone
    case rolloverNudge
    case choreDueReminder

    var displayName: String {
        switch self {
        case .questAssigned: "Quest Assigned"
        case .questCompleted: "Quest Completed"
        case .questNeedsReview: "Quest Needs Review"
        case .questRejected: "Quest Rejected"
        case .questMissed: "Quest Missed"
        // `levelUp`/`goldEarned` are legacy case names; their display copy
        // stays free of level/loot wording while the immersive layer is off.
        case .levelUp: "Milestone Reached"
        case .goldEarned: "Allowance Day"
        case .spendingLogged: "Spending Logged"
        case .spendDailyDigest: "Daily Spend Report"
        case .trophyEarned: "Trophy Earned"
        case .streakMilestone: "Streak Milestone"
        case .rolloverNudge: "Weekly Rollover Reminder"
        case .choreDueReminder: "Chore Due Soon"
        }
    }

    var iconSystemName: String {
        switch self {
        case .questAssigned: "scroll.fill"
        case .questCompleted: "checkmark.seal.fill"
        case .questNeedsReview: "checkmark.shield.fill"
        case .questRejected: "xmark.seal.fill"
        case .questMissed: "exclamationmark.triangle.fill"
        case .levelUp: "star.fill"
        case .goldEarned: "banknote"
        case .spendingLogged: "receipt.fill"
        case .spendDailyDigest: "sunrise.fill"
        case .trophyEarned: "trophy.fill"
        case .streakMilestone: "flame.fill"
        case .rolloverNudge: "calendar.badge.clock"
        case .choreDueReminder: "bell.fill"
        }
    }

    var category: NotificationCategory {
        switch self {
        case .questAssigned, .questCompleted, .questNeedsReview, .questRejected, .questMissed, .choreDueReminder:
            .quests
        case .levelUp, .trophyEarned, .streakMilestone:
            .rewards
        case .goldEarned, .spendingLogged, .spendDailyDigest, .rolloverNudge:
            .treasury
        }
    }

    var isRelevantForParent: Bool {
        switch self {
        case .questNeedsReview, .levelUp, .goldEarned, .spendingLogged, .spendDailyDigest, .trophyEarned, .streakMilestone, .rolloverNudge:
            true
        case .questAssigned, .questCompleted, .questRejected, .questMissed, .choreDueReminder:
            false
        }
    }

    var isRelevantForHero: Bool {
        switch self {
        case .questAssigned, .questCompleted, .questRejected, .questMissed, .levelUp, .goldEarned, .trophyEarned, .streakMilestone, .choreDueReminder:
            true
        case .questNeedsReview, .spendingLogged, .spendDailyDigest, .rolloverNudge:
            false
        }
    }

    /// WHY defaults: fresh installs enable relevant alerts so parents and heroes never miss lifecycle events.
    var defaultEnabledForParent: Bool {
        isRelevantForParent
    }

    /// WHY defaults: hero devices default to their relevant subset so onboarding never spams.
    var defaultEnabledForHero: Bool {
        isRelevantForHero
    }
}
