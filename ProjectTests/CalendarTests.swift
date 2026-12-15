//
//  CalendarTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import Foundation
@testable import LootList
import SwiftUI
import XCTest

@MainActor
final class CalendarTests: XCTestCase {
    func testCalendarOpensFromMyQuests() throws {
        // WHY toolbar route: MyChoresView links chores.calendarLink to choreCalendar presenting ChoreCalendarView.
        let myChoresSource = try productionSource(relativePath: "Project/Views/Quests/MyChoresView.swift")
        XCTAssertTrue(myChoresSource.contains("chores.calendarLink"))
        XCTAssertTrue(myChoresSource.contains("\"choreCalendar\""))
        XCTAssertTrue(myChoresSource.contains("ChoreCalendarView"))
        let payoutDay: PayoutDay = .sunday
        let referenceDate = Date()
        let weekStart = WeekMath.startOfWeek(for: referenceDate, payoutDay: payoutDay)
        let template = QuestTemplateCache(
            recordName: "tmpl-cal-link",
            familyRecordName: "fam-cal-link",
            name: "Calendar Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            specificDays: [],
            targetCount: 1,
            templateDescription: "Scheduled chore",
            scheduleType: QuestSchedule.weeklyFlexible.rawValue,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            createdByRecordName: "parent-cal-link"
        )
        let quest = QuestCache(
            recordName: "quest-cal-link",
            familyRecordName: "fam-cal-link",
            assigneeRecordName: "hero-cal-link",
            templateRecordName: "tmpl-cal-link",
            weekOf: weekStart,
            questName: "Calendar Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.weeklyFlexible.rawValue,
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            descriptionText: nil,
            createdByRecordName: "parent-cal-link"
        )
        let weekQuests = [quest].filter {
            $0.isScheduled(on: weekStart, template: template, payoutDay: payoutDay)
        }
        XCTAssertEqual(weekQuests.count, 1)
        XCTAssertEqual(weekQuests.first?.recordName, "quest-cal-link")
        let view = ChoreCalendarView(
            quests: weekQuests,
            templates: [template],
            payoutDay: payoutDay
        )
        XCTAssertEqual(view.quests.count, 1)
        XCTAssertEqual(view.payoutDay, payoutDay)
        XCTAssertEqual(view.templates.count, 1)
        XCTAssertEqual(view.templates.first?.recordName, "tmpl-cal-link")
    }

    func testCalendarEmbedsInQuestLog() throws {
        // WHY strip gate: QuestLogView shows weekCalendarStrip only for thisWeek with calendarWeek passthrough.
        let questLogSource = try productionSource(relativePath: "Project/Views/Guild/QuestLogView.swift")
        XCTAssertTrue(questLogSource.contains("questLog.calendarStrip"))
        XCTAssertTrue(questLogSource.contains("weekCalendarStrip"))
        XCTAssertTrue(questLogSource.contains("if scope == .thisWeek"))
        XCTAssertTrue(questLogSource.contains("ChoreCalendarView"))
        // WHY thisWeek-only: single gated strip proves month/quarter/allTime hide it.
        XCTAssertEqual(Set(CalendarScope.allCases), [.thisWeek, .thisMonth, .thisQuarter, .allTime])
        XCTAssertEqual(questLogSource.components(separatedBy: "ChoreCalendarView").count - 1, 1)
        XCTAssertEqual(questLogSource.components(separatedBy: "questLog.calendarStrip").count - 1, 1)
        guard let gateRange = questLogSource.range(of: "if scope == .thisWeek"),
              let stripRange = questLogSource.range(of: "questLog.calendarStrip")
        else {
            XCTFail("Production strip gate missing")
            return
        }
        XCTAssertTrue(gateRange.lowerBound < stripRange.lowerBound)
        // WHY hidden otherwise: only thisWeek gates the strip.
        XCTAssertFalse(questLogSource.contains("scope == .thisMonth"))
        XCTAssertFalse(questLogSource.contains("scope == .thisQuarter"))
        XCTAssertFalse(questLogSource.contains("scope == .allTime"))
        XCTAssertTrue(questLogSource[gateRange.lowerBound...].contains("ChoreCalendarView"))
        XCTAssertTrue(questLogSource[gateRange.lowerBound...].contains("questLog.calendarStrip"))
        let weekAnchor = Date()
        let weekFilter = CalendarScopeFilterView(scope: .constant(.thisWeek), payoutDay: .sunday, calendarWeek: weekAnchor)
        XCTAssertEqual(weekFilter.calendarWeek, Optional(weekAnchor))
        XCTAssertEqual(weekFilter.payoutDay, .sunday)
        XCTAssertEqual(weekFilter.scope, .thisWeek)
        let payoutDay: PayoutDay = .sunday
        let referenceDate = Date()
        let weekStart = WeekMath.startOfWeek(for: referenceDate, payoutDay: payoutDay)
        let calendar = Calendar.iso8601UTC
        let weekDays = (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        XCTAssertEqual(weekDays.count, 7)
        let firstCode = WeekMath.weekdayCode(for: weekDays[0])
        let thirdCode = WeekMath.weekdayCode(for: weekDays[2])
        let template = QuestTemplateCache(
            recordName: "tmpl-cal-strip",
            familyRecordName: "fam-cal-strip",
            name: "Strip Chore",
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
            createdByRecordName: "parent-cal-strip"
        )
        let quest = QuestCache(
            recordName: "quest-cal-strip",
            familyRecordName: "fam-cal-strip",
            assigneeRecordName: "hero-cal-strip",
            templateRecordName: "tmpl-cal-strip",
            weekOf: weekStart,
            questName: "Strip Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.specificDays.rawValue,
            targetCount: 2,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            descriptionText: nil,
            createdByRecordName: "parent-cal-strip"
        )
        let dueFlags = weekDays.map { quest.isScheduled(on: $0, template: template, payoutDay: payoutDay) }
        XCTAssertEqual(dueFlags.filter(\.self).count, 2)
        XCTAssertTrue(dueFlags[0])
        XCTAssertTrue(dueFlags[2])
        // WHY dots match: ChoreCalendarView lights dots via the same isScheduled production path.
        let stripView = ChoreCalendarView(quests: [quest], templates: [template], payoutDay: payoutDay)
        XCTAssertEqual(stripView.quests.count, 1)
        XCTAssertEqual(stripView.payoutDay, payoutDay)
        XCTAssertEqual(stripView.templates.count, 1)
        XCTAssertEqual(stripView.templates.first?.recordName, "tmpl-cal-strip")
    }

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

    /// WHY file location: tests resolve production sources from the workspace root via the test file path.
    private func productionSource(relativePath: String) throws -> String {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let projectRoot = testFileURL.deletingLastPathComponent().deletingLastPathComponent()
        let targetURL = projectRoot.appendingPathComponent(relativePath)
        return try String(contentsOf: targetURL, encoding: .utf8)
    }
}
