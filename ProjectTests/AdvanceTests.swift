//
//  AdvanceTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import CloudKit
import Foundation
@testable import LootList
import XCTest

@MainActor
final class AdvanceTests: XCTestCase {
    func testAdvanceCreatesSingleIOU() async throws {
        let zoneID = ExhaustiveCacheFixtures.sharedZoneID
        let cloudKit = MockCloudKitService()
        cloudKit.activeFamilyZoneID = zoneID
        cloudKit.activeIsOwner = true
        let cache = try CacheService(inMemory: true)
        let appState = AppState()
        let family = ExhaustiveCacheFixtures.sharedFamily(zoneID: zoneID, creatorUserRecordName: "parent1")
        let parent = ExhaustiveCacheFixtures.sharedParent(zoneID: zoneID, displayName: "Parent", iCloudRecordName: "parent1")
        let hero = ExhaustiveCacheFixtures.sharedHero(zoneID: zoneID, displayName: "Hero", iCloudRecordName: "hero1")
        appState.family = family
        appState.familyZoneID = zoneID
        appState.isZoneOwner = true
        appState.currentProfile = parent

        let ledger = LedgerService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let spending = SpendingService(cloudKit: cloudKit, cacheService: cache, appState: appState)

        let firstDate = Date()
        let first = try await ledger.requestAdvance(
            profile: hero,
            family: family,
            amountPennies: 1000,
            reason: "Bus fare",
            date: firstDate
        )
        XCTAssertEqual(first.amount, 1000)
        XCTAssertEqual(first.source, "advance")

        do {
            _ = try await ledger.requestAdvance(
                profile: hero,
                family: family,
                amountPennies: 500,
                reason: "Second advance",
                date: firstDate.addingTimeInterval(60)
            )
            XCTFail("Second open advance must be rejected")
        } catch let error as SpendingServiceError {
            XCTAssertEqual(error, .duplicate)
        }

        do {
            _ = try await ledger.requestAdvance(
                profile: hero,
                family: family,
                amountPennies: 5000,
                reason: "Over cap",
                date: Date()
            )
            XCTFail("Over-cap advance must be rejected")
        } catch let error as SpendingServiceError {
            XCTAssertEqual(error, .invalidAmount)
        }

        try await spending.repayAdvance(profile: hero, family: family)
        let afterRepay = cache.fetchLedgerEntries(profileRecordName: hero.id.recordName, family: family.id.recordName)
            .filter { $0.source == "advance" }
        XCTAssertTrue(afterRepay.isEmpty)

        // WHY replay convergence: identical millisecond retries reuse the stored row.
        let fixedDate = Date()
        let runA = try await ledger.requestAdvance(
            profile: hero,
            family: family,
            amountPennies: 700,
            reason: "Replay",
            date: fixedDate
        )
        let runB = try await ledger.requestAdvance(
            profile: hero,
            family: family,
            amountPennies: 700,
            reason: "Replay",
            date: fixedDate
        )
        XCTAssertEqual(runA.id.recordName, runB.id.recordName)
        let open = cache.fetchLedgerEntries(profileRecordName: hero.id.recordName, family: family.id.recordName)
            .filter { $0.source == "advance" }
        XCTAssertEqual(open.count, 1)
    }
}
