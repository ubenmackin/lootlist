//
//  PayoutPolicyTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import Foundation
@testable import LootList
import XCTest

@MainActor
final class PayoutPolicyTests: XCTestCase {
    func testPaydayDefaultsStandard() {
        XCTAssertEqual(PayoutPolicy.defaultForNewFamilies, .perQuest)
        XCTAssertFalse(PayoutPolicy.perQuest.isAdvanced)
        XCTAssertTrue(PayoutPolicy.allOrNothing.isAdvanced)
        XCTAssertTrue(PayoutPolicy.realTime.isAdvanced)

        // WHY onboarding default: a missing family falls back to Payday standard.
        XCTAssertEqual((nil as Family?)?.payoutPolicy ?? .defaultForNewFamilies, .perQuest)
        XCTAssertEqual(Family(name: "Guild").payoutPolicy, .perQuest)
        let advanced = Family(name: "Guild", payoutPolicy: .allOrNothing)
        XCTAssertEqual((advanced as Family?)?.payoutPolicy ?? .defaultForNewFamilies, .allOrNothing)
    }
}
