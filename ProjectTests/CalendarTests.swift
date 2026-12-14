//
//  CalendarTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import CloudKit
import Foundation
@testable import LootList
import XCTest

@MainActor
final class CalendarTests: XCTestCase {
    func testCalendarShowsDueChores() {
        let payoutDay: PayoutDay = .sunday
        let referenceDate = Date()
        let weekStart = WeekMath.startOfWeek(for: referenceDate, payoutDay: payoutDay)
        let calendar = Calendar.iso8601UTC
        let weekDays = (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        XCTAssertEqual(weekDays.count, 7)

        let firstCode = WeekMath.weekdayCode(for: weekDays[0])
        let thirdCode = WeekMath.weekdayCode(for: weekDays[2])
        let template = QuestTemplateCache(
            recordName: "tmpl-calendar",
            familyRecordName: "fam-calendar",
            name: "Calendar Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            specificDays: [firstCode, thirdCode],
            targetCount: 2,
            templateDescription: "Scheduled chore",
            scheduleType: QuestSchedule.specificDays.rawValue,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            createdByRecordName: "parent-calendar"
        )
        let quest = QuestCache(
            recordName: "quest-calendar",
            familyRecordName: "fam-calendar",
            assigneeRecordName: "hero-calendar",
            templateRecordName: "tmpl-calendar",
            weekOf: weekStart,
            questName: "Calendar Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.specificDays.rawValue,
            targetCount: 2,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            descriptionText: nil,
            createdByRecordName: "parent-calendar"
        )
        let quests = [quest]

        let dueFlags = weekDays.map { day in
            quests.contains { $0.isScheduled(on: day, template: template, payoutDay: payoutDay) }
        }
        XCTAssertEqual(dueFlags.filter(\.self).count, 2)
        XCTAssertTrue(dueFlags[0])
        XCTAssertFalse(dueFlags[1])
        XCTAssertTrue(dueFlags[2])

        let tappedDay = weekDays[0]
        let tappedChores = quests.filter { $0.isScheduled(on: tappedDay, template: template, payoutDay: payoutDay) }
        XCTAssertEqual(tappedChores.count, 1)
        XCTAssertEqual(tappedChores.first?.recordName, "quest-calendar")

        let emptyDay = weekDays[1]
        let emptyChores = quests.filter { $0.isScheduled(on: emptyDay, template: template, payoutDay: payoutDay) }
        XCTAssertTrue(emptyChores.isEmpty)

        // WHY inactive exclusion: expired rows must never light a dot.
        let inactive = QuestCache(
            recordName: "quest-calendar-off",
            familyRecordName: "fam-calendar",
            assigneeRecordName: "hero-calendar",
            templateRecordName: "tmpl-calendar",
            weekOf: weekStart,
            questName: "Off",
            isActive: false,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.specificDays.rawValue,
            targetCount: 2,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            descriptionText: nil,
            createdByRecordName: "parent-calendar"
        )
        XCTAssertFalse(weekDays.contains { inactive.isScheduled(on: $0, template: template, payoutDay: payoutDay) })
    }
}
