//
//  PhotoProofTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/13/26.
//

import CloudKit
import Foundation
@testable import LootList
import XCTest

@MainActor
final class PhotoProofTests: XCTestCase {
    private struct Refs {
        let quest: CKRecord.Reference
        let hero: CKRecord.Reference
        let family: CKRecord.Reference
    }

    private func refs(zoneID: CKRecordZone.ID) -> Refs {
        Refs(
            quest: CKRecord.Reference(recordID: CKRecord.ID(recordName: "quest1", zoneID: zoneID), action: .none),
            hero: CKRecord.Reference(recordID: CKRecord.ID(recordName: "hero1", zoneID: zoneID), action: .none),
            family: CKRecord.Reference(recordID: CKRecord.ID(recordName: "fam1", zoneID: zoneID), action: .none)
        )
    }

    func testPhotoAttachesToCompletion() throws {
        let zoneID = CKRecordZone.ID(zoneName: "TestZone", ownerName: "TestOwner")
        let references = refs(zoneID: zoneID)
        let weekOf = Date(timeIntervalSince1970: 1_749_950_000)

        // Nil defaults to nil through init and record round-trip.
        let nilPhoto = QuestCompletion(
            quest: references.quest,
            completedBy: references.hero,
            approvalMode: .parentVerify,
            weekOf: weekOf,
            family: references.family,
            photoAssetID: nil,
            id: CKRecord.ID(recordName: "log-photo-nil", zoneID: zoneID)
        )
        XCTAssertNil(nilPhoto.photoAssetID)
        XCTAssertNil(try QuestCompletion(record: nilPhoto.toRecord()).photoAssetID)

        // ID persists through record encode/decode.
        let keyed = QuestCompletion(
            quest: references.quest,
            completedBy: references.hero,
            approvalMode: .parentVerify,
            weekOf: weekOf,
            family: references.family,
            photoAssetID: "photo-abc123",
            id: CKRecord.ID(recordName: "log-photo-keyed", zoneID: zoneID)
        )
        XCTAssertEqual(keyed.photoAssetID, "photo-abc123")
        XCTAssertEqual(try QuestCompletion(record: keyed.toRecord()).photoAssetID, "photo-abc123")

        // Record to cache to record preserves the key nil-safe.
        let keyedCache = QuestCompletionCache(from: keyed)
        XCTAssertEqual(keyedCache.photoAssetID, "photo-abc123")
        let keyedBridged = keyedCache.toQuestCompletion(zoneID: zoneID)
        XCTAssertEqual(keyedBridged.photoAssetID, "photo-abc123")
        XCTAssertEqual(try QuestCompletion(record: keyedBridged.toRecord()).photoAssetID, "photo-abc123")
        let nilCache = QuestCompletionCache(from: nilPhoto)
        XCTAssertNil(nilCache.photoAssetID)
        XCTAssertNil(nilCache.toQuestCompletion(zoneID: zoneID).photoAssetID)
        XCTAssertNil(try QuestCompletion(record: nilCache.toQuestCompletion(zoneID: zoneID).toRecord()).photoAssetID)

        // Cache update carries the key; nil update clears it on the local path.
        let updatable = QuestCompletionCache(from: nilPhoto)
        updatable.update(from: keyed)
        XCTAssertEqual(updatable.photoAssetID, "photo-abc123")
        XCTAssertEqual(updatable.toQuestCompletion(zoneID: zoneID).photoAssetID, "photo-abc123")

        // WHY server rows predate the photo field: a nil server key must keep local proof.
        let preserved = QuestCompletionCache(from: keyed)
        var serverMissing = keyed
        serverMissing.photoAssetID = nil
        preserved.update(from: serverMissing, isServerSync: true)
        XCTAssertEqual(preserved.photoAssetID, "photo-abc123")
        let localOverwrite = QuestCompletionCache(from: keyed)
        localOverwrite.update(from: serverMissing, isServerSync: false)
        XCTAssertNil(localOverwrite.photoAssetID)

        // Legacy rows without the key decode to nil.
        let legacy = CKRecord(recordType: QuestCompletion.recordType, recordID: CKRecord.ID(recordName: "legacy-photo", zoneID: zoneID))
        legacy["quest"] = references.quest
        legacy["completedBy"] = references.hero
        legacy["completedDate"] = Date(timeIntervalSince1970: 1_750_000_000)
        legacy["verificationStatus"] = VerificationStatus.pending.rawValue
        legacy["weekOf"] = weekOf
        legacy["family"] = references.family
        XCTAssertNil(try QuestCompletion(record: legacy).photoAssetID)
    }
}
