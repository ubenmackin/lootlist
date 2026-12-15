//
//  NotificationRelevanceTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/15/26.
//

import Foundation
@testable import LootList
import XCTest

@MainActor
final class NotificationRelevanceTests: XCTestCase {
    func testRoleRelevanceMatrix() {
        let expected: [NotificationEventType: (parent: Bool, hero: Bool)] = [
            .questAssigned: (false, true),
            .questCompleted: (false, true),
            .questNeedsReview: (true, false),
            .questRejected: (false, true),
            .questMissed: (false, true),
            .levelUp: (true, true),
            .goldEarned: (true, true),
            .spendingLogged: (true, false),
            .spendDailyDigest: (true, false),
            .trophyEarned: (true, true),
            .streakMilestone: (true, true),
            .rolloverNudge: (true, false),
            .choreDueReminder: (false, true)
        ]

        XCTAssertEqual(NotificationEventType.allCases.count, 13)
        XCTAssertEqual(Set(expected.keys), Set(NotificationEventType.allCases))

        for event in NotificationEventType.allCases {
            guard let relevance = expected[event] else {
                XCTFail("Missing relevance expectation for \(event.rawValue)")
                continue
            }
            XCTAssertEqual(event.isRelevantForParent, relevance.parent, "\(event.rawValue) parent relevance")
            XCTAssertEqual(event.isRelevantForHero, relevance.hero, "\(event.rawValue) hero relevance")
            XCTAssertTrue(
                event.isRelevantForParent || event.isRelevantForHero,
                "\(event.rawValue) must land on at least one device"
            )
        }

        // WHY daily chores belong to heroes while weekly settlement belongs to parents.
        XCTAssertFalse(NotificationEventType.choreDueReminder.isRelevantForParent)
        XCTAssertTrue(NotificationEventType.choreDueReminder.isRelevantForHero)
        XCTAssertTrue(NotificationEventType.rolloverNudge.isRelevantForParent)
        XCTAssertFalse(NotificationEventType.rolloverNudge.isRelevantForHero)

        let parentOnly = Set(
            NotificationEventType.allCases.filter { $0.isRelevantForParent && !$0.isRelevantForHero }
        )
        XCTAssertEqual(parentOnly, [.questNeedsReview, .spendingLogged, .spendDailyDigest, .rolloverNudge])

        let heroOnly = Set(
            NotificationEventType.allCases.filter { !$0.isRelevantForParent && $0.isRelevantForHero }
        )
        XCTAssertEqual(
            heroOnly,
            [.questAssigned, .questCompleted, .questRejected, .questMissed, .choreDueReminder]
        )
    }
}
