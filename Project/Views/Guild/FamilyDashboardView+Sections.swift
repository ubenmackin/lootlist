//
//  FamilyDashboardView+Sections.swift
//  LootList
//
//  Created by Ben Mackin on 8/16/26.
//

import SwiftUI

// Supporting models shared by FamilyDashboardView and ChildHubCardsView.
// WHY: isolated file contains only value types with no mutable view state;
// all view helpers were consolidated into FamilyDashboardView.swift to restore
// file-scope isolation and Swift 6 data-race safety. This file no longer
// hosts an extension that reaches into FamilyDashboardView's @State/@Environment.
// WHY: single shared weekly-amount point for dashboard/hub sparklines and payout charts;
// String id is the UTC dayKey for bucketed points, recordName for per-period points.
// WHY Int64 pennies: allowance periods and ledger entries carry whole pennies,
// so the point keeps integer math and renders via CurrencyFormatter.
struct WeeklyEarningPoint: Identifiable {
    let id: String
    let weekStart: Date
    let label: String
    let amount: Int64
    let isPaid: Bool

    init(id: String, weekStart: Date, label: String, amount: Int64, isPaid: Bool = false) {
        self.id = id
        self.weekStart = weekStart
        self.label = label
        self.amount = amount
        self.isPaid = isPaid
    }
}

struct ChildCardHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Pure value-type routes for parent dashboard navigation stacks (no @Model references).
enum FamilyDashboardRoute: Hashable, Sendable {
    case heroDetail(heroRecordName: String)
    case heroQuests(heroRecordName: String)
    case heroTreasury(heroRecordName: String)
    case heroSavingsGoals(heroRecordName: String)
}
