//
//  QuestTemplate.swift
//  LootList
//
//  Created by Ben Mackin on 7/21/26.
//

import CloudKit
import Foundation

struct QuestTemplate: Identifiable, Equatable, Hashable, Sendable {
    static let recordType: String = "QuestTemplate"

    let id: CKRecord.ID

    /// Server-owned CloudKit change tag captured on read for cache-staleness
    /// checks. Not authored locally — `toRecord()` does not stamp this field.
    var changeTag: String?

    /// Serialized CloudKit system fields (metadata, change tag, dates) to avoid
    /// conflict loops when sending updates via CKSyncEngine.
    var encodedSystemFields: Data?

    var name: String
    var description: String
    /// Whole pennies — legacy `gold` prefix retained per architecture; render
    /// only through `CurrencyFormatter`.
    var defaultGold: Int64
    var xpReward: Int
    var rarity: QuestRarity {
        QuestRarity.from(xp: xpReward)
    }

    var scheduleType: QuestSchedule

    var specificDays: [String]

    var targetCount: Int

    var isAllOrNothing: Bool

    var approvalMode: ApprovalMode

    var createdBy: CKRecord.Reference

    var family: CKRecord.Reference

    var isActive: Bool

    /// Display-only effort (1-3 dots). No payout scaling.
    var effortLevel: Int = 1

    init(record: CKRecord) throws {
        guard record.recordType == Self.recordType else {
            throw CKDecodingError.unexpectedRecordType(expected: Self.recordType,
                                                       actual: record.recordType)
        }
        id = record.recordID
        changeTag = record.recordChangeTag
        encodedSystemFields = record.encodedSystemFields

        name = try record.extract("name")
        description = try record.extract("description")
        defaultGold = try record.pennies(forKey: "defaultGold")
        xpReward = try record.extract("xpReward")

        let scheduleRaw = record.extractOptional("scheduleType") ?? QuestSchedule.weeklyFlexible.rawValue
        scheduleType = QuestSchedule(rawValue: scheduleRaw) ?? .weeklyFlexible

        specificDays = record.extractOptional("specificDays") ?? []

        targetCount = record.extractOptional("targetCount") ?? 1

        isAllOrNothing = record.bool(forKey: "isAllOrNothing", default: false)

        guard let approvalRaw: String = record.extractOptional("approvalMode"),
              let approvalMode = ApprovalMode(rawValue: approvalRaw)
        else {
            throw CKDecodingError.missingField("approvalMode")
        }
        self.approvalMode = approvalMode

        guard let createdBy = record["createdBy"] as? CKRecord.Reference else {
            throw CKDecodingError.missingField("createdBy")
        }
        self.createdBy = createdBy

        guard let family = record["family"] as? CKRecord.Reference else {
            throw CKDecodingError.missingField("family")
        }
        self.family = family

        isActive = record.bool(forKey: "isActive", default: false)

        let decodedEffort: Int = record.extractOptional("effortLevel") ?? 1
        effortLevel = min(max(decodedEffort, 1), 3)
    }

    func toRecord() -> CKRecord {
        let record = CKRecord.from(systemFields: encodedSystemFields, fallbackType: Self.recordType, fallbackID: id)
        record["name"] = name as CKRecordValue
        record["description"] = description as CKRecordValue
        record["defaultGold"] = defaultGold as CKRecordValue
        record["xpReward"] = xpReward as CKRecordValue
        record["scheduleType"] = scheduleType.rawValue as CKRecordValue
        // CloudKit rejects initializing a new field with an empty list, so omit
        // specificDays when empty to avoid `.invalidArguments` on weekly-flexible templates.
        if !specificDays.isEmpty {
            record["specificDays"] = specificDays as CKRecordValue
        }
        record["targetCount"] = targetCount as CKRecordValue
        record["isAllOrNothing"] = isAllOrNothing as CKRecordValue
        record["approvalMode"] = approvalMode.rawValue as CKRecordValue
        record["createdBy"] = createdBy as CKRecordValue
        record["family"] = family as CKRecordValue
        record["isActive"] = isActive as CKRecordValue
        record["effortLevel"] = effortLevel as CKRecordValue
        return record
    }

    init(name: String,
         description: String,
         defaultGold: Int64,
         xpReward: Int,
         scheduleType: QuestSchedule,
         specificDays: [String] = [],
         targetCount: Int = 1,
         isAllOrNothing: Bool = false,
         approvalMode: ApprovalMode = .autoApprove,
         createdBy: CKRecord.Reference,
         family: CKRecord.Reference,
         isActive: Bool = true,
         effortLevel: Int = 1,
         id: CKRecord.ID = CKRecord.ID(recordName: UUID().uuidString))
    {
        self.id = id
        self.name = name
        self.description = description
        self.defaultGold = defaultGold
        self.xpReward = xpReward
        self.scheduleType = scheduleType
        self.specificDays = specificDays
        self.targetCount = targetCount
        self.isAllOrNothing = isAllOrNothing
        self.approvalMode = approvalMode
        self.createdBy = createdBy
        self.family = family
        self.isActive = isActive
        self.effortLevel = min(max(effortLevel, 1), 3)
    }
}
