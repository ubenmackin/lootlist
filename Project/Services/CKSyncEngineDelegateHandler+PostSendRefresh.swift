//
//  CKSyncEngineDelegateHandler+PostSendRefresh.swift
//  LootList
//
//  Created by Ben Mackin on 12/07/26.
//

import CloudKit
import Foundation
import os

@MainActor
extension CKSyncEngineDelegateHandler {
    /// WHY primitive inputs: the engine's sent-changes payload exposes no public initializer,
    /// so the saved-record handling lives here where both the engine event and the DEBUG test
    /// seam can drive it.
    func processSavedRecordSaves(_ savedRecords: [CKRecord]) {
        for savedRecord in savedRecords {
            coordinator?.clearRetryState(for: savedRecord.recordID)
        }
    }

    func checkSentTransferSkew(
        _ sentEvent: CKSyncEngine.Event.SentRecordZoneChanges,
        activeFamily: String
    ) {
        for savedRecord in sentEvent.savedRecords where savedRecord.recordType == LedgerEntry.recordType {
            guard let source = savedRecord["source"] as? String, LedgerSource(rawValue: source) == .transfer else { continue }
            let localDate: Date? = (savedRecord["date"] as? Date) ?? cacheService?.fetchLedgerEntry(recordName: savedRecord.recordID.recordName, family: activeFamily)?.date
            guard let localDate else { continue }
            let serverDate: Date? = savedRecord.creationDate ?? {
                let data = savedRecord.encodedSystemFields
                guard !data.isEmpty else { return nil }
                do {
                    return try NSKeyedUnarchiver.unarchivedObject(ofClass: CKRecord.self, from: data)?.creationDate
                } catch {
                    logger.warning("CKRecord systemFields decode failed for \(savedRecord.recordID.recordName, privacy: .private): \(error, privacy: .private)")
                    return nil
                }
            }()
            guard let serverDate else { continue }
            WeekMath.logTransferSkewIfNeeded(localDate: localDate, serverDate: serverDate)
        }
    }

    func refreshSentSystemFields(
        _ sentEvent: CKSyncEngine.Event.SentRecordZoneChanges,
        activeFamily: String
    ) async {
        let refreshes = PostSendRefreshHelper.makeRefreshes(from: sentEvent.savedRecords, logger: logger)
        let writer = backgroundCache ?? appState?.backgroundCacheActor ?? cacheService?.backgroundWriter
        if let writer {
            let outcome = await writer.updateSystemFields(refreshes, familyRecordName: activeFamily)
            await cacheService?.flushBackgroundChangesToMainContext()
            switch outcome {
            case .updated:
                coordinator?.noteChangesProcessed()
            case .noMatches:
                // WHY main-context re-resolve: a background miss would strand changeTag nil and flap pending 1 again.
                for refresh in refreshes {
                    logger
                        .warning(
                            """
                            Post-send refresh missed in background context for \(refresh.recordName, privacy: .private) \
                            type=\(refresh.type.rawValue, privacy: .public) family=\(activeFamily, privacy: .private) \
                            — retrying on main context
                            """
                        )
                }
                await resolveSentRefreshOnMainContext(refreshes: refreshes, activeFamily: activeFamily)
            case .saveFailed:
                logger.error("Post-send system-field refresh failed to commit for \(refreshes.count, privacy: .private) record(s)")
                coordinator?.noteCacheWriteFailure()
            }
        } else {
            let outcome = cacheService?.updateSystemFieldsOnMainActor(refreshes, familyRecordName: activeFamily) ?? .noMatches
            switch outcome {
            case .updated:
                coordinator?.noteChangesProcessed()
            case .noMatches:
                for refresh in refreshes {
                    logger
                        .warning(
                            """
                            Post-send refresh found no cached row for \(refresh.recordName, privacy: .private) \
                            type=\(refresh.type.rawValue, privacy: .public) family=\(activeFamily, privacy: .private)
                            """
                        )
                }
            case .saveFailed:
                logger.error("Post-send system-field refresh failed to commit for \(refreshes.count, privacy: .private) record(s)")
                coordinator?.noteCacheWriteFailure()
            }
        }
    }

    /// WHY second chance: the background context may not yet see the just-written row, so the main context re-resolves before success.
    private func resolveSentRefreshOnMainContext(refreshes: [SystemFieldRefresh], activeFamily: String) async {
        let outcome = cacheService?.updateSystemFieldsOnMainActor(refreshes, familyRecordName: activeFamily) ?? .noMatches
        switch outcome {
        case .updated:
            coordinator?.noteChangesProcessed()
        case .noMatches:
            for refresh in refreshes {
                logger
                    .warning(
                        """
                        Post-send refresh still missing after main-context retry for \(refresh.recordName, privacy: .private) \
                        type=\(refresh.type.rawValue, privacy: .public) family=\(activeFamily, privacy: .private)
                        """
                    )
            }
        case .saveFailed:
            logger.error("Post-send system-field refresh failed to commit for \(refreshes.count, privacy: .private) record(s)")
            coordinator?.noteCacheWriteFailure()
        }
    }

    /// WHY named stall: the next pass reads recordName plus type instead of an anonymous pending count.
    func stuckRecordTypeName(recordName: String, family: String) -> String {
        guard let cacheService else { return "unknown" }
        if cacheService.fetchQuest(recordName: recordName, family: family) != nil {
            return CachedRecordType.quest.rawValue
        }
        if cacheService.fetchQuestTemplate(recordName: recordName, family: family) != nil {
            return CachedRecordType.questTemplate.rawValue
        }
        if cacheService.fetchGoal(recordName: recordName, family: family) != nil {
            return CachedRecordType.goal.rawValue
        }
        if cacheService.fetchQuestCompletion(recordName: recordName, family: family) != nil {
            return CachedRecordType.questCompletion.rawValue
        }
        if cacheService.fetchLedgerEntry(recordName: recordName, family: family) != nil {
            return CachedRecordType.ledgerEntry.rawValue
        }
        if cacheService.fetchProfile(recordName: recordName, family: family) != nil {
            return CachedRecordType.profile.rawValue
        }
        if cacheService.fetchAllowancePeriod(recordName: recordName, family: family) != nil {
            return CachedRecordType.allowancePeriod.rawValue
        }
        if cacheService.fetchAchievement(recordName: recordName, family: family) != nil {
            return CachedRecordType.achievement.rawValue
        }
        if cacheService.fetchProfileAchievement(recordName: recordName, family: family) != nil {
            return CachedRecordType.profileAchievement.rawValue
        }
        if cacheService.fetchNotificationPreference(recordName: recordName, family: family) != nil {
            return CachedRecordType.notificationPreference.rawValue
        }
        if cacheService.fetchGemLedger(recordName: recordName, family: family) != nil {
            return CachedRecordType.gemLedger.rawValue
        }
        if cacheService.fetchRewardEvent(recordName: recordName, family: family) != nil {
            return CachedRecordType.rewardEvent.rawValue
        }
        if cacheService.fetchFamily(recordName: recordName) != nil {
            return CachedRecordType.family.rawValue
        }
        return "unknown"
    }
}

/// WHY single builder: refresh descriptor mapping stays in one place so send-success and retry paths share the same shape.
struct PostSendRefreshHelper: Sendable {
    static func makeRefreshes(from savedRecords: [CKRecord], logger: Logger) -> [SystemFieldRefresh] {
        savedRecords.compactMap { savedRecord -> SystemFieldRefresh? in
            guard let type = CachedRecordType.recordType(for: savedRecord.recordType) else {
                logger.debug("Skipping sent saved record with unmappable type: \(savedRecord.recordType, privacy: .public)")
                return nil
            }
            return SystemFieldRefresh(
                recordName: savedRecord.recordID.recordName,
                type: type,
                changeTag: savedRecord.recordChangeTag,
                encodedSystemFields: savedRecord.encodedSystemFields,
                lastSyncedXP: type == .profile ? (savedRecord["xp"] as? Int) : nil
            )
        }
    }
}
