//
//  CalendarScopeFilterView.swift
//  LootList
//
//  Created by Ben Mackin on 8/10/26.
//

import SwiftUI

/// Segmented control that switches a bound CalendarScope filter.
struct CalendarScopeFilterView: View {
    @Binding var scope: CalendarScope

    /// Toggles the contextual `dateRangeSublabel` row beneath the picker.
    var showsSublabel: Bool = true

    /// Payout day used to anchor the `.thisWeek` sublabel to the family's
    /// payout cycle. Defaults to `.sunday` (the `WeekMath` default) when the
    /// family context is unavailable.
    var payoutDay: PayoutDay = .sunday

    /// Week anchor for a co-located calendar strip; the filter ignores it.
    var calendarWeek: Date?

    init(
        scope: Binding<CalendarScope>,
        showsSublabel: Bool = true,
        payoutDay: PayoutDay = .sunday,
        calendarWeek: Date? = nil
    ) {
        self._scope = scope
        self.showsSublabel = showsSublabel
        self.payoutDay = payoutDay
        self.calendarWeek = calendarWeek
    }

    var body: some View {
        VStack(spacing: 4) {
            Picker("Calendar Scope", selection: $scope) {
                ForEach(CalendarScope.allCases) { option in
                    Text(option.displayLabel).tag(option)
                }
            }
            .pickerStyle(.segmented)

            if showsSublabel, !scope.dateRangeSublabel(payoutDay: payoutDay).isEmpty {
                Text(scope.dateRangeSublabel(payoutDay: payoutDay))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
