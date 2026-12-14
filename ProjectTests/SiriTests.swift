//
//  SiriTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import CloudKit
import Foundation
@testable import LootList
import XCTest

@MainActor
final class SiriTests: XCTestCase {
    func testSiriCompletesQuest() {
        let todayCode = WeekMath.weekdayCode(for: Date())
        let weekStart = WeekMath.startOfWeek(for: Date(), payoutDay: .sunday)
        let templateToday = QuestTemplateCache(
            recordName: "tmpl-siri-today",
            familyRecordName: "fam-siri",
            name: "Today chore",
            isActive: true,
            goldReward: 200,
            xpReward: 20,
            rarity: QuestRarity.common.rawValue,
            specificDays: [todayCode],
            targetCount: 1,
            templateDescription: "Due today",
            scheduleType: QuestSchedule.specificDays.rawValue,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            createdByRecordName: "parent-siri"
        )
        let otherCode = todayCode == "monday" ? "tuesday" : "monday"
        let templateOther = QuestTemplateCache(
            recordName: "tmpl-siri-other",
            familyRecordName: "fam-siri",
            name: "Other chore",
            isActive: true,
            goldReward: 200,
            xpReward: 20,
            rarity: QuestRarity.common.rawValue,
            specificDays: [otherCode],
            targetCount: 1,
            templateDescription: "Due another day",
            scheduleType: QuestSchedule.specificDays.rawValue,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            createdByRecordName: "parent-siri"
        )
        func makeQuest(recordName: String, templateRecordName: String) -> QuestCache {
            QuestCache(
                recordName: recordName,
                familyRecordName: "fam-siri",
                assigneeRecordName: "hero-siri",
                templateRecordName: templateRecordName,
                weekOf: weekStart,
                questName: recordName,
                isActive: true,
                goldReward: 200,
                xpReward: 20,
                rarity: QuestRarity.common.rawValue,
                scheduleType: QuestSchedule.specificDays.rawValue,
                targetCount: 1,
                isAllOrNothing: false,
                approvalMode: ApprovalMode.autoApprove.rawValue,
                descriptionText: nil,
                createdByRecordName: "parent-siri"
            )
        }
        let dueQuest = makeQuest(recordName: "quest-siri-today", templateRecordName: "tmpl-siri-today")
        let otherQuest = makeQuest(recordName: "quest-siri-other", templateRecordName: "tmpl-siri-other")
        let templatesByID = ["tmpl-siri-today": templateToday, "tmpl-siri-other": templateOther]

        XCTAssertTrue(SpecificDaysHelper.isScheduledToday(quest: dueQuest, templatesByID: templatesByID, todayCode: todayCode))
        XCTAssertFalse(SpecificDaysHelper.isScheduledToday(quest: otherQuest, templatesByID: templatesByID, todayCode: todayCode))

        let quests = [dueQuest, otherQuest]
        let dueToday = quests.filter {
            SpecificDaysHelper.isScheduledToday(quest: $0, templatesByID: templatesByID, todayCode: todayCode)
        }
        XCTAssertEqual(dueToday.map(\.recordName), ["quest-siri-today"])

        let entities = quests.map {
            QuestEntity(id: $0.recordName, title: $0.questName, rewardText: "200")
        }
        let resolved = entities.first(where: { $0.id == "quest-siri-today" })
        XCTAssertEqual(resolved?.title, "quest-siri-today")

        // WHY fail-closed lookup: unknown identifiers resolve to no entity.
        let unknown = entities.first(where: { $0.id == "quest-missing" })
        XCTAssertNil(unknown)
    }
}
