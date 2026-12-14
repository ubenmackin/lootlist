//
//  ScheduleCopyTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import Foundation
@testable import LootList
import XCTest

@MainActor
final class ScheduleCopyTests: XCTestCase {
    func testDueTextPlainLanguage() {
        XCTAssertEqual(QuestSchedule.weeklyFlexible.displayName, "Any day this week")
        XCTAssertFalse(QuestSchedule.weeklyFlexible.plainExplainer.isEmpty)
        XCTAssertFalse(QuestSchedule.specificDays.plainExplainer.isEmpty)

        // WHY empty fallback: no days means flexible for the week.
        XCTAssertEqual(SpecificDaysHelper.dueText(specificDays: [], todayCode: "monday"), "Any day this week")
        XCTAssertEqual(
            SpecificDaysHelper.dueText(specificDays: ["monday"], todayCode: "monday"),
            "Due Today"
        )

        let template = QuestTemplateCache(
            recordName: "tmpl-flex",
            familyRecordName: "fam1",
            name: "Flex",
            isActive: true,
            goldReward: 100,
            xpReward: 20,
            rarity: "common",
            specificDays: nil,
            targetCount: 1,
            templateDescription: "Flex",
            scheduleType: QuestSchedule.weeklyFlexible.rawValue,
            isAllOrNothing: false,
            approvalMode: "autoApprove",
            createdByRecordName: "parent1"
        )
        let quest = QuestCache(
            recordName: "quest-flex",
            familyRecordName: "fam1",
            assigneeRecordName: "hero1",
            templateRecordName: "tmpl-flex",
            weekOf: Date(timeIntervalSince1970: 1_749_950_000),
            questName: "Flex Quest",
            isActive: true,
            goldReward: 100,
            xpReward: 20,
            rarity: "common",
            scheduleType: QuestSchedule.weeklyFlexible.rawValue,
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: "autoApprove",
            descriptionText: nil,
            createdByRecordName: "parent1"
        )
        XCTAssertEqual(
            SpecificDaysHelper.dueText(for: quest, templatesByID: [template.recordName: template], todayCode: "monday"),
            "Any day this week"
        )
    }
}
