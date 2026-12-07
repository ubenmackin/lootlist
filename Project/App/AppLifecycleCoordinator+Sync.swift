//
//  AppLifecycleCoordinator+Sync.swift
//  LootList
//
//  Created by Ben Mackin on 8/17/26.
//

import CloudKit
import Foundation
import os

// MARK: - Foreground, Manual & Push Sync

@MainActor
extension AppLifecycleCoordinator {
    /// Lightweight re-sync for scene activation.
    func performForegroundSync() async {
        guard tryEnterSync() else {
            let completed = syncGate.hasCompletedInitialBootstrap
            let phase = syncGate.phase
            logger.info("Foreground sync skipped: completed=\(completed), phase=\(String(describing: phase))")
            return
        }
        defer { exitPhase(.syncing) }

        logger.info("Starting foreground sync")
        await executeCoreSyncSequence()
        await evaluateTrophiesCatchup()
        await autoPayoutCoordinator?.processPendingPayoutsIfDue()
        let didScheduleForegroundPayout = payoutScheduler(appState?.family?.payoutDay ?? .sunday)
        if !didScheduleForegroundPayout {
            logger.warning("Foreground sync: payout scheduler failed")
        }
        await scheduleRolloverNudgeIfParent()
        logger.info("Foreground sync completed")
    }

    /// User-initiated manual sync.
    func performManualSync() async {
        guard tryEnterManualSync() else {
            let phase = syncGate.phase
            let manual = syncGate.isManualSyncing
            logger.info("Manual sync skipped: phase=\(String(describing: phase)), manualSyncing=\(manual)")
            return
        }
        defer { exitManualSync() }

        logger.info("Starting manual sync")
        if let concrete = syncCoordinator as? CKSyncEngineCoordinator,
           concrete.privateSyncEngine == nil, concrete.sharedSyncEngine == nil
        {
            concrete.initializeEngines()
        }
        await executeCoreSyncSequence(forceSnapshot: true)
        await evaluateTrophiesCatchup()
        logger.info("Manual sync completed")
    }

    /// Centralized early-payout entry point for views. Syncs first so settlement observes reconciled cache, then settles early under single-flight payout ordering.
    func requestEarlyPayout(
        heroRows: [ProfileCache],
        familyRow: FamilyCache?
    ) async -> (settled: Int, failed: [String]) {
        await performManualSync()
        // WHY settle on healed scope: snapshot may have corrected the owner flag, so payout targets the right database.
        healStaleOwnerFlag()
        guard let autoPayoutCoordinator else { return (0, []) }
        return await autoPayoutCoordinator.processEarlyPayout(heroRows: heroRows, familyRow: familyRow)
    }

    /// Owner-gated manual rollover for a missing current week. Syncs first so the
    /// carry-forward assign path observes reconciled cache, then mints missing
    /// current-week pairs plus settles due payouts, returning one tally for toast display.
    func requestForceRollover(now: Date = Date()) async -> RolloverOutcome {
        guard let appState,
              let family = appState.family,
              let currentProfile = appState.currentProfile,
              currentProfile.role.isParent
        else {
            logger.debug("Force rollover skipped: no parent session.")
            return RolloverOutcome(settled: 0, swept: 0, carried: 0, skipReason: .notParentOrNoFamily)
        }
        await executeCoreSyncSequence(forceSnapshot: true)
        // WHY settle on healed scope: snapshot may have corrected the owner flag, so carry targets the right database.
        healStaleOwnerFlag()
        guard let autoPayoutCoordinator else {
            logger.warning("Force rollover skipped: no payout coordinator")
            return RolloverOutcome(settled: 0, swept: 0, carried: 0, skipReason: .notParentOrNoFamily)
        }
        // WHY cache-derived roster: lifecycle owns no FamilyService, so heroes resolve from cache to reuse the single assign path.
        let zoneID = appState.familyZoneID ?? family.id.zoneID
        let heroCaches = appState.cacheService?.fetchProfiles(family: family.id.recordName).filter { $0.roleEnum == .hero && $0.isActive } ?? []
        let heroes = heroCaches.map { $0.toProfile(zoneID: zoneID) }
        let forced = await autoPayoutCoordinator.forceCarryForwardCurrentWeek(family: family, heroes: heroes, now: now)
        if forced.skipReason == .alreadyProcessing {
            return forced
        }
        let settlement = await autoPayoutCoordinator.processPendingPayoutsIfDue(now: now)
        // WHY combined tally: force mints missing weeks while settlement sweeps plus settles, so one toast reports both.
        let combinedSettled = settlement.settled
        let combinedSwept = settlement.swept
        let combinedCarried = forced.carried + settlement.carried
        if combinedSettled + combinedSwept + combinedCarried > 0 {
            return RolloverOutcome(settled: combinedSettled, swept: combinedSwept, carried: combinedCarried, skipReason: nil)
        }
        return RolloverOutcome(
            settled: combinedSettled,
            swept: combinedSwept,
            carried: combinedCarried,
            skipReason: settlement.skipReason ?? forced.skipReason
        )
    }

    /// WHY display-truth: stuck saves name the stall without promoting cache freshness.
    var stuckRecordDiagnostic: String? {
        (syncCoordinator as? CKSyncEngineCoordinator)?.lastStuckRecordDiagnostic
    }

    /// Re-registers subscriptions and re-runs migrations/payouts when the
    /// active family zone changes. Recovered authenticated sessions may complete
    /// this transition before initial bootstrap has been marked complete.
    func performFamilyZoneChange() async {
        let bootstrapIncomplete = !syncGate.hasCompletedInitialBootstrap
        // Hero recovery path: initial bootstrap paused at `detectedPreviousFamily` before authentication — the
        // subsequent `acceptDetectedFamily` sets `familyZoneID`/`.authenticated`.
        if bootstrapIncomplete {
            guard let appState,
                  appState.authStatus == .authenticated,
                  appState.family != nil,
                  appState.currentProfile != nil,
                  appState.familyZoneID != nil
            else {
                logger.info("Family zone change skipped: bootstrap not completed")
                return
            }
        }
        guard tryEnterZoneChange(allowBeforeBootstrap: bootstrapIncomplete) else {
            let completed = syncGate.hasCompletedInitialBootstrap
            let phase = syncGate.phase
            logger.info("Family zone change skipped: completed=\(completed), phase=\(String(describing: phase))")
            return
        }
        defer { exitPhase(.zoneChanging) }

        guard let appState,
              appState.authStatus == .authenticated,
              let zoneID = appState.familyZoneID,
              appState.family != nil,
              appState.currentProfile != nil,
              await initializeAndSyncActiveScope()
        else {
            return
        }

        await reconcileCacheFromCloudKit(forceSnapshot: true)
        healStaleOwnerFlag()

        let isOwner = ActiveFamilyScopeGuard.resolvedIsOwner(appState: appState)
        let db = cloudKitService.database(isOwner: isOwner)
        await appSyncCoordinator?.registerSubscriptions(for: zoneID, in: db)

        if let accountID = appState.currentProfile?.id.recordName ?? appState.family?.id.recordName,
           let familyRecordName = appState.family?.id.recordName
        {
            await dataMigrationsCoordinator?.runPendingMigrations(
                accountID: accountID,
                familyRecordName: familyRecordName
            )
        }

        await autoPayoutCoordinator?.processPendingPayoutsIfDue()
        let didScheduleZoneChangePayout = payoutScheduler(appState.family?.payoutDay ?? .sunday)
        if !didScheduleZoneChangePayout {
            logger.warning("Family zone change: payout scheduler failed")
        }
        await scheduleRolloverNudgeIfParent()

        // If this zone change completed the hero-recovery bootstrap, mark it done
        // so subsequent foreground/remote syncs are not permanently skipped.
        if !syncGate.hasCompletedInitialBootstrap {
            syncGate.markBootstrapComplete()
            logger.info("Family zone change completed initial bootstrap for recovered hero")
        }
    }

    /// Push-triggered sync stays fetch + send + reconcile only.
    func handleRemoteNotification() async {
        guard tryEnterSync() else {
            let completed = syncGate.hasCompletedInitialBootstrap
            let phase = syncGate.phase
            logger.info("Remote sync skipped: completed=\(completed), phase=\(String(describing: phase))")
            return
        }
        defer { exitPhase(.syncing) }

        // WHY: silent pushes run under a tight background budget — trophy catchup and
        // payouts defer to foreground/weekly refresh so push latency buys cache freshness, not jetsam risk.
        await executeCoreSyncSequence()
    }

    /// Centralized background task handler for weekly payout refresh.
    func handleWeeklyPayoutBackgroundRefresh() async -> Bool {
        // WHY sync-first: stale cache must heal before payout evaluation so due weeks settle in background.
        await executeCoreSyncSequence()
        let outcome = await autoPayoutCoordinator?.processPendingPayoutsIfDue()
        let payoutDay = appState?.family?.payoutDay ?? .sunday
        let didSchedule = payoutScheduler(payoutDay)
        await scheduleRolloverNudgeIfParent()
        lastBackgroundRolloverAt = Date()
        if !didSchedule {
            lastBackgroundRolloverStatus = "failed scheduler"
            logger.warning("Background payout refresh failed: failed scheduler")
            return didSchedule
        }
        // WHY skip-typed: zero work is ok with nil reason, so only a proven gate maps to skipped.
        if let skipReason = outcome?.skipReason {
            lastBackgroundRolloverStatus = "skipped \(skipReason.rawValue)"
            logger.warning("Background payout refresh skipped: skipped \(skipReason.rawValue)")
            return didSchedule
        }
        let settled = outcome?.settled ?? 0
        let swept = outcome?.swept ?? 0
        let carried = outcome?.carried ?? 0
        lastBackgroundRolloverStatus = "ok settled=\(settled) swept=\(swept) carried=\(carried)"
        logger.info("Background payout refresh ok: ok settled=\(settled) swept=\(swept) carried=\(carried)")
        return didSchedule
    }

    /// Shared fetch-send-schedule-reconcile pass for foreground, manual, and push syncs.
    private func executeCoreSyncSequence(forceSnapshot: Bool = false) async {
        let start = Date()
        await syncCoordinator?.fetchChanges()
        await syncCoordinator?.sendPendingChanges()
        // WHY: terminated-push coverage complements push-driven sync — schedule
        // BGProcessingTask retry so pendingRecordZoneChanges still upload after
        // jetsam or throttled silent push.
        AppDelegate.scheduleSyncProcessingTask()
        await reconcileCacheFromCloudKit(forceSnapshot: forceSnapshot)
        healStaleOwnerFlag()
        logger.info("Core sync sequence completed in \(Date().timeIntervalSince(start))s forceSnapshot=\(forceSnapshot)")
    }

    /// WHY cache-first anchor: snapshot writes Family to cache only, so refresh memory before healing the stored flag.
    func healStaleOwnerFlag() {
        if let appState,
           let family = appState.family,
           let zoneID = appState.familyZoneID,
           let cached = appState.cacheService?.fetchFamily(recordName: family.id.recordName),
           let creator = cached.creatorUserRecordName,
           ActiveFamilyScopeGuard.isResolvedCreatorAnchor(creator),
           appState.family?.creatorUserRecordName != creator
        {
            appState.family = cached.toFamily(zoneID: zoneID)
        }
        if let appState {
            let didHeal = ActiveFamilyScopeGuard.healStoredOwnerIfAnchorResolved(appState: appState, cloudKit: cloudKitService)
            if didHeal {
                logger.info("Healed stale owner flag after snapshot")
            }
        }
    }
}
