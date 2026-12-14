//
//  StarterTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import Foundation
@testable import LootList
import XCTest

@MainActor
final class StarterTests: XCTestCase {
    func testStarterPackSeedsLibrary() {
        let seeds = SampleData.starterPack()
        XCTAssertEqual(seeds.count, 8)
        XCTAssertTrue(seeds.allSatisfy { !$0.name.isEmpty })
        for seed in seeds {
            XCTAssertTrue((1 ... 3).contains(seed.effort))
        }

        // WHY clamp: legacy effort values degrade to the 1-3 display range.
        let clampedLow = SampleData.TemplateSeed(
            name: "Low",
            desc: "Low effort",
            gold: 100,
            xp: 10,
            sched: .weeklyFlexible,
            approval: .autoApprove,
            effort: 0
        )
        XCTAssertEqual(clampedLow.effort, 1)
        let clampedHigh = SampleData.TemplateSeed(
            name: "High",
            desc: "High effort",
            gold: 100,
            xp: 10,
            sched: .weeklyFlexible,
            approval: .autoApprove,
            effort: 99
        )
        XCTAssertEqual(clampedHigh.effort, 3)
        let legacyDefault = SampleData.TemplateSeed(
            name: "Legacy",
            desc: "No effort stored",
            gold: 100,
            xp: 10,
            sched: .weeklyFlexible,
            approval: .autoApprove
        )
        XCTAssertEqual(legacyDefault.effort, 1)
    }
}
