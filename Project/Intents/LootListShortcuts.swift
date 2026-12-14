//
//  LootListShortcuts.swift
//  LootList
//
//  Created by Ben Mackin on 8/6/26.
//

import AppIntents
import Foundation

struct TodayChoresIntent: AppIntent, Sendable {
    static let title: LocalizedStringResource = "Today's Chores"
    static let description = IntentDescription("Shows chores due today.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        // Intent process boundary — resolve via `AppDependencies.shared` shim;
        // fail closed when the app container is not running.
        guard let dep = AppDependencies.shared else {
            return .result(value: [], dialog: "LootList isn't running. Open the app first.")
        }
        let familyName = dep.appState.family?.id.recordName
        let currentProfile = dep.appState.currentProfile
        let profileRecordName = currentProfile?.id.recordName
        let isParent = currentProfile?.role.isParent ?? false
        let quests = dep.cacheService.fetchQuests(family: familyName)
            .filter { $0.isActive && (isParent || $0.assigneeRecordName == profileRecordName) }
        // WHY cache-only templates: today filtering stays off-main sync so widgets never trigger CloudKit.
        let templatesByID = SpecificDaysHelper.templatesByID(dep.cacheService.fetchQuestTemplates(family: familyName))
        let todayCode = WeekMath.weekdayCode(for: Date())
        let dueToday = quests.filter { quest in
            guard let schedule = quest.scheduleTypeEnum else { return true }
            if schedule == .specificDays {
                return SpecificDaysHelper.isScheduledToday(quest: quest, templatesByID: templatesByID, todayCode: todayCode)
            }
            return true
        }
        let titles = dueToday.map(\.questName).sorted()
        if titles.isEmpty {
            return .result(value: [], dialog: "No chores due today. Enjoy your day!")
        }
        return .result(value: titles, dialog: IntentDialog(stringLiteral: "You have \(titles.count) chores due today: \(titles.joined(separator: ", "))."))
    }
}

struct LootListShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CompleteQuestIntent(),
            phrases: [
                "Complete a chore in \(.applicationName)",
                "Complete quest in \(.applicationName)",
                "Mark chore done in \(.applicationName)",
                "I cleaned my room in \(.applicationName)",
                "I finished a quest in \(.applicationName)"
            ],
            shortTitle: "Complete Chore",
            systemImageName: "checkmark.circle.fill"
        )

        AppShortcut(
            intent: LogSpendingIntent(),
            phrases: [
                "Log spending in \(.applicationName)",
                "Log transaction in \(.applicationName)",
                "Record spending in \(.applicationName)",
                "Log purchase in \(.applicationName)",
                "I spent money in \(.applicationName)"
            ],
            shortTitle: "Log Spending",
            systemImageName: "banknote"
        )

        AppShortcut(
            intent: TodayChoresIntent(),
            phrases: [
                "Show today's chores in \(.applicationName)",
                "What chores are due today in \(.applicationName)",
                "Show my chores for today in \(.applicationName)"
            ],
            shortTitle: "Today's Chores",
            systemImageName: "list.bullet"
        )
    }
}
