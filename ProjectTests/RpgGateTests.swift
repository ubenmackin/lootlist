//
//  RpgGateTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import Foundation
@testable import LootList
import XCTest

@MainActor
final class RpgGateTests: XCTestCase {
    func testRpgGateHidesShop() {
        let original = FeatureFlags.rpgImmersive
        defer { FeatureFlags.rpgImmersive = original }

        FeatureFlags.rpgImmersive = false
        XCTAssertFalse(FeatureFlags.isRpgVisible)
        XCTAssertFalse(FeatureFlags.gate { true })

        // WHY short-circuit: hidden must not evaluate content.
        var evaluatedWhileHidden = false
        XCTAssertFalse(FeatureFlags.gate {
            evaluatedWhileHidden = true
            return true
        })
        XCTAssertFalse(evaluatedWhileHidden)

        FeatureFlags.rpgImmersive = true
        XCTAssertTrue(FeatureFlags.isRpgVisible)
        XCTAssertTrue(FeatureFlags.gate { true })
        XCTAssertFalse(FeatureFlags.gate { false })

        var evaluatedWhileVisible = false
        XCTAssertTrue(FeatureFlags.gate {
            evaluatedWhileVisible = true
            return true
        })
        XCTAssertTrue(evaluatedWhileVisible)
    }
}
