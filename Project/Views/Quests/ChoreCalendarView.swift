//
//  ChoreCalendarView.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import SwiftUI

/// Pure value-type route for pushing a chore detail view without capturing @Model rows.
struct ChoreDetailRoute: Hashable, Sendable {
    let questRecordName: String
    let familyRecordName: String
}

/// Week-strip calendar for chores with due dots and a selected-day list.
/// Week boundaries come exclusively from `WeekMath`; this view never computes
/// week math itself and renders read-only rows that navigate to detail.
struct ChoreCalendarView: View {
    let quests: [QuestCache]
    let templates: [QuestTemplateCache]
    var payoutDay: PayoutDay = .sunday
    var referenceDate = WeekMath.startOfDay(for: Date())

    @State private var selectedDate: Date?

    init(
        quests: [QuestCache],
        templates: [QuestTemplateCache] = [],
        payoutDay: PayoutDay = .sunday,
        referenceDate: Date = Date(),
        selectedDate: Date? = nil
    ) {
        self.quests = quests
        self.templates = templates
        self.payoutDay = payoutDay
        // WHY UTC day floor: stabilizes view inputs across sub-second body re-evaluations.
        self.referenceDate = WeekMath.startOfDay(for: referenceDate)
        self._selectedDate = State(initialValue: selectedDate)
    }

    private var templatesByID: [String: QuestTemplateCache] {
        SpecificDaysHelper.templatesByID(templates)
    }

    private var weekStart: Date {
        WeekMath.range(for: referenceDate, payoutDay: payoutDay).start
    }

    private var weekDays: [Date] {
        let calendar = Calendar.iso8601UTC
        return (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
    }

    private var selectedDay: Date {
        if let selectedDate, weekDays.contains(where: { WeekMath.isSameDay($0, selectedDate) }) {
            return selectedDate
        }
        // WHY today-first: opening on today keeps the strip contextually anchored when today is in week.
        if let today = weekDays.first(where: { WeekMath.isToday($0) }) {
            return today
        }
        return weekDays.first ?? referenceDate
    }

    private var selectedChores: [QuestCache] {
        chores(for: selectedDay)
    }

    private func isDue(_ quest: QuestCache, on day: Date) -> Bool {
        quest.isScheduled(
            on: day,
            template: templatesByID[quest.templateRecordName],
            payoutDay: payoutDay
        )
    }

    private func hasDueChores(on day: Date) -> Bool {
        quests.contains { isDue($0, on: day) }
    }

    private func chores(for day: Date) -> [QuestCache] {
        quests.filter { isDue($0, on: day) }
            .sorted {
                if $0.questName == $1.questName {
                    return $0.recordName < $1.recordName
                }
                return $0.questName < $1.questName
            }
    }

    var body: some View {
        VStack(spacing: DesignSystemConstants.Padding.standard) {
            weekStrip
            selectedList
        }
    }

    private var weekStrip: some View {
        HStack(spacing: DesignSystemConstants.Padding.small) {
            ForEach(weekDays, id: \.self) { day in
                Button {
                    selectedDate = day
                } label: {
                    dayCell(for: day)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("calendar.dayCell")
                .accessibilityLabel("\(WeekMath.shortName(for: WeekMath.weekdayCode(for: day))), \(Self.utcMonthDayText(for: day))")
                .accessibilityValue(hasDueChores(on: day) ? "Has due chores" : "No due chores")
                .accessibilityHint("Shows chores due this day.")
            }
        }
    }

    private func dayCell(for day: Date) -> some View {
        let isSelected = WeekMath.isSameDay(day, selectedDay)
        let hasDue = hasDueChores(on: day)
        return VStack(spacing: 4) {
            Text(WeekMath.shortName(for: WeekMath.weekdayCode(for: day)))
                .font(.caption.weight(.semibold))
            Text(Self.utcDayNumberText(for: day))
                .font(.body.weight(isSelected ? .bold : .regular))
            Circle()
                .fill(hasDue ? Color(DesignSystemConstants.Colors.primaryGreen) : Color.clear)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
        }
        .foregroundStyle(isSelected ? Color(DesignSystemConstants.Colors.cardSurface) : Color.primary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignSystemConstants.Padding.small)
        .background(
            RoundedRectangle(cornerRadius: DesignSystemConstants.CornerRadius.small, style: .continuous)
                .fill(
                    isSelected
                        ? Color(DesignSystemConstants.Colors.accentBlue)
                        : Color(DesignSystemConstants.Colors.cardSurface)
                )
        )
    }

    private var selectedList: some View {
        VStack(alignment: .leading, spacing: DesignSystemConstants.Padding.small) {
            if selectedChores.isEmpty {
                Text("No chores due")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, DesignSystemConstants.Padding.large)
            } else {
                ForEach(selectedChores) { quest in
                    NavigationLink(
                        value: ChoreDetailRoute(
                            questRecordName: quest.recordName,
                            familyRecordName: quest.familyRecordName
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 4) {
                            ChoreRowCard(
                                title: quest.questName,
                                subtitle: subtitle(for: quest),
                                amountText: CurrencyFormatter.string(quest.goldReward),
                                style: .upcoming,
                                accessibilityID: "calendar.listRow"
                            )
                            // WHY display-only: effort dots never scale payout, missing templates degrade to 1.
                            EffortDotsView(effortLevel: templatesByID[quest.templateRecordName]?.effortLevel ?? 1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private static func utcDayNumberText(for day: Date) -> String {
        // WHY UTC calendar: weekDays are UTC-midnight anchored, so local formatting shifts day numbers in negative offsets.
        String(Calendar.iso8601UTC.component(.day, from: day))
    }

    private static func utcMonthDayText(for day: Date) -> String {
        var style = Date.FormatStyle().month().day()
        style.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return day.formatted(style)
    }

    private func subtitle(for quest: QuestCache) -> String? {
        // WHY selected-day code: due copy stays relative to the viewed day, not the device today.
        let code = WeekMath.weekdayCode(for: selectedDay)
        return SpecificDaysHelper.dueText(for: quest, templatesByID: templatesByID, todayCode: code)
    }
}
