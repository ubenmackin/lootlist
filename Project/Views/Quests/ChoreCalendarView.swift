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
    enum DayDotState: Equatable {
        case none
        case incomplete
        case completed
    }

    let quests: [QuestCache]
    let templates: [QuestTemplateCache]
    let completions: [QuestCompletionCache]
    var payoutDay: PayoutDay = .sunday
    var referenceDate = WeekMath.startOfDay(for: Date())

    @State private var selectedDate: Date?

    init(
        quests: [QuestCache],
        templates: [QuestTemplateCache] = [],
        completions: [QuestCompletionCache] = [],
        payoutDay: PayoutDay = .sunday,
        referenceDate: Date = Date(),
        selectedDate: Date? = nil
    ) {
        self.quests = quests
        self.templates = templates
        self.completions = completions
        self.payoutDay = payoutDay
        // WHY UTC day floor: stabilizes view inputs across sub-second body re-evaluations.
        self.referenceDate = WeekMath.startOfDay(for: referenceDate)
        self._selectedDate = State(initialValue: selectedDate)
    }

    private var templatesByID: [String: QuestTemplateCache] {
        SpecificDaysHelper.templatesByID(templates)
    }

    private var completionsByQuest: [String: [QuestCompletionCache]] {
        Dictionary(grouping: completions, by: \.questRecordName)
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

    private func chores(for day: Date) -> [QuestCache] {
        quests.filter { isDue($0, on: day) }
            .sorted {
                if $0.questName == $1.questName {
                    return $0.recordName < $1.recordName
                }
                return $0.questName < $1.questName
            }
    }

    func isCompleted(_ quest: QuestCache, on day: Date) -> Bool {
        let logs = completionsByQuest[quest.recordName] ?? []
        let approvedLogs = logs.filter(\.isApproved)
        let target = SpecificDaysHelper.effectiveTarget(for: quest, templatesByID: templatesByID)
        if GoldCalculation.isFullyCompleted(quest: quest, approvedCount: approvedLogs.count, effectiveTarget: target) {
            return true
        }
        guard SpecificDaysHelper.isDayChecklist(quest: quest, templatesByID: templatesByID) else {
            return false
        }
        if approvedLogs.contains(where: { $0.wasCompleted(on: day) }) {
            return true
        }
        let ordered = SpecificDaysHelper.orderedDays(SpecificDaysHelper.specificDays(for: quest, templatesByID: templatesByID))
        let dayCode = WeekMath.weekdayCode(for: day)
        guard let index = ordered.firstIndex(of: dayCode) else { return false }
        return index < approvedLogs.count
    }

    func dayDotState(for day: Date) -> DayDotState {
        let due = chores(for: day)
        guard !due.isEmpty else { return .none }
        return due.allSatisfy { isCompleted($0, on: day) } ? .completed : .incomplete
    }

    func rowStyle(for quest: QuestCache, on day: Date) -> ChoreRowCard.RowStyle {
        if isCompleted(quest, on: day) {
            return .completed
        }
        let logs = completionsByQuest[quest.recordName] ?? []
        if logs.contains(where: { $0.verificationStatusEnum == .pending }) {
            return .pendingReview
        }
        return .upcoming
    }

    func rowSubtitle(for quest: QuestCache, on day: Date) -> String? {
        let logs = completionsByQuest[quest.recordName] ?? []
        let approvedCount = logs.filter(\.isApproved).count
        let target = SpecificDaysHelper.effectiveTarget(for: quest, templatesByID: templatesByID)
        switch rowStyle(for: quest, on: day) {
        case .completed:
            return target > 1 ? "Completed · \(min(approvedCount, target))/\(target)" : "Completed"
        case .pendingReview:
            return "Awaiting Review"
        case .upcoming, .expired:
            // WHY selected-day code: due copy stays relative to the viewed day, not the device today.
            let code = WeekMath.weekdayCode(for: day)
            let due = SpecificDaysHelper.dueText(for: quest, templatesByID: templatesByID, todayCode: code)
            if target > 1, approvedCount > 0 {
                return "\(due) · \(approvedCount)/\(target)"
            }
            return due
        }
    }

    private func accessibilityStatus(for state: DayDotState) -> String {
        switch state {
        case .completed: "All chores completed"
        case .incomplete: "Has incomplete chores"
        case .none: "No due chores"
        }
    }

    private func dotColor(for state: DayDotState) -> Color {
        switch state {
        case .completed: Color(DesignSystemConstants.Colors.primaryGreen)
        case .incomplete: Color(DesignSystemConstants.Colors.accentBlue)
        case .none: Color.clear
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
                let dotState = dayDotState(for: day)
                Button {
                    selectedDate = day
                } label: {
                    dayCell(for: day, dotState: dotState)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("calendar.dayCell")
                .accessibilityLabel("\(WeekMath.shortName(for: WeekMath.weekdayCode(for: day))), \(Self.utcMonthDayText(for: day))")
                .accessibilityValue(accessibilityStatus(for: dotState))
                .accessibilityHint("Shows chores due this day.")
            }
        }
    }

    private func dayCell(for day: Date, dotState: DayDotState) -> some View {
        let isSelected = WeekMath.isSameDay(day, selectedDay)
        return VStack(spacing: 4) {
            Text(WeekMath.shortName(for: WeekMath.weekdayCode(for: day)))
                .font(.caption.weight(.semibold))
            Text(Self.utcDayNumberText(for: day))
                .font(.body.weight(isSelected ? .bold : .regular))
            Circle()
                .fill(dotColor(for: dotState))
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
        }
        .foregroundStyle(Color.primary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignSystemConstants.Padding.small)
        .background(
            RoundedRectangle(cornerRadius: DesignSystemConstants.CornerRadius.small, style: .continuous)
                .fill(
                    isSelected
                        ? Color(DesignSystemConstants.Colors.accentBlue).opacity(0.22)
                        : Color(DesignSystemConstants.Colors.cardSurface)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystemConstants.CornerRadius.small, style: .continuous)
                .strokeBorder(
                    isSelected ? Color(DesignSystemConstants.Colors.accentBlue) : Color.clear,
                    lineWidth: 1.5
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
                        ChoreRowCard(
                            title: quest.questName,
                            subtitle: rowSubtitle(for: quest, on: selectedDay),
                            amountText: CurrencyFormatter.string(quest.goldReward),
                            style: rowStyle(for: quest, on: selectedDay),
                            accessibilityID: "calendar.listRow"
                        )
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
}
