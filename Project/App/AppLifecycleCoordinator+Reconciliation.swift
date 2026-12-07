//
//  AppLifecycleCoordinator+Reconciliation.swift
//  LootList
//
//  Created by Ben Mackin on 8/17/26.
//

import CloudKit
import Foundation
import os

// MARK: - Snapshot & Cache Reconciliation

@MainActor
extension AppLifecycleCoordinator {
    struct FamilySnapshot: Sendable {
        let inboundRecords: [CKRecord]
        let validRecordNamesByType: [CachedRecordType: Set<String>]
        let isEmpty: Bool
    }

    struct SnapshotPartition: Sendable {
        let type: CachedRecordType
        let records: [CKRecord]
        let names: Set<String>
    }

    static func fetchSnapshot(
        for recordType: CachedRecordType,
        cloudKit: any CloudKitServiceProtocol,
        familyRecordName: String,
        zoneName: String,
        ownerName: String,
        isOwner: Bool
    ) async throws -> SnapshotPartition {
        let zid = CKRecordZone.ID(zoneName: zoneName, ownerName: ownerName)
        let db = cloudKit.database(isOwner: isOwner)
        switch recordType {
        case .quest:
            return try await fetchAndBridge(Quest.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .ledgerEntry:
            return try await fetchAndBridge(LedgerEntry.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .questCompletion:
            return try await fetchAndBridge(QuestCompletion.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .allowancePeriod:
            return try await fetchAndBridge(AllowancePeriod.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .goal:
            return try await fetchAndBridge(Goal.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .profile:
            return try await fetchAndBridge(Profile.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .questTemplate:
            return try await fetchAndBridge(QuestTemplate.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .family:
            return try await fetchAndBridge(Family.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .achievement:
            return try await fetchAndBridge(Achievement.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .profileAchievement:
            return try await fetchAndBridge(ProfileAchievement.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .notificationPreference:
            return try await fetchAndBridge(NotificationPreference.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .gemLedger:
            return try await fetchAndBridge(GemLedger.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        case .rewardEvent:
            return try await fetchAndBridge(RewardEvent.self, familyRecordName: familyRecordName, zid: zid, db: db, cloudKit: cloudKit)
        }
    }

    private static func fetchAndBridge<T: CloudKitRecord>(_: T.Type, familyRecordName: String, zid: CKRecordZone.ID, db: CKDatabase?,
                                                          cloudKit: any CloudKitServiceProtocol) async throws -> SnapshotPartition
    {
        let familyID = CKRecord.ID(recordName: familyRecordName, zoneID: zid)
        let predicate: NSPredicate
        if T.recordType == Family.recordType {
            predicate = NSPredicate(format: "recordID == %@", familyID)
        } else {
            let familyRef = CKRecord.Reference(recordID: familyID, action: .none)
            predicate = NSPredicate(format: "family == %@", familyRef)
        }
        let models = try await cloudKit.query(T.self, predicate: predicate, in: zid, sortDescriptors: nil, using: db)
        let records = models.map { $0.toRecord() }
        guard let cachedType = CachedRecordType.recordType(for: T.recordType) else {
            throw CloudKitServiceError.underlying("Unknown record type \(T.recordType)")
        }
        return SnapshotPartition(type: cachedType, records: records, names: Set(records.map(\.recordID.recordName)))
    }

    private func fetchFamilySnapshot(family: Family, zoneID: CKRecordZone.ID, isOwner: Bool) async -> FamilySnapshot {
        let familyRecordName = family.id.recordName
        let zoneName = zoneID.zoneName
        let ownerName = zoneID.ownerName
        let isOwnerCopy = isOwner
        let service = cloudKitService
        let snapshotLogger = logger

        var inboundRecords: [CKRecord] = []
        inboundRecords.reserveCapacity(256)
        var validRecordNamesByType: [CachedRecordType: Set<String>] = [:]

        let recordTypes: [CachedRecordType] = [
            .quest, .ledgerEntry, .questCompletion, .allowancePeriod,
            .goal, .profile, .questTemplate, .family,
            .achievement, .profileAchievement, .notificationPreference,
            .gemLedger, .rewardEvent
        ]

        await withTaskGroup(of: SnapshotPartition?.self) { group in
            for type in recordTypes {
                group.addTask {
                    do {
                        return try await Self.fetchSnapshot(
                            for: type,
                            cloudKit: service,
                            familyRecordName: familyRecordName,
                            zoneName: zoneName,
                            ownerName: ownerName,
                            isOwner: isOwnerCopy
                        )
                    } catch {
                        snapshotLogger.warning(
                            "Snapshot fetch failed for \(type.rawValue): \(error.localizedDescription)",
                            family: familyRecordName,
                            zone: zoneName
                        )
                        return nil
                    }
                }
            }

            for await partition in group {
                guard let partition else { continue }
                inboundRecords.append(contentsOf: partition.records)
                validRecordNamesByType[partition.type] = partition.names
            }
        }

        let isEmpty = validRecordNamesByType.values.allSatisfy(\.isEmpty)

        return FamilySnapshot(
            inboundRecords: inboundRecords,
            validRecordNamesByType: validRecordNamesByType,
            isEmpty: isEmpty
        )
    }

    // WHY: deferred quest expiry (paid-week incomplete would mis-expire) retries automatically on next reconcile — stale allowancePeriod freshness forces re-query, no extra retry logic.
    func reconcileCacheFromCloudKit(forceSnapshot: Bool = false) async {
        guard let appState,
              let family = appState.family,
              let zoneID = appState.familyZoneID
        else {
            return
        }

        let isOwner = ActiveFamilyScopeGuard.resolvedIsOwner(appState: appState)
        let targetScope: CKDatabase.Scope = DatabaseScopeResolver.scope(isOwner: isOwner)
        let familyRecordName = family.id.recordName
        if await takeDeltaFastPath(
            forceSnapshot: forceSnapshot,
            appState: appState,
            family: family,
            zoneID: zoneID,
            familyRecordName: familyRecordName,
            targetScope: targetScope
        ) {
            return
        }

        let snapshotStart = Date()
        let snapshot = await fetchFamilySnapshot(family: family, zoneID: zoneID, isOwner: isOwner)
        logger.info("Family snapshot fetched \(snapshot.inboundRecords.count) records in \(Date().timeIntervalSince(snapshotStart))s")

        guard !snapshot.isEmpty else {
            logger.warning(
                "Cache reconciliation aborted: empty snapshot — pruning skipped to preserve pending rows",
                family: family.id.recordName,
                zone: zoneID.zoneName
            )
            return
        }

        guard await applySnapshot(snapshot, isOwner: isOwner, targetScope: targetScope, appState: appState, family: family, zoneID: zoneID) else {
            return
        }
        noteSnapshotCompletion()
        await enqueueUnsyncedLocalRecords(family: family, zoneID: zoneID)
    }

    private func takeDeltaFastPath(
        forceSnapshot: Bool,
        appState: AppState,
        family: Family,
        zoneID: CKRecordZone.ID,
        familyRecordName: String,
        targetScope: CKDatabase.Scope
    ) async -> Bool {
        guard !forceSnapshot, !hasPendingBufferOverflow(), syncGate.hasCompletedInitialBootstrap, let cache = appState.cacheService else { return false }
        // WHY delta-first: hydrated cache already reflects server state via engine deltas, so skip the snapshot query set.
        guard isSnapshotSkippable(cache: cache, familyRecordName: familyRecordName, targetScope: targetScope) else {
            return false
        }
        logger.info("Skipping full snapshot: cache authoritative")
        noteSnapshotCompletion()
        await enqueueUnsyncedLocalRecords(family: family, zoneID: zoneID)
        return true
    }

    private func hasPendingBufferOverflow() -> Bool {
        (syncCoordinator as? CKSyncEngineCoordinator)?.pendingBufferOverflowed ?? false
    }

    private func isSnapshotSkippable(cache: CacheService, familyRecordName: String, targetScope: CKDatabase.Scope) -> Bool {
        !CachedRecordType.allCases.contains {
            !cache.isCacheAuthoritative(familyRecordName: familyRecordName, type: $0, scope: targetScope)
        }
    }

    private func noteSnapshotCompletion() {
        if let concrete = syncCoordinator as? CKSyncEngineCoordinator {
            concrete.notePushReceived()
        }
    }

    private func cleanTypes(
        succeededTypes: Set<CachedRecordType>,
        failedTypes: Set<CachedRecordType>,
        committedTypes: Set<CachedRecordType>,
        snapshot: FamilySnapshot
    ) -> Set<CachedRecordType> {
        // WHY committed-only: zero-row types stay stale unless the server snapshot was empty.
        let emptyTypes = Set(snapshot.validRecordNamesByType.filter(\.value.isEmpty).keys)
        return succeededTypes.subtracting(failedTypes).intersection(committedTypes.union(emptyTypes))
    }

    private func applySnapshot(
        _ snapshot: FamilySnapshot,
        isOwner: Bool,
        targetScope: CKDatabase.Scope,
        appState: AppState,
        family: Family,
        zoneID: CKRecordZone.ID
    ) async -> Bool {
        let succeededTypes = Set(snapshot.validRecordNamesByType.keys)
        if !isOwner, let backgroundCache = appState.backgroundCacheActor {
            return await applyParticipantSnapshot(snapshot, succeededTypes: succeededTypes, appState: appState, family: family, zoneID: zoneID, backgroundCache: backgroundCache)
        }
        if let concrete = syncCoordinator as? CKSyncEngineCoordinator {
            await applyOwnerSnapshot(concrete, snapshot: snapshot, succeededTypes: succeededTypes, targetScope: targetScope, zoneID: zoneID)
            return true
        }
        if let sharedHandler = AppDependencies.shared?.syncEngineDelegateHandler {
            // WHY single stack: shared handler keeps snapshot writes on ingest().
            await applySharedSnapshot(
                sharedHandler,
                snapshot: snapshot,
                succeededTypes: succeededTypes,
                targetScope: targetScope,
                appState: appState,
                family: family,
                zoneID: zoneID
            )
        }
        return true
    }

    private func applyParticipantSnapshot(
        _ snapshot: FamilySnapshot,
        succeededTypes: Set<CachedRecordType>,
        appState: AppState,
        family: Family,
        zoneID: CKRecordZone.ID,
        backgroundCache: BackgroundCacheActor
    ) async -> Bool {
        // WHY effective-week denominator: child hub filters by viewer-plus-family effective week,
        // so reconciliation uses the same PayoutDayResolver week for server-authoritative current-week quests.
        let effectivePayoutDay: PayoutDay = {
            if let cache = appState.cacheService,
               let familyName = appState.family?.id.recordName
            {
                let profileName = appState.currentProfile?.id.recordName
                let viewerRow: ProfileCache? = profileName.flatMap { cache.fetchProfile(recordName: $0, family: familyName) }
                let familyRow: FamilyCache? = cache.fetchFamily(recordName: familyName)
                if viewerRow != nil || familyRow != nil {
                    return PayoutDayResolver.resolved(for: viewerRow, family: familyRow)
                }
            }
            return appState.resolvedPayoutDay
        }()
        let weekRange = WeekMath.range(for: Date(), payoutDay: effectivePayoutDay).range
        let currentWeekServerQuestCount = snapshot.inboundRecords.filter { record in
            guard record.recordType == Quest.recordType,
                  let weekOf = record["weekOf"] as? Date
            else { return false }
            return WeekMath.isQuestInCurrentWeek(weekOf, range: weekRange)
        }.count
        logger
            .info(
                "Participant snapshot denominator \(snapshot.inboundRecords.count) records (\(currentWeekServerQuestCount) current-week quests) payoutDay=\(effectivePayoutDay.rawValue)"
            )

        // WHY stay-stale over empty: a failed quest partition must not prune local quests.
        var validForReconcile = snapshot.validRecordNamesByType
        let questFetchFailed = !succeededTypes.contains(.quest)
        if questFetchFailed {
            logger.warning(
                "Participant quest partition fetch failed — preserving local quests stay-stale",
                family: family.id.recordName,
                zone: zoneID.zoneName
            )
            if let cache = appState.cacheService {
                let localNames = Set(cache.fetchQuests(family: family.id.recordName).map(\.recordName))
                if !localNames.isEmpty {
                    validForReconcile[.quest] = localNames
                }
            }
        }
        guard let outcome = await backgroundCache.reconcileParticipantSet(
            records: snapshot.inboundRecords,
            validRecordNamesByType: validForReconcile,
            familyRecordName: family.id.recordName,
            databaseScope: .shared,
            zoneID: zoneID
        )
        else { return false }

        guard outcome.commitSucceeded else {
            logger.error(
                "Participant cache reconciliation commit failed; \(outcome.recordCount) record(s) left for the next pass",
                family: family.id.recordName,
                zone: zoneID.zoneName
            )
            return true
        }
        if outcome.parseFailures > 0 {
            logger.warning(
                "Participant cache reconciliation dropped \(outcome.parseFailures) unparseable record(s)",
                family: family.id.recordName,
                zone: zoneID.zoneName
            )
        }
        // WHY: failed types stay stale so the next pass re-fetches only them while clean types render fresh.
        // WHY committed-only quest freshness: quest stamps only when server rows committed, never on empty alone.
        // WHY current-week denominator: server-authoritative current-week quests gate quest freshness.
        var clean = cleanTypes(
            succeededTypes: succeededTypes,
            failedTypes: outcome.failedTypes.union(questFetchFailed ? [.quest] : []),
            committedTypes: outcome.committedTypes,
            snapshot: snapshot
        )
        if !outcome.committedTypes.contains(.quest) {
            clean.remove(.quest)
        }
        if currentWeekServerQuestCount == 0 {
            clean.remove(.quest)
        }
        stampParticipantCleanTypes(clean, appState: appState, familyRecordName: family.id.recordName)
        return true
    }

    private func stampParticipantCleanTypes(_ cleanTypes: Set<CachedRecordType>, appState: AppState, familyRecordName: String) {
        if let concrete = syncCoordinator as? CKSyncEngineCoordinator {
            concrete.stampFreshness(for: cleanTypes, scopes: [.shared])
        } else if let cacheService = appState.cacheService {
            // WHY: guarded stamps keep preview instances from promoting stale rows to fresh.
            cacheService.stampCacheWatermarks(for: cleanTypes, scope: .shared, familyRecordName: familyRecordName)
        }
    }

    private func applyOwnerSnapshot(
        _ concrete: CKSyncEngineCoordinator,
        snapshot: FamilySnapshot,
        succeededTypes: Set<CachedRecordType>,
        targetScope: CKDatabase.Scope,
        zoneID: CKRecordZone.ID
    ) async {
        let outcome = await concrete.delegateHandler.handleIncomingRecordsDirectly(
            snapshot.inboundRecords,
            databaseScope: targetScope,
            zoneID: zoneID
        )
        // WHY: a nil outcome means the ingest guard dropped the batch, so no type may stamp fresh.
        guard let outcome, outcome.didCommit else { return }
        let clean = cleanTypes(
            succeededTypes: succeededTypes,
            failedTypes: outcome.failedTypes,
            committedTypes: outcome.committedTypes,
            snapshot: snapshot
        )
        concrete.stampFreshness(for: clean, scopes: [targetScope])
    }

    private func applySharedSnapshot(
        _ sharedHandler: CKSyncEngineDelegateHandler,
        snapshot: FamilySnapshot,
        succeededTypes: Set<CachedRecordType>,
        targetScope: CKDatabase.Scope,
        appState: AppState,
        family: Family,
        zoneID: CKRecordZone.ID
    ) async {
        let outcome = await sharedHandler.handleIncomingRecordsDirectly(
            snapshot.inboundRecords,
            databaseScope: targetScope,
            zoneID: zoneID
        )
        // WHY: a nil outcome means the ingest guard dropped the batch, so no type may stamp fresh.
        guard let outcome, outcome.didCommit else { return }
        let clean = cleanTypes(
            succeededTypes: succeededTypes,
            failedTypes: outcome.failedTypes,
            committedTypes: outcome.committedTypes,
            snapshot: snapshot
        )
        guard let cacheService = appState.cacheService else { return }
        cacheService.stampCacheWatermarks(for: clean, scope: targetScope, familyRecordName: family.id.recordName)
    }

    /// Client→server re-enqueue for locally-created rows that missed their
    /// initial CloudKit upload, plus evicted buffered writes whose row still
    /// exists in cache (including already-synced rows the never-synced scan
    /// cannot see). Evicted buffered deletes are re-issued as deletes so a
    /// locally absent row never resurrects the removed record. Sanctioned
    /// exception to the ingest() contract:
    /// ARCHITECTURE §4 requires every server→cache write to ride
    /// `ingest()` (except the participant reconciliation door and pre-session
    /// FamilyService mirrors). This path never writes server payloads into
    /// cache — it synthesizes CKRecord.IDs for local→server enqueues only, so
    /// the single-ingest invariant for inbound records is preserved.
    ///
    /// Fetch runs off-MainActor on BackgroundCacheActor under
    /// SerialMutationQueue so the scan cannot interleave with reconciliation
    /// commits or payout transactions. Enqueue is linearized through the same
    /// queue and uses deterministic recordName ordering with a 50-item paging
    /// cap; overflow is truncated deterministically from the sorted tail and
    /// picked up on the next debounce window. Deterministic IDs (contrib-*, purchase-*,
    /// interest-*, match-*, transfer-*, payout-*, rt-*, reward-*, import-*, plus stable quest/template
    /// recordNames) ensure CloudKit dedupes re-enqueued saves across devices.
    func enqueueUnsyncedLocalRecords(family: Family, zoneID: CKRecordZone.ID) async {
        let now = Date()
        let shouldProceed: Bool = syncGate.consumeUnsyncedTrigger(now: now)
        guard shouldProceed else {
            logger.debug("Unsynced re-enqueue throttled: within debounce window")
            return
        }

        guard let backgroundCache = appState?.backgroundCacheActor,
              let coordinator = syncCoordinator as? CKSyncEngineCoordinator
        else { return }

        let familyName = family.id.recordName
        let scan = await backgroundCache.fetchPendingRecordIDs(
            familyRecordName: familyName,
            zoneID: zoneID,
            trackedDroppedIdentities: coordinator.unresolvedBufferOverflowIdentities
        )

        var idsToEnqueue: [CKRecord.ID] = []
        let enqueueLimit = 50
        if !scan.recordIDsToEnqueue.isEmpty {
            // Deterministic ordering so the paging cap slices a stable prefix.
            var sortedIDs = scan.recordIDsToEnqueue.sorted { $0.recordName < $1.recordName }

            if sortedIDs.count > enqueueLimit {
                logger.warning(
                    "Unsynced re-enqueue capped to \(enqueueLimit) (found \(sortedIDs.count)) — remainder will retry next window",
                    family: familyName,
                    zone: zoneID.zoneName
                )
                sortedIDs = Array(sortedIDs.prefix(enqueueLimit))
            }
            idsToEnqueue = sortedIDs

            // Batch enqueue resolves the owner anchor once and enqueues atomically
            // on the correct database scope. SerialMutationQueue linearization is
            // provided by the preceding BackgroundCacheActor.fetchPendingRecordIDs
            // scan (mutationQueue.write), so this batch cannot interleave with an
            // in-flight reconciliation commit or payout transaction.
            ActiveFamilyScopeGuard.batchEnqueueWithCorrectedOwner(
                coordinator,
                ids: idsToEnqueue,
                appState: appState,
                logger: logger,
                context: "AppLifecycleCoordinator.enqueueUnsyncedLocalRecords"
            )

            for id in idsToEnqueue {
                logger.log(
                    level: .info,
                    "Re-enqueuing unsynced local record '\(id.recordName, privacy: .private)' for CloudKit upload family=\(familyName, privacy: .private) zone=\(zoneID.zoneName, privacy: .private)"
                )
            }
        }

        var deleteIDsToEnqueue: [CKRecord.ID] = []
        if !scan.deleteRecordIDsToEnqueue.isEmpty {
            var sortedDeleteIDs = scan.deleteRecordIDsToEnqueue.sorted { $0.recordName < $1.recordName }
            if sortedDeleteIDs.count > enqueueLimit {
                logger.warning(
                    "Dropped-delete re-enqueue capped to \(enqueueLimit) (found \(sortedDeleteIDs.count)) — remainder will retry next window",
                    family: familyName,
                    zone: zoneID.zoneName
                )
                sortedDeleteIDs = Array(sortedDeleteIDs.prefix(enqueueLimit))
            }
            deleteIDsToEnqueue = sortedDeleteIDs

            // WHY delete-specific: a dropped delete whose cache row is already gone must be re-issued as a
            // delete; re-enqueuing it as a save would resurrect the record the user removed.
            for id in deleteIDsToEnqueue {
                ActiveFamilyScopeGuard.enqueueDeleteWithCorrectedOwner(
                    coordinator,
                    id: id,
                    appState: appState,
                    logger: logger,
                    context: "AppLifecycleCoordinator.enqueueUnsyncedLocalRecords.delete"
                )
                logger.log(
                    level: .info,
                    "Re-enqueuing dropped delete '\(id.recordName, privacy: .private)' family=\(familyName, privacy: .private) zone=\(zoneID.zoneName, privacy: .private)"
                )
            }
        }

        // WHY recovery gate: a dropped buffer identity clears only once the overflow scan hands it to an
        // active engine or proves its cache row is gone; deletes resolve only after being handed back as
        // deletes, and without an engine the batch only re-buffers, so those identities stay tracked. A
        // tracked delete superseded by a newer write clears regardless of engine state — re-issuing it would
        // destroy the re-created record.
        let isOwner = ActiveFamilyScopeGuard.resolvedIsOwner(appState: appState)
        let hasActiveEngine = coordinator.activeEngine(isOwner: isOwner) != nil
        coordinator.acknowledgeBufferOverflowRecovery(
            reenqueuedSaveRecordIDs: hasActiveEngine ? idsToEnqueue : [],
            reenqueuedDeleteRecordIDs: hasActiveEngine ? deleteIDsToEnqueue : [],
            confirmedDeletedSaveRecordIDs: scan.confirmedDeletedRecordIDs,
            supersededDeleteRecordIDs: scan.supersededDeleteRecordIDs
        )
    }
}
