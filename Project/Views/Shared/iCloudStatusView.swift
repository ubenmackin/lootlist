//
//  iCloudStatusView.swift
//  LootList
//
//  Created by Ben Mackin on 7/26/26.
//

import os
import SwiftData
import SwiftUI

struct iCloudStatusView: View {
    @Environment(AppState.self) private var appState
    @Environment(AppLifecycleCoordinator.self) private var lifecycleCoordinator: AppLifecycleCoordinator?
    @Environment(AppSyncCoordinator.self) private var appSyncCoordinator: AppSyncCoordinator?
    @Environment(NetworkMonitor.self) private var networkMonitor: NetworkMonitor?
    @Environment(ToastManager.self) private var toastManager: ToastManager?
    #if DEBUG
        // WHY protocol seam: the DEBUG seed resolves CloudKit through the lifecycle
        // coordinator so Release holds no CloudKit dependency in this view.
        // swiftformat:disable:next redundantParens
        private var seedCloudKit: (any CloudKitServiceProtocol)? {
            lifecycleCoordinator?.cloudKitService
        }
    #endif

    private let familyRecordName: String?

    // DEBUG-only diagnostic overlay inspects all cached records.
    @Query private var allProfiles: [ProfileCache]
    @Query private var allQuests: [QuestCache]
    @Query private var allTemplates: [QuestTemplateCache]
    @Query private var allCompletions: [QuestCompletionCache]
    @Query private var allAllowancePeriods: [AllowancePeriodCache]
    @Query private var allLedgerEntries: [LedgerEntryCache]
    @Query private var allAchievements: [AchievementCache]
    @Query private var allProfileAchievements: [ProfileAchievementCache]
    @Query private var allNotificationPrefs: [NotificationPreferenceCache]
    @Query private var allFamilies: [FamilyCache]
    @Query private var allGoals: [GoalCache]
    @Query private var allGemLedgers: [GemLedgerCache]
    @Query private var allRewardEvents: [RewardEventCache]
    #if DEBUG
        @State private var isSeedingSchema = false
        @State private var schemaSeedResult: String?
    #endif

    private var accountStatus: CloudAccountStatus {
        appState.cloudAccountStatus
    }

    init(familyRecordName: String? = nil) {
        self.familyRecordName = familyRecordName

        // Scope every query to the active family at the SwiftData store layer.
        // When familyRecordName is nil, scope to "" so zero rows return rather than
        // leaking cross-family rows into a multifamily device.
        let targetFamily = familyRecordName ?? ""
        FamilyScopeValidator.assertNonEmpty(targetFamily: targetFamily, viewName: "iCloudStatusView")
        let profileFilter = ProfileCache.familyPredicate(familyRecordName: targetFamily)
        let questFilter = QuestCache.familyIncludingInactivePredicate(familyRecordName: targetFamily)
        let templateFilter = QuestTemplateCache.familyPredicate(familyRecordName: targetFamily)
        let completionFilter = QuestCompletionCache.familyPredicate(familyRecordName: targetFamily)
        let allowanceFilter = AllowancePeriodCache.familyPredicate(familyRecordName: targetFamily)
        let ledgerFilter = LedgerEntryCache.familyPredicate(familyRecordName: targetFamily)
        let achievementFilter = AchievementCache.familyPredicate(familyRecordName: targetFamily)
        let profileAchievementFilter = ProfileAchievementCache.familyPredicate(familyRecordName: targetFamily)
        let notificationFilter = NotificationPreferenceCache.familyPredicate(familyRecordName: targetFamily)
        let familyFilter = FamilyCache.recordPredicate(recordName: targetFamily)
        let goalFilter = GoalCache.familyPredicate(familyRecordName: targetFamily)
        let gemLedgerFilter = GemLedgerCache.familyPredicate(familyRecordName: targetFamily)
        let rewardEventFilter = RewardEventCache.familyPredicate(familyRecordName: targetFamily)

        // WHY stable sorts: secondary recordName keeps counts deterministic across CloudKit merge reorders.
        _allProfiles = Query(filter: profileFilter, sort: [SortDescriptor(\ProfileCache.displayName), SortDescriptor(\ProfileCache.recordName)])
        _allQuests = Query(filter: questFilter, sort: [SortDescriptor(\QuestCache.weekOf, order: .reverse), SortDescriptor(\QuestCache.recordName)])
        _allTemplates = Query(filter: templateFilter, sort: [SortDescriptor(\QuestTemplateCache.name), SortDescriptor(\QuestTemplateCache.recordName)])
        _allCompletions = Query(
            filter: completionFilter,
            sort: [SortDescriptor(\QuestCompletionCache.completedDate, order: .reverse), SortDescriptor(\QuestCompletionCache.recordName)]
        )
        _allAllowancePeriods = Query(
            filter: allowanceFilter,
            sort: [SortDescriptor(\AllowancePeriodCache.weekOf, order: .reverse), SortDescriptor(\AllowancePeriodCache.recordName)]
        )
        _allLedgerEntries = Query(filter: ledgerFilter, sort: [SortDescriptor(\LedgerEntryCache.date, order: .reverse), SortDescriptor(\LedgerEntryCache.recordName)])
        _allAchievements = Query(filter: achievementFilter, sort: [SortDescriptor(\AchievementCache.name), SortDescriptor(\AchievementCache.recordName)])
        _allProfileAchievements = Query(
            filter: profileAchievementFilter,
            sort: [SortDescriptor(\ProfileAchievementCache.earnedDate, order: .reverse), SortDescriptor(\ProfileAchievementCache.recordName)]
        )
        _allNotificationPrefs = Query(
            filter: notificationFilter,
            sort: [SortDescriptor(\NotificationPreferenceCache.profileRecordName), SortDescriptor(\NotificationPreferenceCache.recordName)]
        )
        _allFamilies = Query(filter: familyFilter, sort: [SortDescriptor(\FamilyCache.name), SortDescriptor(\FamilyCache.recordName)])
        _allGoals = Query(filter: goalFilter, sort: [SortDescriptor(\GoalCache.createdAt), SortDescriptor(\GoalCache.recordName)])
        _allGemLedgers = Query(filter: gemLedgerFilter, sort: [SortDescriptor(\GemLedgerCache.createdAt, order: .reverse), SortDescriptor(\GemLedgerCache.recordName)])
        _allRewardEvents = Query(filter: rewardEventFilter, sort: [SortDescriptor(\RewardEventCache.timestamp, order: .reverse), SortDescriptor(\RewardEventCache.recordName)])
    }

    // MARK: - Filtered Record Counts

    /// Queries are already scoped to the active family, so counts are direct.
    private var profileCount: Int {
        allProfiles.count
    }

    private var questCount: Int {
        allQuests.count
    }

    private var templateCount: Int {
        allTemplates.count
    }

    private var completionCount: Int {
        allCompletions.count
    }

    private var allowancePeriodCount: Int {
        allAllowancePeriods.count
    }

    private var ledgerEntryCount: Int {
        allLedgerEntries.count
    }

    private var achievementCount: Int {
        allAchievements.count
    }

    private var profileAchievementCount: Int {
        allProfileAchievements.count
    }

    private var notificationPrefCount: Int {
        allNotificationPrefs.count
    }

    private var familyCount: Int {
        allFamilies.count
    }

    private var goalCount: Int {
        allGoals.count
    }

    private var gemLedgerCount: Int {
        allGemLedgers.count
    }

    private var rewardEventCount: Int {
        allRewardEvents.count
    }

    // MARK: Sync Status

    /// WHY struct-only: the View renders this snapshot so the engine handle never enters the View.
    private var syncHealth: SyncHealthSnapshot {
        lifecycleCoordinator?.syncHealthSnapshot ?? SyncHealthSnapshot()
    }

    private var syncStatusLabel: String {
        if syncHealth.syncError != nil {
            return "Failed"
        }
        if syncHealth.isSyncing {
            return "Syncing"
        }
        // WHY visible loss: dropped queued writes need a fresh pass, so the status names the refresh.
        if syncHealth.pendingBufferOverflowed {
            return "Needs Refresh"
        }
        if syncHealth.pendingUploadCount > 0 {
            return "Pending Uploads"
        }
        if syncHealth.lastSyncedAt == nil {
            return "Pending"
        }
        return "Synced"
    }

    private var syncStatusColor: Color {
        switch syncStatusLabel {
        case "Failed": Color(DesignSystemConstants.Colors.dangerRed)
        case "Syncing": Color(DesignSystemConstants.Colors.accentBlue)
        case "Pending Uploads", "Pending", "Needs Refresh": Color(DesignSystemConstants.Colors.pendingAmber)
        case "Synced": Color(DesignSystemConstants.Colors.primaryGreen)
        default: .secondary
        }
    }

    private var lastSyncedText: String {
        guard let lastSyncedAt = syncHealth.lastSyncedAt else {
            return "Never synced"
        }
        return lastSyncedAt.formatted(.relative(presentation: .named))
    }

    /// WHY engine-only: this row reports engine-delivered changes; reconciliation-only passes surface through the debug push/reconcile row instead.
    private var lastChangeReceivedText: String {
        guard let date = syncHealth.lastChangeReceivedAt else {
            return "Never"
        }
        return date.formatted(.relative(presentation: .named))
    }

    /// WHY remaining-loss: the count reflects unresolved dropped writes, so partial recovery shows the remaining loss, never a cumulative tally.
    private var overflowCountText: String {
        guard syncHealth.pendingBufferDroppedCount > 0 else { return "Dropped" }
        return "\(syncHealth.pendingBufferDroppedCount) dropped"
    }

    // MARK: - Debug Helpers

    private var debugFamilyRecordName: String? {
        familyRecordName ?? appState.activeFamilyRecordName
    }

    private func relativeText(for date: Date?) -> String {
        guard let date else { return "Never" }
        return date.formatted(.relative(presentation: .named))
    }

    private func absoluteText(for date: Date?) -> String {
        guard let date else { return "—" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func freshnessChip(isFresh: Bool) -> some View {
        Text(isFresh ? "✅" : "❌")
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(
                        isFresh
                            ? Color(DesignSystemConstants.Colors.primaryGreen).opacity(0.18)
                            : Color(DesignSystemConstants.Colors.dangerRed).opacity(0.12)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(
                        isFresh
                            ? Color(DesignSystemConstants.Colors.primaryGreen).opacity(0.35)
                            : Color(DesignSystemConstants.Colors.dangerRed).opacity(0.25),
                        lineWidth: 0.5
                    )
            )
    }

    // MARK: Body

    var body: some View {
        List {
            syncStatusSection
            networkSection
            recordCountsSection
            cloudKitAccountSection
            #if DEBUG
                debugSyncHealthSection
                schemaSeedSection
            #endif
            actionsSection
        }
        .navigationTitle("iCloud Status")
        .navigationBarTitleDisplayMode(.large)
        .task {
            await refreshAccountStatus()
        }
        .onChange(of: syncHealth.syncError) { _, newError in
            if let newError, !newError.isEmpty {
                toastManager?.show(message: newError, type: .error)
            }
        }
    }

    // MARK: Section 1 — Sync Status

    private var syncStatusSection: some View {
        Section("Sync Status") {
            HStack {
                Text("Status")
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: syncStatusIcon)
                    Text(syncStatusLabel)
                }
                .font(.caption.bold())
                .foregroundStyle(syncStatusColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(syncStatusColor.opacity(0.15))
                )
                .accessibilityIdentifier("icloudStatus.syncStatus")
            }

            HStack {
                Text("Pending Uploads")
                Spacer()
                Text("\(syncHealth.pendingUploadCount)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(syncHealth.pendingUploadCount > 0 ? Color(DesignSystemConstants.Colors.pendingAmber) : Color.secondary)
            }
            .accessibilityIdentifier("icloudStatus.pendingUploads")

            // WHY prod-safe signal: bounded queues drop oldest on cap, so parents see that the next sync re-hydrates.
            if syncHealth.pendingBufferOverflowed {
                HStack {
                    Text("Offline Changes Dropped")
                    Spacer()
                    Text(overflowCountText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(DesignSystemConstants.Colors.pendingAmber))
                }
                .accessibilityIdentifier("icloudStatus.bufferOverflow")
                Text("Some offline changes couldn't be queued. The next sync refreshes from iCloud.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("Last Synced")
                Spacer()
                Text(lastSyncedText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("icloudStatus.lastSynced")

            // WHY display-truth: engine-delivered changes commit with no full pass, so change age complements full-sync age without promoting freshness.
            HStack {
                Text("Last Change Received")
                Spacer()
                Text(lastChangeReceivedText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("icloudStatus.lastChangeReceived")
        }
    }

    private var syncStatusIcon: String {
        switch syncStatusLabel {
        case "Failed": "xmark.circle.fill"
        case "Syncing": "arrow.triangle.2.circlepath"
        case "Needs Refresh": "exclamationmark.triangle.fill"
        case "Pending Uploads": "arrow.up.circle.fill"
        case "Pending": "clock.fill"
        case "Synced": "checkmark.circle.fill"
        default: "questionmark.circle.fill"
        }
    }

    // MARK: Section 2 — Network Reachability

    private var networkSection: some View {
        Section("Network Connectivity") {
            HStack {
                Text("Connection")
                Spacer()
                if let monitor = networkMonitor {
                    HStack(spacing: 4) {
                        Image(systemName: monitor.connectionType.iconName)
                        Text(monitor.connectionType.displayName)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(monitor.isConnected ? Color(DesignSystemConstants.Colors.primaryGreen) : Color(DesignSystemConstants.Colors.dangerRed))
                } else {
                    Text("Unknown")
                        .foregroundStyle(.secondary)
                }
            }

            if let monitor = networkMonitor, monitor.isConnected {
                if monitor.isConstrained {
                    HStack {
                        Text("Low Data Mode")
                        Spacer()
                        Text("Enabled")
                            .font(.subheadline)
                            .foregroundStyle(Color(DesignSystemConstants.Colors.pendingAmber))
                    }
                }
                if monitor.isExpensive {
                    HStack {
                        Text("Cellular / Metered")
                        Spacer()
                        Text("Active")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Section 3 — Record Counts

    private var recordCountsSection: some View {
        Section("Cached Record Counts") {
            countRow(label: "Profiles", count: profileCount)
            countRow(label: "Quests", count: questCount)
            countRow(label: "Quest Templates", count: templateCount)
            countRow(label: "Quest Completions", count: completionCount)
            countRow(label: "Allowance Periods", count: allowancePeriodCount)
            countRow(label: "Ledger Entries", count: ledgerEntryCount)
            countRow(label: "Goals", count: goalCount)
            countRow(label: "Achievements", count: achievementCount)
            countRow(label: "Profile Achievements", count: profileAchievementCount)
            countRow(label: "Notification Prefs", count: notificationPrefCount)
            countRow(label: "Gem Ledgers", count: gemLedgerCount)
            countRow(label: "Reward Events", count: rewardEventCount)
            countRow(label: "Families", count: familyCount)
        }
    }

    private func countRow(label: String, count: Int) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text("\(count)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.secondary.opacity(0.12))
                )
        }
    }

    // MARK: Section 4 — CloudKit Account

    private var cloudKitAccountSection: some View {
        Section("iCloud Account") {
            HStack {
                Text("Account Status")
                Spacer()
                Text(accountStatus.displayName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(accountStatusColor(accountStatus))
            }
        }
    }

    private func accountStatusColor(_ status: CloudAccountStatus) -> Color {
        switch status {
        case .available: Color(DesignSystemConstants.Colors.primaryGreen)
        case .noAccount: Color(DesignSystemConstants.Colors.pendingAmber)
        case .restricted: Color(DesignSystemConstants.Colors.dangerRed)
        case .temporarilyUnavailable: Color(DesignSystemConstants.Colors.pendingAmber)
        case .couldNotDetermine: .secondary
        @unknown default: .secondary
        }
    }

    // MARK: Section 5 — Debug — Sync Health (DEBUG overlay, read-only)

    #if DEBUG
        /// Diagnostic view inspecting OS APNs token and CloudKit subscription states.
        private var debugSyncHealthSection: some View {
            Section {
                // lastSyncedAt — relative + absolute
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Last Synced")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(relativeText(for: syncHealth.lastSyncedAt))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(syncHealth.lastSyncedAt == nil ? Color(DesignSystemConstants.Colors.pendingAmber) : Color.primary)
                    }
                    HStack {
                        Text(absoluteText(for: syncHealth.lastSyncedAt))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .padding(.vertical, 2)

                // syncError
                if let error = syncHealth.syncError, !error.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sync Error")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(DesignSystemConstants.Colors.dangerRed))
                        Text(error)
                            .font(.caption2)
                            .foregroundStyle(Color(DesignSystemConstants.Colors.dangerRed))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }

                // Push age — time since last fetchedRecordZoneChanges / reconciliation
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Last Push / Reconcile")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(relativeText(for: syncHealth.lastPushReceivedAt))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(syncHealth.lastPushReceivedAt == nil ? Color(DesignSystemConstants.Colors.pendingAmber) : Color.primary)
                    }
                    HStack {
                        Text(absoluteText(for: syncHealth.lastPushReceivedAt))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let pushDate = syncHealth.lastPushReceivedAt {
                            Text(pushAgeText(for: pushDate))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 2)

                // Engine state
                VStack(alignment: .leading, spacing: 6) {
                    Text("Engine State")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        // WHY struct-only: debug chips render the snapshot so engine introspection never enters the View.
                        Label(
                            syncHealth.isPrivateEngineActive ? "private: active" : "private: nil",
                            systemImage: syncHealth.isPrivateEngineActive ? "checkmark.circle.fill" : "xmark.circle"
                        )
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(syncHealth.isPrivateEngineActive ? Color(DesignSystemConstants.Colors.primaryGreen) : Color.secondary)

                        Label(
                            syncHealth.isSharedEngineActive ? "shared: active" : "shared: nil",
                            systemImage: syncHealth.isSharedEngineActive ? "checkmark.circle.fill" : "xmark.circle"
                        )
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(syncHealth.isSharedEngineActive ? Color(DesignSystemConstants.Colors.primaryGreen) : Color.secondary)
                    }
                    HStack {
                        Text("Pending Uploads")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(syncHealth.pendingUploadCount)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(syncHealth.pendingUploadCount > 0 ? Color(DesignSystemConstants.Colors.pendingAmber) : Color.secondary)
                    }
                }
                .padding(.vertical, 2)

                // Reconnect debounce
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reconnect Debounce")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack {
                        Text("Interval")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(lifecycleCoordinator?.reconnectDebounceIntervalForDebug ?? 45))s")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color(DesignSystemConstants.Colors.accentBlue))
                    }
                    HStack {
                        Text("Last Reconnect Sync")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(relativeText(for: lifecycleCoordinator?.lastReconnectTriggeredSyncAtForDebug))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    if let lastReconnect = lifecycleCoordinator?.lastReconnectTriggeredSyncAtForDebug {
                        HStack {
                            Text(absoluteText(for: lastReconnect))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                }
                .padding(.vertical, 2)

                // AppSyncCoordinator last fetch / notification
                if let lastNotification = appSyncCoordinator?.lastNotificationReceivedAt {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Push Notification")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack {
                            Text("Last Push Notification")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(relativeText(for: lastNotification))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text(absoluteText(for: lastNotification))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .padding(.vertical, 2)
                } else {
                    HStack {
                        Text("Last Push Notification")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("No push yet")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color(DesignSystemConstants.Colors.pendingAmber))
                    }
                    .padding(.vertical, 2)
                }

                // WHY read-only: background rollover outcomes are session diagnostics, so the overlay renders them verbatim.
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Last Background Rollover")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(relativeText(for: lifecycleCoordinator?.lastBackgroundRolloverAt))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(absoluteText(for: lifecycleCoordinator?.lastBackgroundRolloverAt))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    Text(lifecycleCoordinator?.lastBackgroundRolloverStatus ?? "—")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .accessibilityIdentifier("icloudStatus.lastBackgroundRollover")

                // Per-scope freshness — ✅/❌ chips per CachedRecordType
                VStack(alignment: .leading, spacing: 8) {
                    Text("Per-Scope Freshness")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("private / shared — ✅ fresh  ❌ stale")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ForEach(CachedRecordType.allCases, id: \.rawValue) { type in
                        let privateFresh = appState.cacheService?.isCacheFresh(
                            familyRecordName: debugFamilyRecordName ?? "",
                            type: type,
                            scope: .private
                        ) ?? false
                        let sharedFresh = appState.cacheService?.isCacheFresh(
                            familyRecordName: debugFamilyRecordName ?? "",
                            type: type,
                            scope: .shared
                        ) ?? false
                        HStack {
                            Text(type.rawValue)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            HStack(spacing: 6) {
                                HStack(spacing: 2) {
                                    Text("P")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.secondary)
                                    freshnessChip(isFresh: privateFresh)
                                }
                                HStack(spacing: 2) {
                                    Text("S")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.secondary)
                                    freshnessChip(isFresh: sharedFresh)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("Debug — Sync Health")
            } footer: {
                Text("Read-only diagnostics for push regression triage. No manual sync here — use Sync Now above.")
                    .font(.caption2)
            }
        }

        private func pushAgeText(for date: Date) -> String {
            let seconds = Int(Date().timeIntervalSince(date))
            if seconds < 60 {
                return "\(seconds)s ago"
            }
            if seconds < 3600 {
                return "\(seconds / 60)m ago"
            }
            if seconds < 86400 {
                return "\(seconds / 3600)h ago"
            }
            return "\(seconds / 86400)d ago"
        }
    #endif

    // MARK: Section 6 — Debug — Schema Seed (DEBUG-only writer)

    #if DEBUG
        /// WHY Dev-schema bootstrap: run the Simulator against the Dev container, tap Push Schema Seed,
        /// verify the new fields in the CloudKit dashboard, then Deploy to Prod. Seed rows are
        /// ephemeral and deleted on every path; Family is the existing parent and is never seeded.
        private var schemaSeedSection: some View {
            Section {
                Button {
                    Task { await pushSchemaSeed() }
                } label: {
                    HStack {
                        Label("Push Dev Schema Seed", systemImage: "table.badge.more")
                        if isSeedingSchema {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isSeedingSchema)
                .accessibilityIdentifier("debug.pushSchemaSeed")
                if let schemaSeedResult, !schemaSeedResult.isEmpty {
                    Text(schemaSeedResult)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Debug — Schema Seed")
            } footer: {
                Text(
                    "Pushes 14 exemplar rows covering all 13 record types to the active family zone "
                        + "(Family is the existing parent, not seeded), including advance LedgerEntry and choreDueReminder "
                        + "NotificationPreference, then deletes the rows. Check the Dev schema in the CloudKit Console, "
                        + "then deploy Dev to Production."
                )
                .font(.caption2)
            }
        }

        @MainActor
        private func pushSchemaSeed() async {
            guard let seedCloudKit else {
                schemaSeedResult = "CloudKit unavailable."
                return
            }
            guard let family = appState.family else {
                schemaSeedResult = "Join a family first."
                return
            }
            isSeedingSchema = true
            defer { isSeedingSchema = false }
            do {
                let pushed = try await SchemaSeedService(cloudKit: seedCloudKit).pushSchemaSeed(family: family)
                schemaSeedResult = "Seeded \(pushed.count) rows (incl. advance + choreDueReminder): \(pushed.map(\.recordType).sorted().joined(separator: ", ")). Rows cleaned up."
                toastManager?.show(message: "Dev schema seed pushed.", type: .success)
            } catch {
                schemaSeedResult = "Seed failed: \(error.localizedDescription)"
                toastManager?.show(message: "Schema seed failed.", type: .error)
            }
        }
    #endif

    // MARK: Section 7 — Actions

    private var actionsSection: some View {
        Section {
            Button {
                Task {
                    await lifecycleCoordinator?.performManualSync()
                }
            } label: {
                HStack {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    if syncHealth.isSyncing {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(syncHealth.isSyncing)

            #if DEBUG
                if let lastSyncedAt = syncHealth.lastSyncedAt {
                    Text("Last synced \(lastSyncedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            #endif
        }
    }

    // MARK: — Account Status Refresh

    private func refreshAccountStatus() async {
        // Account status rides the lifecycle layer, which publishes the
        // CK-free mirror the section above renders.
        guard let lifecycleCoordinator else { return }
        let refreshed = await lifecycleCoordinator.refreshCloudAccountStatus()
        if !refreshed {
            toastManager?.show(message: "Could not check your iCloud account status. Please try again.", type: .error)
        }
    }
}
