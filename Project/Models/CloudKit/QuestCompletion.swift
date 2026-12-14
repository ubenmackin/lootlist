//
//  QuestCompletion.swift
//  LootList
//
//  Created by Ben Mackin on 7/21/26.
//

import CloudKit
import Foundation

struct QuestCompletion: Identifiable, Equatable, Sendable {
    static let recordType: String = "QuestLog"

    let id: CKRecord.ID

    /// Server-owned CloudKit change tag captured on read for cache-staleness
    /// checks. Not authored locally — `toRecord()` does not stamp this field.
    var changeTag: String?

    /// Serialized CloudKit system fields (metadata, change tag, dates) to avoid
    /// conflict loops when sending updates via CKSyncEngine.
    var encodedSystemFields: Data?

    var quest: CKRecord.Reference

    var completedBy: CKRecord.Reference

    var completedDate: Date

    var verificationStatus: VerificationStatus

    var verifiedBy: CKRecord.Reference?

    var verifiedDate: Date?

    /// Per-record XP-credit idempotency marker: the XP amount this completion's reward step settled (`nil`
    /// = not yet settled, `0` = settled but capped).
    var xpCredited: Int?

    /// Optional completion note (max 280 chars, trimmed at the service boundary).
    var note: String?

    /// Optional photo proof sidecar key referencing the uploaded asset.
    var photoAssetID: String?

    var weekOf: Date

    var family: CKRecord.Reference

    init(record: CKRecord) throws {
        guard record.recordType == Self.recordType else {
            throw CKDecodingError.unexpectedRecordType(expected: Self.recordType,
                                                       actual: record.recordType)
        }
        id = record.recordID
        changeTag = record.recordChangeTag
        encodedSystemFields = record.encodedSystemFields

        guard let quest = record["quest"] as? CKRecord.Reference else {
            throw CKDecodingError.missingField("quest")
        }
        self.quest = quest

        guard let completedBy = record["completedBy"] as? CKRecord.Reference else {
            throw CKDecodingError.missingField("completedBy")
        }
        self.completedBy = completedBy

        guard let completedDate = record["completedDate"] as? Date else {
            throw CKDecodingError.missingField("completedDate")
        }
        self.completedDate = completedDate

        let verificationStatusRaw: String = try record.extract("verificationStatus")
        verificationStatus = VerificationStatus(rawValue: verificationStatusRaw) ?? .pending

        verifiedBy = record["verifiedBy"] as? CKRecord.Reference
        verifiedDate = record["verifiedDate"] as? Date
        xpCredited = record.extractOptional("xpCredited")
        note = record.extractOptional("note")
        photoAssetID = record.extractOptional("photoAssetID")

        guard let weekOf = record["weekOf"] as? Date else {
            throw CKDecodingError.missingField("weekOf")
        }
        self.weekOf = weekOf

        guard let family = record["family"] as? CKRecord.Reference else {
            throw CKDecodingError.missingField("family")
        }
        self.family = family
    }

    func toRecord() -> CKRecord {
        let record = CKRecord.from(systemFields: encodedSystemFields, fallbackType: Self.recordType, fallbackID: id)
        record["quest"] = quest as CKRecordValue
        record["completedBy"] = completedBy as CKRecordValue
        record["completedDate"] = completedDate as CKRecordValue
        record["verificationStatus"] = verificationStatus.rawValue as CKRecordValue
        record["verifiedBy"] = verifiedBy as CKRecordValue?
        record["verifiedDate"] = verifiedDate as CKRecordValue?
        record["xpCredited"] = xpCredited as CKRecordValue?
        record["note"] = note as CKRecordValue?
        record["photoAssetID"] = photoAssetID as CKRecordValue?
        record["weekOf"] = weekOf as CKRecordValue
        record["family"] = family as CKRecordValue
        return record
    }

    init(quest: CKRecord.Reference,
         completedBy: CKRecord.Reference,
         approvalMode: ApprovalMode,
         completedDate: Date = Date(),
         weekOf: Date,
         family: CKRecord.Reference,
         xpCredited: Int? = nil,
         note: String? = nil,
         photoAssetID: String? = nil,
         id: CKRecord.ID? = nil)
    {
        self.id = id ?? CKRecord.ID(recordName: UUID().uuidString, zoneID: family.recordID.zoneID)
        self.quest = quest
        self.completedBy = completedBy
        self.completedDate = completedDate
        verificationStatus = (approvalMode == .autoApprove)
            ? .autoApproved
            : .pending
        verifiedBy = nil
        verifiedDate = nil
        self.xpCredited = xpCredited
        self.note = note.map { String($0.prefix(280)) }
        self.photoAssetID = photoAssetID
        self.weekOf = weekOf
        self.family = family
    }
}
