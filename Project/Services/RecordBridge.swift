//
//  RecordBridge.swift
//  LootList
//
//  Created by Ben Mackin on 8/13/26.
//

import CloudKit
import Foundation
import os
import SwiftData

/// Bridges SwiftData cache models to CKRecords for CKSyncEngine synchronization.
@MainActor
enum RecordBridge {
    private static let logger = Logger(category: "RecordBridge")

    /// WHY triage seam: bridge rejections retain pending saves for retry, so the last
    /// expected-vs-persisted triple stays readable for retry triage without widening pass criteria.
    static var lastValidationFailureDiagnostic: String?

    static func record(for identity: ScopedRecordIdentity, cacheService: CacheService) -> CKRecord? {
        // WHY clean slate: a successful bridge must not surface a prior row's triple.
        lastValidationFailureDiagnostic = nil
        guard let familyRecordName = identity.familyRecordName else {
            logger.warning("RecordBridge aborted: ScopedRecordIdentity has no familyRecordName for recordID=\(identity.recordID.recordName, privacy: .private)")
            return nil
        }
        let name = identity.recordName
        // WHY: empty names never match a row — fail closed rather than scanning all tables.
        guard !name.isEmpty else { return nil }
        let zoneID = identity.zoneID
        let scope = identity.databaseScope
        for type in CachedRecordType.allCases {
            if let ck = resolvedRecord(for: type, name: name, zoneID: zoneID, cacheService: cacheService, expectedFamily: familyRecordName, expectedDatabase: scope) {
                // WHY clean slate: an earlier type's rejection must not linger after a later type bridges.
                lastValidationFailureDiagnostic = nil
                return prepareRecord(ck, in: zoneID)
            }
        }
        // WHY stuck seam: fetch-miss (wrong family or deleted row) still persists the expected
        // triple so retry triage sees the failing identity even when no row validated.
        if lastValidationFailureDiagnostic == nil {
            lastValidationFailureDiagnostic = "RecordBridge bridge missed entity record=\(name)"
                + " expected family=\(familyRecordName) zone=\(zoneID.zoneName) scope=\(scope)"
        }
        logger.warning("RecordBridge could not find cached entity for recordID=\(name, privacy: .private)")
        return nil
    }

    /// Confirms local deletion across all cache tables before enqueuing server delete.
    /// Fails closed on lookup errors to retain pending saves until deletion is verified.
    static func confirmedLocalDeletion(for identity: ScopedRecordIdentity, cacheService: CacheService) -> Bool {
        switch deletionCheckResult(for: identity, cacheService: cacheService) {
        case .confirmed:
            return true
        case .stillPresent:
            return false
        case .unknown:
            // WHY: fetch failed — retain pending save for retry.
            logger.fault("RecordBridge confirmedLocalDeletion unknown — fetch threw for \(identity.recordName, privacy: .private); retaining pending save for retry")
            return false
        }
    }

    /// WHY: distinguishes present row from fetch error so caller can retry without dropping delete.
    static func fetchSucceeded(for identity: ScopedRecordIdentity, cacheService: CacheService) -> Bool {
        deletionCheckResult(for: identity, cacheService: cacheService) != .unknown
    }

    /// Tri-state result — prevents stall where `tryFetch == nil` was collapsed to `false` and retained pending save indefinitely without retry.
    private enum DeletionCheckResult {
        case confirmed
        case stillPresent
        case unknown
    }

    private static func deletionCheckResult(for identity: ScopedRecordIdentity, cacheService: CacheService) -> DeletionCheckResult {
        let name = identity.recordName
        // WHY: empty names retain pending saves — confirming deletion would drop an unresolvable tombstone.
        guard !name.isEmpty else { return .stillPresent }
        let family = identity.familyRecordName
        var allAbsent = true
        // WHY: fail closed — any fetch error returns .unknown for retry.
        for type in CachedRecordType.allCases {
            guard let result = deletionStatus(for: type, name: name, family: family, cacheService: cacheService) else {
                continue
            }
            if result == .unknown {
                return .unknown
            }
            allAbsent = false
        }
        if !allAbsent {
            return .stillPresent
        }
        // WHY mismatched family retains: scoped miss alone cannot distinguish deletion from wrong family.
        switch existsInOtherFamily(name: name, requestedFamily: family, cacheService: cacheService) {
        case .stillPresent:
            return .stillPresent
        case .unknown:
            return .unknown
        case .confirmed:
            break
        }
        // WHY scoped-only: family+recordName rides the composite index, recordName-only would table-scan.
        return .confirmed
    }

    /// WHY equality scan: recordName equality rides the index, family filters in memory.
    private static func existsInOtherFamily(name: String, requestedFamily: String?, cacheService: CacheService) -> DeletionCheckResult {
        guard let requested = requestedFamily, !requested.isEmpty else {
            return .confirmed
        }
        for type in CachedRecordType.allCases {
            guard let result = otherFamilyStatus(for: type, name: name, requested: requested, cacheService: cacheService) else {
                continue
            }
            if result == .unknown {
                return .unknown
            }
            return .stillPresent
        }
        return .confirmed
    }

    private static func otherFamilyStatus(for type: CachedRecordType, name: String, requested: String, cacheService: CacheService) -> DeletionCheckResult? {
        let target = name
        // WHY concrete descriptor: #Predicate with generic T: FamilyScopedCache fails inside SwiftData's
        // keypath validation (PersistentModel.graph_keyPathToString) because the keypath is protocol-rooted.
        // Instantiating FetchDescriptor per concrete type ensures the keypath roots on the persistent class.
        switch type {
        case .family:
            return otherFamilyFamilyStatus(targetName: name, otherFamily: requested, cacheService: cacheService)
        case .profile:
            return checkOtherFamily(FetchDescriptor<ProfileCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .quest:
            return checkOtherFamily(FetchDescriptor<QuestCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .questTemplate:
            return checkOtherFamily(FetchDescriptor<QuestTemplateCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .questCompletion:
            return checkOtherFamily(FetchDescriptor<QuestCompletionCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .ledgerEntry:
            return checkOtherFamily(FetchDescriptor<LedgerEntryCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .allowancePeriod:
            return checkOtherFamily(FetchDescriptor<AllowancePeriodCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .achievement:
            return checkOtherFamily(FetchDescriptor<AchievementCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .profileAchievement:
            return checkOtherFamily(FetchDescriptor<ProfileAchievementCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .notificationPreference:
            return checkOtherFamily(
                FetchDescriptor<NotificationPreferenceCache>(predicate: #Predicate { $0.recordName == target }),
                requested: requested,
                cacheService: cacheService
            )
        case .gemLedger:
            return checkOtherFamily(FetchDescriptor<GemLedgerCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .rewardEvent:
            return checkOtherFamily(FetchDescriptor<RewardEventCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        case .goal:
            return checkOtherFamily(FetchDescriptor<GoalCache>(predicate: #Predicate { $0.recordName == target }), requested: requested, cacheService: cacheService)
        }
    }

    /// WHY equality probe: != bypasses composite index — filter family in memory.
    private static func checkOtherFamily(_ descriptor: FetchDescriptor<some FamilyScopedCache>, requested: String, cacheService: CacheService) -> DeletionCheckResult? {
        guard let rows = cacheService.tryFetch(descriptor) else { return .unknown }
        for row in rows where row.familyRecordName != requested {
            return .stillPresent
        }
        return nil
    }

    /// WHY family IDs are unique: same name cannot exist in another partition.
    private static func otherFamilyFamilyStatus(targetName: String, otherFamily: String, cacheService: CacheService) -> DeletionCheckResult? {
        guard targetName != otherFamily else { return nil }
        var descriptor: FetchDescriptor<FamilyCache> = FamilyCache.fetchDescriptor(recordName: targetName)
        // WHY capped probe: existence needs one indexed row, never the full match set.
        descriptor.fetchLimit = 1
        guard let rows: [FamilyCache] = cacheService.tryFetch(descriptor) else { return .unknown }
        return rows.first != nil ? .stillPresent : nil
    }

    /// Generic helper — single predicate source for existence checks.
    /// Returns `.stillPresent` if a row exists, `nil` if absent, `.unknown` if the fetch threw.
    private static func fetchExists(_ type: (some CacheMergeable).Type, name: String, family: String?, cacheService: CacheService) -> DeletionCheckResult? {
        if let family, !family.isEmpty {
            var descriptor = type.fetchDescriptor(recordName: name, familyRecordName: family)
            // WHY capped probe: existence needs one indexed row, never the full match set.
            descriptor.fetchLimit = 1
            guard let rows = cacheService.tryFetch(descriptor) else {
                return .unknown
            }
            return rows.first != nil ? .stillPresent : nil
        }
        if let familyType = type as? FamilyCache.Type {
            // WHY root exception: the family record is the partition, so recordName-only lookup stays valid here.
            var descriptor = familyType.fetchDescriptor(recordName: name)
            descriptor.fetchLimit = 1
            guard let rows = cacheService.tryFetch(descriptor) else {
                return .unknown
            }
            return rows.first != nil ? .stillPresent : nil
        }
        // WHY fail-closed: scoped existence without family keeps the tombstone instead of scanning.
        return .stillPresent
    }

    private static func deletionStatus(for type: CachedRecordType, name: String, family: String?, cacheService: CacheService) -> DeletionCheckResult? {
        switch type {
        case .family: fetchExists(FamilyCache.self, name: name, family: family, cacheService: cacheService)
        case .profile: fetchExists(ProfileCache.self, name: name, family: family, cacheService: cacheService)
        case .quest: fetchExists(QuestCache.self, name: name, family: family, cacheService: cacheService)
        case .questTemplate: fetchExists(QuestTemplateCache.self, name: name, family: family, cacheService: cacheService)
        case .questCompletion: fetchExists(QuestCompletionCache.self, name: name, family: family, cacheService: cacheService)
        case .ledgerEntry: fetchExists(LedgerEntryCache.self, name: name, family: family, cacheService: cacheService)
        case .allowancePeriod: fetchExists(AllowancePeriodCache.self, name: name, family: family, cacheService: cacheService)
        case .achievement: fetchExists(AchievementCache.self, name: name, family: family, cacheService: cacheService)
        case .profileAchievement: fetchExists(ProfileAchievementCache.self, name: name, family: family, cacheService: cacheService)
        case .notificationPreference: fetchExists(NotificationPreferenceCache.self, name: name, family: family, cacheService: cacheService)
        case .gemLedger: fetchExists(GemLedgerCache.self, name: name, family: family, cacheService: cacheService)
        case .rewardEvent: fetchExists(RewardEventCache.self, name: name, family: family, cacheService: cacheService)
        case .goal: fetchExists(GoalCache.self, name: name, family: family, cacheService: cacheService)
        }
    }

    private static func resolvedRecord(
        for type: CachedRecordType,
        name: String,
        zoneID: CKRecordZone.ID,
        cacheService: CacheService,
        expectedFamily: String,
        expectedDatabase: CKDatabase.Scope
    ) -> CKRecord? {
        if let core = resolveCoreRecord(for: type, name: name, zoneID: zoneID, cacheService: cacheService, expectedFamily: expectedFamily, expectedDatabase: expectedDatabase) {
            return core
        }
        return resolveExtendedRecord(for: type, name: name, zoneID: zoneID, cacheService: cacheService, expectedFamily: expectedFamily, expectedDatabase: expectedDatabase)
    }

    private static func resolveCoreRecord(
        for type: CachedRecordType,
        name: String,
        zoneID: CKRecordZone.ID,
        cacheService: CacheService,
        expectedFamily: String,
        expectedDatabase: CKDatabase.Scope
    ) -> CKRecord? {
        switch type {
        case .quest: bridge(
                QuestCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "quest",
                fetch: { cacheService.fetchQuest(recordName: $0, family: $1) },
                toRecord: { $0.toQuest(zoneID: $1).toRecord() }
            )
        case .questCompletion: bridge(
                QuestCompletionCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "completion",
                fetch: { cacheService.fetchQuestCompletion(recordName: $0, family: $1) },
                toRecord: { $0.toQuestCompletion(zoneID: $1).toRecord() }
            )
        case .questTemplate: bridge(
                QuestTemplateCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "template",
                fetch: { cacheService.fetchQuestTemplate(recordName: $0, family: $1) },
                toRecord: { $0.toQuestTemplate(zoneID: $1).toRecord() }
            )
        case .profile: bridge(
                ProfileCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "profile",
                fetch: { cacheService.fetchProfile(recordName: $0, family: $1) },
                toRecord: { $0.toProfile(zoneID: $1).toRecord() }
            )
        case .family: bridgeFamily(name: name, zoneID: zoneID, cacheService: cacheService, expectedFamily: expectedFamily, expectedDatabase: expectedDatabase)
        case .ledgerEntry: bridge(
                LedgerEntryCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "ledger",
                fetch: { cacheService.fetchLedgerEntry(recordName: $0, family: $1) },
                toRecord: { $0.toLedgerEntry(zoneID: $1).toRecord() }
            )
        case .allowancePeriod: bridge(
                AllowancePeriodCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "allowance",
                fetch: { cacheService.fetchAllowancePeriod(recordName: $0, family: $1) },
                toRecord: { $0.toAllowancePeriod(zoneID: $1).toRecord() }
            )
        default: nil
        }
    }

    private static func resolveExtendedRecord(
        for type: CachedRecordType,
        name: String,
        zoneID: CKRecordZone.ID,
        cacheService: CacheService,
        expectedFamily: String,
        expectedDatabase: CKDatabase.Scope
    ) -> CKRecord? {
        switch type {
        case .achievement: bridge(
                AchievementCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "achievement",
                fetch: { cacheService.fetchAchievement(recordName: $0, family: $1) },
                toRecord: { $0.toAchievement(zoneID: $1).toRecord() }
            )
        case .profileAchievement: bridge(
                ProfileAchievementCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "profile achievement",
                fetch: { cacheService.fetchProfileAchievement(recordName: $0, family: $1) },
                toRecord: { $0.toProfileAchievement(zoneID: $1).toRecord() }
            )
        case .notificationPreference: bridge(
                NotificationPreferenceCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "notification pref",
                fetch: { cacheService.fetchNotificationPreference(recordName: $0, family: $1) },
                toRecord: { $0.toNotificationPreference(zoneID: $1).toRecord() }
            )
        case .gemLedger: bridge(
                GemLedgerCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "gem ledger",
                fetch: { cacheService.fetchGemLedger(recordName: $0, family: $1) },
                toRecord: { $0.toGemLedger(zoneID: $1).toRecord() }
            )
        case .rewardEvent: bridge(
                RewardEventCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "reward event",
                fetch: { cacheService.fetchRewardEvent(recordName: $0, family: $1) },
                toRecord: { $0.toRewardEvent(zoneID: $1).toRecord() }
            )
        case .goal: bridge(
                GoalCache.self,
                name: name,
                zoneID: zoneID,
                expectedFamily: expectedFamily,
                expectedDatabase: expectedDatabase,
                entity: "goal",
                fetch: { cacheService.fetchGoal(recordName: $0, family: $1) },
                toRecord: { $0.toGoal(zoneID: $1).toRecord() }
            )
        default: nil
        }
    }

    /// WHY triple seam: outbound rejections keep pending saves, so expected-vs-persisted
    /// family/zone/scope stays in one diagnostic for retry triage without widening pass criteria.
    private static func recordValidationFailure(
        entity: String,
        name: String,
        expectedFamily: String,
        expectedZoneID: CKRecordZone.ID,
        expectedScope: CKDatabase.Scope,
        persistedFamily: String,
        persistedZone: String?,
        persistedScope: String?
    ) {
        let persistedZoneLabel = persistedZone ?? "nil"
        let persistedScopeLabel = persistedScope ?? "nil"
        lastValidationFailureDiagnostic = "RecordBridge validation failed entity=\(entity) record=\(name)"
            + " expected family=\(expectedFamily) zone=\(expectedZoneID.zoneName) scope=\(expectedScope)"
            + " got family=\(persistedFamily) zone=\(persistedZoneLabel) scope=\(persistedScopeLabel)"
        logger.warning(
            """
            RecordBridge validation failed entity=\(entity, privacy: .public) record=\(name, privacy: .private) \
            expected family=\(expectedFamily, privacy: .private) zone=\(expectedZoneID.zoneName, privacy: .private) \
            scope=\(String(describing: expectedScope), privacy: .public) \
            got family=\(persistedFamily, privacy: .private) zone=\(persistedZoneLabel, privacy: .private) \
            scope=\(persistedScopeLabel, privacy: .public)
            """
        )
    }

    private static func validateScopedRecord(
        _ cache: some FamilyScopedCache,
        expectedFamily: String,
        expectedDatabaseScope: CKDatabase.Scope,
        expectedZoneID: CKRecordZone.ID,
        entity: String,
        name: String
    ) -> Bool {
        if cache.familyRecordName != expectedFamily {
            recordValidationFailure(
                entity: entity,
                name: name,
                expectedFamily: expectedFamily,
                expectedZoneID: expectedZoneID,
                expectedScope: expectedDatabaseScope,
                persistedFamily: cache.familyRecordName,
                persistedZone: cache.sourceZoneName,
                persistedScope: cache.sourceDatabaseScope
            )
            return false
        }
        // WHY zone-is-partition: same family in another zone must not bridge.
        if cache.sourceZoneName != expectedZoneID.zoneName {
            recordValidationFailure(
                entity: entity,
                name: name,
                expectedFamily: expectedFamily,
                expectedZoneID: expectedZoneID,
                expectedScope: expectedDatabaseScope,
                persistedFamily: cache.familyRecordName,
                persistedZone: cache.sourceZoneName,
                persistedScope: cache.sourceDatabaseScope
            )
            return false
        }
        if cache.validatedDatabaseScope(expectedScope: expectedDatabaseScope) == nil {
            let isFamilyZoneMatch = cache.sourceZoneName == expectedZoneID.zoneName
            let persisted = cache.sourceDatabaseScope ?? "nil"
            if isFamilyZoneMatch, persisted == "private",
               expectedDatabaseScope == .shared, entity == "completion"
            {
                logger.warning(
                    "RecordBridge database scope mismatch for \(entity) \(name) "
                        + "expected \(String(describing: expectedDatabaseScope)) got \(persisted) "
                        + "— family and zone match verified, allowing bridge for pending-review stall recovery",
                    family: expectedFamily,
                    zone: expectedZoneID.zoneName
                )
                return true
            }
            recordValidationFailure(
                entity: entity,
                name: name,
                expectedFamily: expectedFamily,
                expectedZoneID: expectedZoneID,
                expectedScope: expectedDatabaseScope,
                persistedFamily: cache.familyRecordName,
                persistedZone: cache.sourceZoneName,
                persistedScope: cache.sourceDatabaseScope
            )
            return false
        }
        return true
    }

    private static func bridge<T: FamilyScopedCache & CacheMergeable>(
        _: T.Type,
        name: String,
        zoneID: CKRecordZone.ID,
        expectedFamily: String,
        expectedDatabase: CKDatabase.Scope,
        entity: String,
        fetch: (String, String) -> T?,
        toRecord: (T, CKRecordZone.ID) -> CKRecord
    ) -> CKRecord? {
        guard let cache = fetch(name, expectedFamily), validateScopedRecord(
            cache,
            expectedFamily: expectedFamily,
            expectedDatabaseScope: expectedDatabase,
            expectedZoneID: zoneID,
            entity: entity,
            name: name
        )
        else { return nil }
        return toRecord(cache, zoneID)
    }

    private static func bridgeFamily(name: String, zoneID: CKRecordZone.ID, cacheService: CacheService, expectedFamily: String, expectedDatabase: CKDatabase.Scope) -> CKRecord? {
        guard let cache = cacheService.fetchFamily(recordName: name) else { return nil }
        if cache.recordName != expectedFamily {
            recordValidationFailure(
                entity: "family",
                name: name,
                expectedFamily: expectedFamily,
                expectedZoneID: zoneID,
                expectedScope: expectedDatabase,
                persistedFamily: cache.recordName,
                persistedZone: cache.sourceZoneName,
                persistedScope: cache.sourceDatabaseScope
            )
            return nil
        }
        // WHY zone-is-partition: same family in another zone must not bridge.
        if cache.sourceZoneName != zoneID.zoneName {
            recordValidationFailure(
                entity: "family",
                name: name,
                expectedFamily: expectedFamily,
                expectedZoneID: zoneID,
                expectedScope: expectedDatabase,
                persistedFamily: cache.recordName,
                persistedZone: cache.sourceZoneName,
                persistedScope: cache.sourceDatabaseScope
            )
            return nil
        }
        if cache.validatedDatabaseScope(expectedScope: expectedDatabase) == nil {
            recordValidationFailure(
                entity: "family",
                name: name,
                expectedFamily: expectedFamily,
                expectedZoneID: zoneID,
                expectedScope: expectedDatabase,
                persistedFamily: cache.recordName,
                persistedZone: cache.sourceZoneName,
                persistedScope: cache.sourceDatabaseScope
            )
            return nil
        }
        // WHY clean slate: family bridge success must not retain a prior row's triple.
        lastValidationFailureDiagnostic = nil
        return cache.toFamily(zoneID: zoneID).toRecord()
    }

    private static let managedFieldKeysByType: [String: Set<String>] = [
        // WHY server stamps creator: unmanaged anchor preserves server value on both outbound paths, never fabricates.
        Family.recordType: Family.managedFieldKeys,
        Profile.recordType: Profile.managedFieldKeys,
        QuestTemplate.recordType: QuestTemplate.managedFieldKeys,
        Quest.recordType: Quest.managedFieldKeys,
        QuestCompletion.recordType: QuestCompletion.managedFieldKeys,
        AllowancePeriod.recordType: AllowancePeriod.managedFieldKeys,
        LedgerEntry.recordType: LedgerEntry.managedFieldKeys,
        Achievement.recordType: Achievement.managedFieldKeys,
        ProfileAchievement.recordType: ProfileAchievement.managedFieldKeys,
        NotificationPreference.recordType: NotificationPreference.managedFieldKeys,
        RewardEvent.recordType: RewardEvent.managedFieldKeys,
        GemLedger.recordType: GemLedger.managedFieldKeys,
        Goal.recordType: Goal.managedFieldKeys
    ]

    private static func prepareRecord(_ record: CKRecord, in zoneID: CKRecordZone.ID) -> CKRecord {
        if record.recordType != Family.recordType {
            if let familyRef = record["family"] as? CKRecord.Reference {
                let parentID = CKRecord.ID(recordName: familyRef.recordID.recordName, zoneID: zoneID)
                record.parent = CKRecord.Reference(recordID: parentID, action: .none)
            } else if let parent = record.parent {
                let parentID = CKRecord.ID(recordName: parent.recordID.recordName, zoneID: zoneID)
                record.parent = CKRecord.Reference(recordID: parentID, action: .none)
            }
        }

        // Explicitly clear omitted managed fields so CloudKit deletes them from the server record
        if let managedKeys = managedFieldKeysByType[record.recordType] {
            let presentKeys = Set(record.allKeys())
            for key in managedKeys where !presentKeys.contains(key) {
                record[key] = nil
            }
        }

        return record
    }
}
