//
//  AutoPayoutCoordinator.swift
//  LootList
//
//  Created by Ben Mackin on 8/9/26.
//

import CloudKit
import Foundation
import os
import Synchronization

/// WHY value snapshot: background refresh and toasts share one rollover tally, so counts ride one Sendable value.
struct RolloverOutcome: Sendable {
    let settled: Int
    let swept: Int
    let carried: Int
    let skipReason: RolloverSkipReason?
}

/// WHY typed skip: idle zero-work weeks carry nil while gated skips name the gate, so callers never infer contention from a zero.
enum RolloverSkipReason: String, Sendable {
    case notParentOrNoFamily = "not-parent-or-no-family"
    case alreadyProcessing = "already-processing"
}

@MainActor
final class AutoPayoutCoordinator {
    private let logger = Logger(category: "AutoPayoutCoordinator")

    private let treasuryService: TreasuryService
    private let questService: QuestService
    private let familyService: FamilyService
    private let appState: AppState

    /// Shared in-app toast surface. Mirrors the `toastManager` injection on
    /// `AchievementService`/`QuestService`/`TreasuryService`.
    let toastManager: ToastManager?

    /// Atomic double-run guard. See `processPendingPayoutsIfDue` — a plain Bool on `@MainActor` races when
    /// two callers (scenePhase .active + BGAppRefreshTask) invoke concurrently: the second can read `false`
    private let isProcessing = Mutex<Bool>(false)

    init(
        treasuryService: TreasuryService,
        questService: QuestService,
        familyService: FamilyService,
        appState: AppState,
        toastManager: ToastManager? = nil
    ) {
        self.treasuryService = treasuryService
        self.questService = questService
        self.familyService = familyService
        self.appState = appState
        self.toastManager = toastManager
    }

    // MARK: - Payout Evaluation

    /// Early payout requested from UI. Shares the automatic single-flight guard so concurrent triggers never double-settle.
    @discardableResult
    func processEarlyPayout(
        heroRows: [ProfileCache],
        familyRow: FamilyCache?,
        now: Date = Date()
    ) async -> (settled: Int, failed: [String]) {
        guard isProcessing.withLock({ flag in
            guard !flag else { return false }
            flag = true
            return true
        }) else {
            logger.debug("Early payout already in progress. Skipping.")
            return (0, [])
        }
        defer { isProcessing.withLock { $0 = false } }

        return await treasuryService.settleDuePayouts(
            heroRows: heroRows,
            familyRow: familyRow,
            now: now,
            allowEarlyCurrentWeek: true
        )
    }

    /// Evaluates whether payouts or quest sweeps are due for any hero in the active family
    /// and executes them atomically. Safe to call on cold launch, scene foreground, or background refresh.
    @discardableResult
    func processPendingPayoutsIfDue(now: Date = Date(), rotationEnabled: Bool = false) async -> RolloverOutcome {
        guard let currentProfile = appState.currentProfile,
              currentProfile.role.isParent,
              let family = appState.family
        else {
            logger.debug("Active profile is not a parent or family missing. Skipping auto-payout.")
            return RolloverOutcome(settled: 0, swept: 0, carried: 0, skipReason: .notParentOrNoFamily)
        }

        // Atomic check-and-set via Mutex so concurrent callers (scenePhase .active + BGAppRefreshTask) cannot
        // both enter the heroes loop.
        guard isProcessing.withLock({ flag in
            guard !flag else { return false }
            flag = true
            return true
        }) else {
            logger.debug("Auto-payout evaluation already in progress. Skipping.")
            return RolloverOutcome(settled: 0, swept: 0, carried: 0, skipReason: .alreadyProcessing)
        }
        defer { isProcessing.withLock { $0 = false } }

        var processedCount = 0
        var sweptCount = 0
        var carriedCount = 0

        do {
            let heroes = try await familyService.fetchHeroes(for: family)

            let heroRows = appState.cacheService?.fetchProfiles(family: family.id.recordName).filter { $0.roleEnum == .hero && $0.isActive } ?? []
            let familyRow = appState.cacheService?.fetchFamily(recordName: family.id.recordName)
            let settlement = await treasuryService.settleDuePayouts(heroRows: heroRows, familyRow: familyRow, now: now, allowEarlyCurrentWeek: false)
            processedCount += settlement.settled

            // Retire quests from past weeks, sweeping per distinct effective hero payout day.
            let heroesByWeekStart = Dictionary(grouping: heroes) { hero in
                WeekMath.startOfWeek(for: now, payoutDay: hero.payoutDay ?? family.payoutDay)
            }
            let distinctWeekStarts: Set<Date> = if heroesByWeekStart.isEmpty {
                [WeekMath.startOfWeek(for: now, payoutDay: family.payoutDay)]
            } else {
                Set(heroesByWeekStart.keys)
            }
            var allSweptQuests: [Quest] = []
            for weekStart in distinctWeekStarts {
                let swept = try await questService.sweepExpiredQuests(family: family, currentWeekOf: weekStart)
                allSweptQuests.append(contentsOf: swept)
            }
            if !allSweptQuests.isEmpty {
                logger.info("Swept \(allSweptQuests.count) expired quests for family \(family.name, privacy: .private)")
            }
            sweptCount = allSweptQuests.count

            // Recurring quest carry-forward: roll template-backed quests from the previous week into the current
            // week so a parent doesn't have to reassign recurring chores each week.
            let carryResult = await carryForwardRecurringQuests(
                family: family,
                heroes: heroes,
                currentProfile: currentProfile,
                now: now,
                rotationEnabled: rotationEnabled
            )
            carriedCount = carryResult.count
        } catch {
            logger.error("Failed during auto-payout evaluation: \(error, privacy: .private)")
        }

        if processedCount + sweptCount + carriedCount > 0 {
            let payoutNoun = processedCount == 1 ? "" : "s"
            let sweptNoun = sweptCount == 1 ? "" : "s"
            let carriedNoun = carriedCount == 1 ? "" : "s"
            toastManager?.show(
                message: "New week ready: \(processedCount) payout\(payoutNoun) settled, "
                    + "\(sweptCount) old quest\(sweptNoun) retired, "
                    + "\(carriedCount) quest\(carriedNoun) carried forward.",
                type: .info
            )
        }

        return RolloverOutcome(settled: processedCount, swept: sweptCount, carried: carriedCount, skipReason: nil)
    }

    /// Owner-gated healing entry point for a missed background week. Reuses the
    /// same tuple plus assign path as the automatic rollover without requiring
    /// payout settlement, so a fresh install or wiped week still mints.
    func forceCarryForwardCurrentWeek(
        family: Family,
        heroes: [Profile],
        now: Date = Date(),
        rotationEnabled: Bool = false
    ) async -> RolloverOutcome {
        guard let currentProfile = appState.currentProfile,
              currentProfile.role.isParent,
              appState.family != nil
        else {
            logger.debug("Active profile is not a parent or family missing. Skipping forced carry-forward.")
            return RolloverOutcome(settled: 0, swept: 0, carried: 0, skipReason: .notParentOrNoFamily)
        }

        guard isProcessing.withLock({ flag in
            guard !flag else { return false }
            flag = true
            return true
        }) else {
            logger.debug("Forced carry-forward already in progress. Skipping.")
            return RolloverOutcome(settled: 0, swept: 0, carried: 0, skipReason: .alreadyProcessing)
        }
        defer { isProcessing.withLock { $0 = false } }

        let result = await carryForwardRecurringQuests(
            family: family,
            heroes: heroes,
            currentProfile: currentProfile,
            now: now,
            rotationEnabled: rotationEnabled
        )

        if result.count > 0 {
            let carriedNoun = result.count == 1 ? "" : "s"
            toastManager?.show(
                message: "New week ready: 0 payouts settled, "
                    + "0 old quests retired, "
                    + "\(result.count) quest\(carriedNoun) carried forward.",
                type: .info
            )
        }

        return RolloverOutcome(settled: 0, swept: 0, carried: result.count, skipReason: nil)
    }

    /// Carries forward recurring template-backed quests from the previous week into the current week.
    private func carryForwardRecurringQuests(
        family: Family,
        heroes: [Profile],
        currentProfile: Profile,
        now: Date,
        rotationEnabled: Bool = false
    ) async -> (count: Int, perAssignee: [String: Int]) {
        guard let cache = appState.cacheService else {
            logger.debug("Cache unavailable; skipping weekly quest carry-forward.")
            return (0, [:])
        }

        let familyName = family.id.recordName

        // Active templates only — ad-hoc Quick Create quests back inactive
        // templates and must not recur; templates deleted between weeks are
        // absent from this set and therefore skipped.
        let activeTemplates = cache.fetchQuestTemplates(family: familyName).filter(\.isActive)
        let heroByRecordName = Dictionary(heroes.map { ($0.id.recordName, $0) }, uniquingKeysWith: { first, _ in first })
        let activeTemplateByRecordName = Dictionary(activeTemplates.map { ($0.recordName, $0) }, uniquingKeysWith: { first, _ in first })
        let activeTemplateNames = Set(activeTemplates.map(\.recordName))

        // Group heroes by effective week start based on per-profile or family payout day.
        let heroesByWeekStart = Dictionary(grouping: heroes) { hero in
            WeekMath.startOfWeek(for: now, payoutDay: hero.payoutDay ?? family.payoutDay)
        }

        var totalCarriedCount = 0
        var totalCarriedPerAssignee: [String: Int] = [:]

        for (currentWeekStart, weekHeroes) in heroesByWeekStart {
            let previousWeekStart = WeekMath.weekStart(byAddingWeeks: -1, to: currentWeekStart)
            guard previousWeekStart < currentWeekStart else {
                logger
                    .error(
                        "Carry-forward week math corrupt: previousWeekStart \(previousWeekStart, privacy: .private) >= currentWeekStart \(currentWeekStart, privacy: .private). Skipping group."
                    )
                continue
            }

            let previousQuests = cache.fetchQuests(
                family: familyName,
                weekInRange: WeekMath.weekRange(starting: previousWeekStart)
            )

            let weekHeroNames = Set(weekHeroes.map(\.id.recordName))
            let pendingTuples: [TemplateAssigneePair]
            if rotationEnabled {
                // WHY rotation: one quest per active template goes to the least-frequent hero so chores rotate fairly.
                let history = rotationHistoryMap(
                    familyRecordName: familyName,
                    activeTemplateNames: activeTemplateNames,
                    cache: cache
                )
                let eligibleHeroes = Array(weekHeroNames)
                pendingTuples = activeTemplateNames.sorted().compactMap { template in
                    guard let assignee = ChoreRotationService.nextAssignee(
                        templateRecordName: template,
                        history: history,
                        eligibleHeroes: eligibleHeroes
                    ) else { return nil }
                    return TemplateAssigneePair(template: template, assignee: assignee)
                }
            } else if previousQuests.isEmpty {
                // WHY fresh install: no prior-week rows, so mint from roster instead of returning zero.
                let historyPairs = Set(
                    cache.fetchQuests(family: familyName)
                        .filter { activeTemplateNames.contains($0.templateRecordName) && weekHeroNames.contains($0.assigneeRecordName) }
                        .map { TemplateAssigneePair(template: $0.templateRecordName, assignee: $0.assigneeRecordName) }
                )
                if historyPairs.isEmpty {
                    pendingTuples = activeTemplateNames.flatMap { template in
                        weekHeroNames.map { hero in TemplateAssigneePair(template: template, assignee: hero) }
                    }
                } else {
                    pendingTuples = Array(historyPairs)
                }
            } else {
                pendingTuples = pendingCarryForwardTuples(
                    from: previousQuests,
                    activeTemplateNames: activeTemplateNames,
                    heroNames: weekHeroNames
                )
            }
            if rotationEnabled {
                for pair in pendingTuples {
                    logger.info("Rotation pick template \(pair.template, privacy: .private) -> \(pair.assignee, privacy: .private)")
                }
            }
            guard !pendingTuples.isEmpty else { continue }

            // WHY fail-closed: an inactive tombstone from unassignQuest stays for display yet still blocks recreation in the same week.
            let existingPairs = Set(
                cache.fetchQuests(family: familyName, weekInRange: WeekMath.weekRange(starting: currentWeekStart))
                    .map { TemplateAssigneePair(template: $0.templateRecordName, assignee: $0.assigneeRecordName) }
            )

            let result = await assignCarriedForwardQuests(
                pendingTuples: pendingTuples,
                existingPairs: existingPairs,
                activeTemplateByRecordName: activeTemplateByRecordName,
                heroByRecordName: heroByRecordName,
                weekOf: currentWeekStart,
                currentProfile: currentProfile,
                family: family,
                rotationEnabled: rotationEnabled
            )

            totalCarriedCount += result.count
            for (assignee, count) in result.perAssignee {
                totalCarriedPerAssignee[assignee, default: 0] += count
            }
        }

        guard totalCarriedCount > 0 else { return (0, [:]) }

        logger.info("Carried forward \(totalCarriedCount) quest(s) for family \(family.name, privacy: .private)")
        notifyCarriedForwardQuests(totalCarriedPerAssignee, heroByRecordName: heroByRecordName)
        return (totalCarriedCount, totalCarriedPerAssignee)
    }

    /// Groups previous-week quests into unique `(template, assignee)` tuples,
    /// skipping quests whose backing template is inactive/gone or whose
    /// assignee is no longer on the family roster.
    private func pendingCarryForwardTuples(
        from quests: [QuestCache],
        activeTemplateNames: Set<String>,
        heroNames: Set<String>
    ) -> [TemplateAssigneePair] {
        var pendingTuples: [TemplateAssigneePair] = []
        var seenTuples = Set<TemplateAssigneePair>()
        for quest in quests {
            guard activeTemplateNames.contains(quest.templateRecordName), heroNames.contains(quest.assigneeRecordName) else { continue }
            let pair = TemplateAssigneePair(template: quest.templateRecordName, assignee: quest.assigneeRecordName)
            if seenTuples.insert(pair).inserted {
                pendingTuples.append(pair)
            }
        }
        return pendingTuples
    }

    /// WHY rotation history: least-frequent counts ride cached quests plus completions so rotation stays fair without extra state.
    private func rotationHistoryMap(
        familyRecordName: String,
        activeTemplateNames: Set<String>,
        cache: CacheService
    ) -> [String: [String]] {
        let allQuests = cache.fetchQuests(family: familyRecordName)
        var history: [String: [String]] = [:]
        for quest in allQuests where activeTemplateNames.contains(quest.templateRecordName) {
            history[quest.templateRecordName, default: []].append(quest.assigneeRecordName)
        }
        let templateByQuestRecordName = Dictionary(
            allQuests.map { ($0.recordName, $0.templateRecordName) },
            uniquingKeysWith: { first, _ in first }
        )
        for completion in cache.fetchQuestCompletions(family: familyRecordName) {
            if let templateName = templateByQuestRecordName[completion.questRecordName],
               activeTemplateNames.contains(templateName)
            {
                history[templateName, default: []].append(completion.completerRecordName)
            }
        }
        return history
    }

    /// Assigns each pending `(template, assignee)` tuple for the current week, preserving template defaults
    /// via `nil` overrides.
    private func assignCarriedForwardQuests(
        pendingTuples: [TemplateAssigneePair],
        existingPairs: Set<TemplateAssigneePair>,
        activeTemplateByRecordName: [String: QuestTemplateCache],
        heroByRecordName: [String: Profile],
        weekOf: Date,
        currentProfile: Profile,
        family: Family,
        rotationEnabled: Bool = false
    ) async -> (count: Int, perAssignee: [String: Int]) {
        var carriedCount = 0
        var carriedPerAssignee: [String: Int] = [:]
        let zoneID = family.id.zoneID
        // WHY additive flag: pending tuples already carry the rotated assignee when enabled.
        let existingTemplates: Set<String> = rotationEnabled ? Set(existingPairs.map(\.template)) : []
        // Ensure executing profile scope consistently matches the target family.
        guard currentProfile.family.recordID == family.id, currentProfile.id.zoneID == zoneID else {
            logger.error("Carry-forward profile scope mismatch for family \(family.name, privacy: .private). Aborting carry-forward assignments for this group.")
            return (0, [:])
        }
        guard !zoneID.zoneName.isEmpty else {
            logger.error("Carry-forward zoneID zoneName is empty for family \(family.name, privacy: .private). Aborting carry-forward assignments for this group.")
            return (0, [:])
        }

        for pair in pendingTuples {
            if rotationEnabled {
                if existingTemplates.contains(pair.template) {
                    continue
                }
            } else if existingPairs.contains(pair) {
                continue
            }
            guard let templateCache = activeTemplateByRecordName[pair.template],
                  let assignee = heroByRecordName[pair.assignee]
            else { continue }

            // WHY audit-only: rotation context rides the call for display without touching payout math.
            let rotationNote: String? = rotationEnabled ? "Rotated \(pair.template) to \(pair.assignee)" : nil
            do {
                _ = try await questService.assignQuest(
                    template: templateCache.toQuestTemplate(zoneID: zoneID),
                    assignee: assignee,
                    goldOverride: nil,
                    xpOverride: nil,
                    approvalOverride: nil,
                    nameOverride: nil,
                    rotationNote: rotationNote,
                    weekOf: weekOf,
                    createdBy: currentProfile,
                    family: family
                )
                carriedCount += 1
                carriedPerAssignee[pair.assignee, default: 0] += 1
            } catch {
                logger.error(
                    "Carry-forward assignment failed for template \(pair.template, privacy: .private) assignee \(pair.assignee, privacy: .private): \(error, privacy: .private)"
                )
            }
        }
        return (carriedCount, carriedPerAssignee)
    }

    /// Sends each affected assignee a summary notification (the parent gets the
    /// in-app toast instead). Fire-and-forget on detached tasks so a
    /// notification failure never blocks the carry-forward flow.
    private func notifyCarriedForwardQuests(
        _ carriedPerAssignee: [String: Int],
        heroByRecordName: [String: Profile]
    ) {
        guard let notificationService = questService.notificationService else { return }
        for (assigneeRecordName, count) in carriedPerAssignee {
            guard let hero = heroByRecordName[assigneeRecordName] else { continue }
            let title = count == 1 ? "⚔️ New Quest Assigned!" : "⚔️ New Quests Assigned!"
            let body = "You have \(count) new quest\(count == 1 ? "" : "s") carried over for the new week."
            Task { [logger, notificationService, hero, title, body] in
                do {
                    try await notificationService.send(.questAssigned, to: hero, title: title, body: body)
                } catch {
                    logger.error("Carry-forward summary notification failed: \(error, privacy: .private)")
                }
            }
        }
    }
}

/// Unique key for a quest's `(templateRecordName, assigneeRecordName)` pair,
/// used to group previous-week quests and to detect idempotency against the
/// current week's existing quests.
private struct TemplateAssigneePair: Hashable {
    let template: String
    let assignee: String
}
