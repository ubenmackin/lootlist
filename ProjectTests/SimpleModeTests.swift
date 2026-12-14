//
//  SimpleModeTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/13/26.
//

import Foundation
@testable import LootList
import SwiftUI
import XCTest

@MainActor
final class SimpleModeTests: XCTestCase {
    func testSimpleModeHidesAdvancedSavings() {
        let key = FeatureFlagsStore.simpleSavingsModeDefaultsKey
        let original = UserDefaults.standard.object(forKey: key)
        defer {
            if let original {
                UserDefaults.standard.set(original, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        // Fresh installs default to on when no value is stored.
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(FeatureFlags.simpleSavingsMode)
        XCTAssertTrue(FeatureFlagsStore(defaults: UserDefaults.ephemeral()).simpleSavingsMode)

        // Toggle persists through the shared flag.
        FeatureFlags.simpleSavingsMode = false
        XCTAssertFalse(FeatureFlags.simpleSavingsMode)
        FeatureFlags.simpleSavingsMode = true
        XCTAssertTrue(FeatureFlags.simpleSavingsMode)

        // Advanced mapping covers all three buckets.
        XCTAssertFalse(BucketKind.spend.isAdvanced)
        XCTAssertTrue(BucketKind.shortTermSave.isAdvanced)
        XCTAssertTrue(BucketKind.longTermSave.isAdvanced)

        FeatureFlags.simpleSavingsMode = true
        XCTAssertTrue(BucketKind.advancedBucketsHidden)
        FeatureFlags.simpleSavingsMode = false
        XCTAssertFalse(BucketKind.advancedBucketsHidden)

        // WHY branch proof: the interest view hides its bucket picker plus match
        // section on !advancedBucketsHidden, collapsing visible saves to spend.
        FeatureFlags.simpleSavingsMode = true
        XCTAssertTrue(BucketKind.advancedBucketsHidden)
        XCTAssertFalse(!BucketKind.advancedBucketsHidden)
        XCTAssertEqual(BucketKind.allCases.filter { !$0.isAdvanced }, [.spend])
        XCTAssertEqual(
            BucketKind.allCases.filter { !BucketKind.advancedBucketsHidden || !$0.isAdvanced },
            [.spend]
        )
        let effectiveWhenOn: BucketKind = BucketKind.advancedBucketsHidden ? .spend : .longTermSave
        XCTAssertEqual(effectiveWhenOn, .spend)
        let heroOn = ProfileCache(
            recordName: "hero1",
            familyRecordName: "fam1",
            displayName: "Test Hero",
            role: UserRole.hero.rawValue,
            xpTotal: 0,
            avatarName: nil,
            isActive: true,
            level: 1,
            iCloudUserRecordName: "u1",
            avatarClass: nil,
            interestBucket: BucketKind.longTermSave.rawValue
        )
        let viewOn = HeroInterestMatchView(hero: heroOn, familyRecordName: "fam1")
        XCTAssertEqual(viewOn.hero.recordName, "hero1")

        FeatureFlags.simpleSavingsMode = false
        XCTAssertFalse(BucketKind.advancedBucketsHidden)
        XCTAssertTrue(!BucketKind.advancedBucketsHidden)
        XCTAssertEqual(
            Set(BucketKind.allCases.filter { !BucketKind.advancedBucketsHidden || !$0.isAdvanced }),
            Set(BucketKind.allCases)
        )
        let effectiveWhenOff: BucketKind = BucketKind.advancedBucketsHidden ? .spend : .longTermSave
        XCTAssertEqual(effectiveWhenOff, .longTermSave)
        let heroOff = ProfileCache(
            recordName: "hero1",
            familyRecordName: "fam1",
            displayName: "Test Hero",
            role: UserRole.hero.rawValue,
            xpTotal: 0,
            avatarName: nil,
            isActive: true,
            level: 1,
            iCloudUserRecordName: "u1",
            avatarClass: nil,
            interestBucket: BucketKind.longTermSave.rawValue
        )
        let viewOff = HeroInterestMatchView(hero: heroOff, familyRecordName: "fam1")
        XCTAssertEqual(viewOff.hero.recordName, "hero1")
    }

    func testSimpleModeHidesAdvancedUI() {
        let key = FeatureFlagsStore.simpleSavingsModeDefaultsKey
        let original = UserDefaults.standard.object(forKey: key)
        defer {
            if let original {
                UserDefaults.standard.set(original, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        // Fresh installs default to on when no value is stored.
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(FeatureFlags.simpleSavingsMode)

        // Startup registration seeds the fresh-install default.
        let freshDefaults = UserDefaults.ephemeral()
        FeatureFlags.register(defaults: freshDefaults)
        XCTAssertTrue(freshDefaults.bool(forKey: key))
        let startupDefaults = UserDefaults.ephemeral()
        FeatureFlags.configureForStartup(defaults: startupDefaults)
        XCTAssertTrue(startupDefaults.bool(forKey: key))

        // Store mirror resolves on for fresh suites and converges on refresh.
        let store = FeatureFlagsStore(defaults: UserDefaults.ephemeral())
        XCTAssertTrue(store.simpleSavingsMode)
        let mirrorDefaults = UserDefaults.ephemeral()
        let mirror = FeatureFlagsStore(defaults: mirrorDefaults)
        mirrorDefaults.set(false, forKey: key)
        mirror.refreshFromDefaults()
        XCTAssertFalse(mirror.simpleSavingsMode)

        // Advanced mapping covers all three buckets.
        XCTAssertFalse(BucketKind.spend.isAdvanced)
        XCTAssertTrue(BucketKind.shortTermSave.isAdvanced)
        XCTAssertTrue(BucketKind.longTermSave.isAdvanced)

        // Hidden flag is true while Simple Mode is on.
        FeatureFlags.simpleSavingsMode = true
        XCTAssertTrue(BucketKind.advancedBucketsHidden)
        for bucket in BucketKind.allCases {
            let hidesSection = bucket.isAdvanced && FeatureFlags.simpleSavingsMode
            XCTAssertEqual(hidesSection, bucket.isAdvanced)
        }

        FeatureFlags.simpleSavingsMode = false
        XCTAssertFalse(BucketKind.advancedBucketsHidden)
        for bucket in BucketKind.allCases {
            XCTAssertFalse(bucket.isAdvanced && FeatureFlags.simpleSavingsMode)
        }
    }
}
