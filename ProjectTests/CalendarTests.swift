//
//  CalendarTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import Foundation
@testable import LootList
import SwiftData
import SwiftUI
import UIKit
import XCTest

@MainActor
final class CalendarTests: XCTestCase {
    func testCalendarOpensFromMyQuests() throws {
        // WHY toolbar route: MyChoresView links chores.calendarLink to choreCalendar presenting ChoreCalendarView.
        let myChoresSource = try productionSource(relativePath: "Project/Views/Quests/MyChoresView.swift")
        XCTAssertTrue(myChoresSource.contains("chores.calendarLink"))
        XCTAssertTrue(myChoresSource.contains("\"choreCalendar\""))
        XCTAssertTrue(myChoresSource.contains("ChoreCalendarView"))
        let payoutDay: PayoutDay = .sunday
        let referenceDate = Date()
        let weekStart = WeekMath.startOfWeek(for: referenceDate, payoutDay: payoutDay)
        let template = QuestTemplateCache(
            recordName: "tmpl-cal-link",
            familyRecordName: "fam-cal-link",
            name: "Calendar Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            specificDays: [],
            targetCount: 1,
            templateDescription: "Scheduled chore",
            scheduleType: QuestSchedule.weeklyFlexible.rawValue,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            createdByRecordName: "parent-cal-link"
        )
        let quest = QuestCache(
            recordName: "quest-cal-link",
            familyRecordName: "fam-cal-link",
            assigneeRecordName: "hero-cal-link",
            templateRecordName: "tmpl-cal-link",
            weekOf: weekStart,
            questName: "Calendar Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.weeklyFlexible.rawValue,
            targetCount: 1,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            descriptionText: nil,
            createdByRecordName: "parent-cal-link"
        )
        let weekQuests = [quest].filter {
            $0.isScheduled(on: weekStart, template: template, payoutDay: payoutDay)
        }
        XCTAssertEqual(weekQuests.count, 1)
        XCTAssertEqual(weekQuests.first?.recordName, "quest-cal-link")
        let view = ChoreCalendarView(
            quests: weekQuests,
            templates: [template],
            payoutDay: payoutDay
        )
        XCTAssertEqual(view.quests.count, 1)
        XCTAssertEqual(view.payoutDay, payoutDay)
        XCTAssertEqual(view.templates.count, 1)
        XCTAssertEqual(view.templates.first?.recordName, "tmpl-cal-link")
    }

    func testCalendarEmbedsInQuestLog() throws {
        // WHY strip gate: QuestLogView shows weekCalendarStrip only for thisWeek with calendarWeek passthrough.
        let questLogSource = try productionSource(relativePath: "Project/Views/Guild/QuestLogView.swift")
        XCTAssertTrue(questLogSource.contains("questLog.calendarStrip"))
        XCTAssertTrue(questLogSource.contains("weekCalendarStrip"))
        XCTAssertTrue(questLogSource.contains("if scope == .thisWeek"))
        XCTAssertTrue(questLogSource.contains("ChoreCalendarView"))
        // WHY thisWeek-only: single gated strip proves month/quarter/allTime hide it.
        XCTAssertEqual(Set(CalendarScope.allCases), [.thisWeek, .thisMonth, .thisQuarter, .allTime])
        XCTAssertEqual(questLogSource.components(separatedBy: "ChoreCalendarView").count - 1, 1)
        XCTAssertEqual(questLogSource.components(separatedBy: "questLog.calendarStrip").count - 1, 1)
        guard let gateRange = questLogSource.range(of: "if scope == .thisWeek"),
              let stripRange = questLogSource.range(of: "questLog.calendarStrip")
        else {
            XCTFail("Production strip gate missing")
            return
        }
        XCTAssertTrue(gateRange.lowerBound < stripRange.lowerBound)
        // WHY hidden otherwise: only thisWeek gates the strip.
        XCTAssertFalse(questLogSource.contains("scope == .thisMonth"))
        XCTAssertFalse(questLogSource.contains("scope == .thisQuarter"))
        XCTAssertFalse(questLogSource.contains("scope == .allTime"))
        XCTAssertTrue(questLogSource[gateRange.lowerBound...].contains("ChoreCalendarView"))
        XCTAssertTrue(questLogSource[gateRange.lowerBound...].contains("questLog.calendarStrip"))
        let weekAnchor = Date()
        let weekFilter = CalendarScopeFilterView(scope: .constant(.thisWeek), payoutDay: .sunday, calendarWeek: weekAnchor)
        XCTAssertEqual(weekFilter.calendarWeek, Optional(weekAnchor))
        XCTAssertEqual(weekFilter.payoutDay, .sunday)
        XCTAssertEqual(weekFilter.scope, .thisWeek)
        let payoutDay: PayoutDay = .sunday
        let referenceDate = Date()
        let weekStart = WeekMath.startOfWeek(for: referenceDate, payoutDay: payoutDay)
        let calendar = Calendar.iso8601UTC
        let weekDays = (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        XCTAssertEqual(weekDays.count, 7)
        let firstCode = WeekMath.weekdayCode(for: weekDays[0])
        let thirdCode = WeekMath.weekdayCode(for: weekDays[2])
        let template = QuestTemplateCache(
            recordName: "tmpl-cal-strip",
            familyRecordName: "fam-cal-strip",
            name: "Strip Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            specificDays: [firstCode, thirdCode],
            targetCount: 2,
            templateDescription: "Scheduled chore",
            scheduleType: QuestSchedule.specificDays.rawValue,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            createdByRecordName: "parent-cal-strip"
        )
        let quest = QuestCache(
            recordName: "quest-cal-strip",
            familyRecordName: "fam-cal-strip",
            assigneeRecordName: "hero-cal-strip",
            templateRecordName: "tmpl-cal-strip",
            weekOf: weekStart,
            questName: "Strip Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.specificDays.rawValue,
            targetCount: 2,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            descriptionText: nil,
            createdByRecordName: "parent-cal-strip"
        )
        let dueFlags = weekDays.map { quest.isScheduled(on: $0, template: template, payoutDay: payoutDay) }
        XCTAssertEqual(dueFlags.filter(\.self).count, 2)
        XCTAssertTrue(dueFlags[0])
        XCTAssertTrue(dueFlags[2])
        // WHY dots match: ChoreCalendarView lights dots via the same isScheduled production path.
        let stripView = ChoreCalendarView(quests: [quest], templates: [template], payoutDay: payoutDay)
        XCTAssertEqual(stripView.quests.count, 1)
        XCTAssertEqual(stripView.payoutDay, payoutDay)
        XCTAssertEqual(stripView.templates.count, 1)
        XCTAssertEqual(stripView.templates.first?.recordName, "tmpl-cal-strip")
    }

    func testCalendarShowsDueChores() {
        let payoutDay: PayoutDay = .sunday
        let referenceDate = Date()
        let weekStart = WeekMath.startOfWeek(for: referenceDate, payoutDay: payoutDay)
        let calendar = Calendar.iso8601UTC
        let weekDays = (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        XCTAssertEqual(weekDays.count, 7)

        let firstCode = WeekMath.weekdayCode(for: weekDays[0])
        let thirdCode = WeekMath.weekdayCode(for: weekDays[2])
        let template = QuestTemplateCache(
            recordName: "tmpl-calendar",
            familyRecordName: "fam-calendar",
            name: "Calendar Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            specificDays: [firstCode, thirdCode],
            targetCount: 2,
            templateDescription: "Scheduled chore",
            scheduleType: QuestSchedule.specificDays.rawValue,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            createdByRecordName: "parent-calendar"
        )
        let quest = QuestCache(
            recordName: "quest-calendar",
            familyRecordName: "fam-calendar",
            assigneeRecordName: "hero-calendar",
            templateRecordName: "tmpl-calendar",
            weekOf: weekStart,
            questName: "Calendar Chore",
            isActive: true,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.specificDays.rawValue,
            targetCount: 2,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            descriptionText: nil,
            createdByRecordName: "parent-calendar"
        )
        let quests = [quest]

        let dueFlags = weekDays.map { day in
            quests.contains { $0.isScheduled(on: day, template: template, payoutDay: payoutDay) }
        }
        XCTAssertEqual(dueFlags.filter(\.self).count, 2)
        XCTAssertTrue(dueFlags[0])
        XCTAssertFalse(dueFlags[1])
        XCTAssertTrue(dueFlags[2])

        let tappedDay = weekDays[0]
        let tappedChores = quests.filter { $0.isScheduled(on: tappedDay, template: template, payoutDay: payoutDay) }
        XCTAssertEqual(tappedChores.count, 1)
        XCTAssertEqual(tappedChores.first?.recordName, "quest-calendar")

        let emptyDay = weekDays[1]
        let emptyChores = quests.filter { $0.isScheduled(on: emptyDay, template: template, payoutDay: payoutDay) }
        XCTAssertTrue(emptyChores.isEmpty)

        // WHY inactive exclusion: expired rows must never light a dot.
        let inactive = QuestCache(
            recordName: "quest-calendar-off",
            familyRecordName: "fam-calendar",
            assigneeRecordName: "hero-calendar",
            templateRecordName: "tmpl-calendar",
            weekOf: weekStart,
            questName: "Off",
            isActive: false,
            goldReward: 100,
            xpReward: 10,
            rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.specificDays.rawValue,
            targetCount: 2,
            isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue,
            descriptionText: nil,
            createdByRecordName: "parent-calendar"
        )
        XCTAssertFalse(weekDays.contains { inactive.isScheduled(on: $0, template: template, payoutDay: payoutDay) })
    }

    func testCalendarNormalizesReferenceDateAndAvoidsEagerDetailLink() throws {
        // WHY stability: sub-second Date() inputs must collapse to one UTC startOfDay to avoid AttributeGraph layout loops.
        let instantA = Date(timeIntervalSince1970: 1_798_360_100.125)
        let instantB = Date(timeIntervalSince1970: 1_798_360_999.875)
        let viewA = ChoreCalendarView(quests: [], templates: [], payoutDay: .sunday, referenceDate: instantA)
        let viewB = ChoreCalendarView(quests: [], templates: [], payoutDay: .sunday, referenceDate: instantB)
        XCTAssertEqual(viewA.referenceDate, viewB.referenceDate)
        XCTAssertEqual(viewA.referenceDate, WeekMath.startOfDay(for: instantA))

        // WHY value-based route + UTC days: ChoreCalendarView uses lazy NavigationLink(value:) and formats UTC day numbers.
        let calendarSource = try productionSource(relativePath: "Project/Views/Quests/ChoreCalendarView.swift")
        XCTAssertTrue(calendarSource.contains("NavigationLink("))
        XCTAssertTrue(calendarSource.contains("value: ChoreDetailRoute("))
        XCTAssertFalse(calendarSource.contains("NavigationLink {"))
        XCTAssertFalse(calendarSource.contains(".navigationDestination(item:"))
        XCTAssertTrue(calendarSource.contains("Calendar.iso8601UTC.component(.day, from: day)"))

        let heroDetailSource = try productionSource(relativePath: "Project/Views/Guild/HeroDetailView.swift")
        XCTAssertFalse(heroDetailSource.contains("NavigationLink {"))
        XCTAssertFalse(heroDetailSource.contains(".navigationDestination(item:"))

        let heroInlineSource = try productionSource(relativePath: "Project/Views/Guild/HeroDetailInlineView.swift")
        XCTAssertFalse(heroInlineSource.contains("NavigationLink {"))
        XCTAssertFalse(heroInlineSource.contains(".navigationDestination(item:"))

        let mondayUTC = try XCTUnwrap(WeekMath.date(fromDayKey: "2026-12-21"))
        let saturdayUTC = try XCTUnwrap(WeekMath.date(fromDayKey: "2026-12-26"))
        XCTAssertEqual(WeekMath.weekdayCode(for: mondayUTC), "monday")
        XCTAssertEqual(Calendar.iso8601UTC.component(.day, from: mondayUTC), 21)
        XCTAssertEqual(WeekMath.weekdayCode(for: saturdayUTC), "saturday")
        XCTAssertEqual(Calendar.iso8601UTC.component(.day, from: saturdayUTC), 26)
    }

    func testParentNavigationChainRendersWithoutLayoutLoop() throws {
        let scopeKey = "questLog.calendarScope"
        let previousScope = UserDefaults.standard.object(forKey: scopeKey)
        UserDefaults.standard.set(CalendarScope.thisWeek.rawValue, forKey: scopeKey)
        defer {
            if let previousScope {
                UserDefaults.standard.set(previousScope, forKey: scopeKey)
            } else {
                UserDefaults.standard.removeObject(forKey: scopeKey)
            }
        }

        let defaults = UserDefaults.ephemeral()
        let cache = try CacheService(inMemory: true, defaults: defaults)
        SampleData.populate(cacheService: cache)
        let container = try XCTUnwrap(cache.container)

        let cloudKit = MockCloudKitService(zoneID: SampleData.zoneID)
        cloudKit.activeIsOwner = true
        let appState = AppState.testState(defaults: defaults)
        appState.cacheService = cache
        appState.family = SampleData.family
        appState.familyZoneID = SampleData.zoneID
        appState.currentProfile = SampleData.parentProfile
        appState.isZoneOwner = true
        appState.authStatus = .authenticated

        let xpService = XPService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let treasuryService = TreasuryService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let questService = QuestService(cloudKit: cloudKit, xpService: xpService, cacheService: cache, treasuryService: treasuryService, appState: appState)
        let familyService = FamilyService(cloudKit: cloudKit, appState: appState, questService: questService, cacheService: cache)
        let achievementService = AchievementService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let spendingService = SpendingService(cloudKit: cloudKit, cacheService: cache, appState: appState)
        let appSyncCoordinator = AppSyncCoordinator()
        let toastManager = ToastManager()
        let heroMaya = try XCTUnwrap(cache.fetchProfile(recordName: "hero_maya", family: "fam_garcia"))

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        @MainActor
        final class PathBox: ObservableObject {
            @Published var path = NavigationPath()
        }

        struct RouteHostView: View {
            @ObservedObject var pathBox: PathBox
            let hero: ProfileCache
            let spending: SpendingService

            var body: some View {
                NavigationStack(path: $pathBox.path) {
                    Text("Dashboard Root")
                        .navigationDestination(for: FamilyDashboardRoute.self) { route in
                            switch route {
                            case .heroDetail:
                                HeroDetailView(hero: hero, familyRecordName: "fam_garcia", spending: spending)
                            case .heroQuests:
                                QuestLogView(initialHero: hero, familyRecordName: "fam_garcia", profileRecordName: "parent_dad")
                            case .heroTreasury:
                                HeroLedgerView(hero: hero, familyRecordName: "fam_garcia", spending: spending)
                            case let .heroSavingsGoals(heroRecordName):
                                KidsSavingsGoalsView(familyRecordName: "fam_garcia", focusedProfileRecordName: heroRecordName)
                            }
                        }
                        .navigationDestination(for: ChoreDetailRoute.self) { route in
                            QuestDetailRouteView(route: route)
                        }
                }
            }
        }

        let pathBox = PathBox()
        let host = UIHostingController(
            rootView: RouteHostView(pathBox: pathBox, hero: heroMaya, spending: spendingService)
                .environment(appState)
                .environment(questService)
                .environment(familyService)
                .environment(treasuryService)
                .environment(achievementService)
                .environment(appSyncCoordinator)
                .environment(toastManager)
                .modelContainer(container)
        )
        window.rootViewController = host
        window.makeKeyAndVisible()

        func settle(_ label: String) {
            let start = Date()
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertLessThan(Date().timeIntervalSince(start), 2.0, "\(label) should settle without a layout loop")
        }

        settle("root")
        pathBox.path.append(FamilyDashboardRoute.heroDetail(heroRecordName: "hero_maya"))
        settle("heroDetail")
        pathBox.path.append(FamilyDashboardRoute.heroQuests(heroRecordName: "hero_maya"))
        settle("heroQuests")
        pathBox.path.append(ChoreDetailRoute(questRecordName: "quest_hero1_1", familyRecordName: "fam_garcia"))
        settle("choreDetail")

        for (label, sizeClass) in [("compact", UserInterfaceSizeClass.compact), ("regular", UserInterfaceSizeClass.regular)] {
            let dashboardHost = UIHostingController(
                rootView: FamilyDashboardView(spending: spendingService, familyRecordName: "fam_garcia", profileRecordName: "parent_dad")
                    .environment(\.horizontalSizeClass, sizeClass)
                    .environment(appState)
                    .environment(questService)
                    .environment(familyService)
                    .environment(treasuryService)
                    .environment(achievementService)
                    .environment(appSyncCoordinator)
                    .environment(toastManager)
                    .modelContainer(container)
            )
            window.rootViewController = dashboardHost
            let start = Date()
            dashboardHost.view.setNeedsLayout()
            dashboardHost.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertLessThan(Date().timeIntervalSince(start), 2.0, "FamilyDashboardView (\(label)) should settle cleanly")
        }
    }

    func testCalendarCompletionDotsAndRowStates() throws {
        let weekStart = try XCTUnwrap(WeekMath.date(fromDayKey: "2026-12-21"))
        let fixture = try makeCalendarCompletionFixture(weekStart: weekStart)
        let templates = fixture.templates
        let quests = fixture.quests
        let singleQuest = fixture.singleQuest
        let multiQuest = fixture.multiQuest
        let monday = fixture.monday
        let tuesday = fixture.tuesday
        let wednesday = fixture.wednesday
        let payoutDay: PayoutDay = .sunday

        // Empty completions: empty day is .none, scheduled days are .incomplete, rows are .upcoming.
        let initialView = ChoreCalendarView(quests: quests, templates: templates, completions: [], payoutDay: payoutDay, referenceDate: weekStart)
        XCTAssertEqual(initialView.dayDotState(for: tuesday), .none)
        XCTAssertEqual(initialView.dayDotState(for: monday), .incomplete)
        XCTAssertEqual(initialView.dayDotState(for: wednesday), .incomplete)
        XCTAssertEqual(initialView.rowStyle(for: singleQuest, on: monday), .upcoming)
        XCTAssertEqual(initialView.rowSubtitle(for: singleQuest, on: monday), "Due Today")

        // Pending single chore stays .incomplete on the day dot and shows .pendingReview on the row.
        let pendingLog = makeCompletionLog(id: "log-pending", quest: "quest-single", date: monday, weekOf: weekStart, status: .pending, mode: .parentVerify)
        let pendingView = ChoreCalendarView(quests: quests, templates: templates, completions: [pendingLog], payoutDay: payoutDay, referenceDate: weekStart)
        XCTAssertEqual(pendingView.dayDotState(for: monday), .incomplete)
        XCTAssertEqual(pendingView.rowStyle(for: singleQuest, on: monday), .pendingReview)
        XCTAssertEqual(pendingView.rowSubtitle(for: singleQuest, on: monday), "Awaiting Review")

        // Single verified + multi 1/2 approved: Monday all completed (.completed), Wednesday still .incomplete.
        let singleVerified = makeCompletionLog(id: "log-single-ok", quest: "quest-single", date: monday, weekOf: weekStart, status: .verified, mode: .parentVerify)
        let multiPart1 = makeCompletionLog(id: "log-multi-1", quest: "quest-multi", date: monday, weekOf: weekStart, status: .autoApproved, mode: .autoApprove)
        let partialView = ChoreCalendarView(quests: quests, templates: templates, completions: [singleVerified, multiPart1], payoutDay: payoutDay, referenceDate: weekStart)
        XCTAssertEqual(partialView.dayDotState(for: monday), .completed)
        XCTAssertEqual(partialView.dayDotState(for: wednesday), .incomplete)
        XCTAssertEqual(partialView.rowStyle(for: singleQuest, on: monday), .completed)
        XCTAssertEqual(partialView.rowSubtitle(for: singleQuest, on: monday), "Completed")
        XCTAssertEqual(partialView.rowStyle(for: multiQuest, on: monday), .completed)
        XCTAssertEqual(partialView.rowSubtitle(for: multiQuest, on: monday), "Completed · 1/2")
        XCTAssertEqual(partialView.rowStyle(for: multiQuest, on: wednesday), .upcoming)
        XCTAssertEqual(partialView.rowSubtitle(for: multiQuest, on: wednesday), "Due Today · 1/2")

        // Mixed day: single verified + multi 0/2 -> Monday dot stays .incomplete until both finish.
        let mixedView = ChoreCalendarView(quests: quests, templates: templates, completions: [singleVerified], payoutDay: payoutDay, referenceDate: weekStart)
        XCTAssertEqual(mixedView.dayDotState(for: monday), .incomplete)

        // Multi 2/2 approved: both Monday and Wednesday turn .completed.
        let multiPart2 = makeCompletionLog(id: "log-multi-2", quest: "quest-multi", date: wednesday, weekOf: weekStart, status: .autoApproved, mode: .autoApprove)
        let completeView = ChoreCalendarView(
            quests: quests,
            templates: templates,
            completions: [singleVerified, multiPart1, multiPart2],
            payoutDay: payoutDay,
            referenceDate: weekStart
        )
        XCTAssertEqual(completeView.dayDotState(for: monday), .completed)
        XCTAssertEqual(completeView.dayDotState(for: wednesday), .completed)
        XCTAssertEqual(completeView.rowStyle(for: multiQuest, on: wednesday), .completed)
        XCTAssertEqual(completeView.rowSubtitle(for: multiQuest, on: wednesday), "Completed · 2/2")
    }

    func testCalendarCompletionSourceContracts() throws {
        let calendarSource = try productionSource(relativePath: "Project/Views/Quests/ChoreCalendarView.swift")
        XCTAssertFalse(calendarSource.contains("EffortDotsView"))
        XCTAssertTrue(calendarSource.contains("DesignSystemConstants.Colors.accentBlue"))
        XCTAssertTrue(calendarSource.contains("DesignSystemConstants.Colors.primaryGreen"))
        XCTAssertTrue(calendarSource.contains(".opacity(0.22)"))
        XCTAssertTrue(calendarSource.contains(".strokeBorder("))

        let questLogSource = try productionSource(relativePath: "Project/Views/Guild/QuestLogView.swift")
        XCTAssertTrue(questLogSource.contains("completions: cachedCompletions"))

        let myChoresSource = try productionSource(relativePath: "Project/Views/Quests/MyChoresView.swift")
        XCTAssertTrue(myChoresSource.contains("completions: profileLogs"))
    }

    private struct CalendarCompletionFixture {
        let monday: Date
        let tuesday: Date
        let wednesday: Date
        let singleQuest: QuestCache
        let multiQuest: QuestCache
        let quests: [QuestCache]
        let templates: [QuestTemplateCache]
    }

    private func makeCalendarCompletionFixture(weekStart: Date) throws -> CalendarCompletionFixture {
        let calendar = Calendar.iso8601UTC
        let monday = weekStart
        let tuesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: weekStart))
        let wednesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: weekStart))
        let monCode = WeekMath.weekdayCode(for: monday)
        let wedCode = WeekMath.weekdayCode(for: wednesday)

        let singleTemplate = QuestTemplateCache(
            recordName: "tmpl-single", familyRecordName: "fam-cal", name: "Single Chore", isActive: true,
            goldReward: 500, xpReward: 20, rarity: QuestRarity.common.rawValue, specificDays: [monCode],
            targetCount: 1, templateDescription: "Single day", scheduleType: QuestSchedule.specificDays.rawValue,
            isAllOrNothing: false, approvalMode: ApprovalMode.parentVerify.rawValue, createdByRecordName: "parent-cal"
        )
        let singleQuest = QuestCache(
            recordName: "quest-single", familyRecordName: "fam-cal", assigneeRecordName: "hero-cal",
            templateRecordName: "tmpl-single", weekOf: weekStart, questName: "Single Chore", isActive: true,
            goldReward: 500, xpReward: 20, rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.specificDays.rawValue, targetCount: 1, isAllOrNothing: false,
            approvalMode: ApprovalMode.parentVerify.rawValue, descriptionText: nil, createdByRecordName: "parent-cal"
        )
        let multiTemplate = QuestTemplateCache(
            recordName: "tmpl-multi", familyRecordName: "fam-cal", name: "Multi Chore", isActive: true,
            goldReward: 1000, xpReward: 40, rarity: QuestRarity.common.rawValue, specificDays: [monCode, wedCode],
            targetCount: 2, templateDescription: "Mon and Wed", scheduleType: QuestSchedule.specificDays.rawValue,
            isAllOrNothing: false, approvalMode: ApprovalMode.autoApprove.rawValue, createdByRecordName: "parent-cal"
        )
        let multiQuest = QuestCache(
            recordName: "quest-multi", familyRecordName: "fam-cal", assigneeRecordName: "hero-cal",
            templateRecordName: "tmpl-multi", weekOf: weekStart, questName: "Multi Chore", isActive: true,
            goldReward: 1000, xpReward: 40, rarity: QuestRarity.common.rawValue,
            scheduleType: QuestSchedule.specificDays.rawValue, targetCount: 2, isAllOrNothing: false,
            approvalMode: ApprovalMode.autoApprove.rawValue, descriptionText: nil, createdByRecordName: "parent-cal"
        )
        return CalendarCompletionFixture(
            monday: monday, tuesday: tuesday, wednesday: wednesday,
            singleQuest: singleQuest, multiQuest: multiQuest,
            quests: [singleQuest, multiQuest], templates: [singleTemplate, multiTemplate]
        )
    }

    private func makeCompletionLog(
        id: String,
        quest: String,
        date: Date,
        weekOf: Date,
        status: VerificationStatus,
        mode: ApprovalMode
    ) -> QuestCompletionCache {
        QuestCompletionCache(
            recordName: id, questRecordName: quest, familyRecordName: "fam-cal",
            completerRecordName: "hero-cal", completedDate: date, weekOf: weekOf,
            verificationStatus: status.rawValue, approvalMode: mode.rawValue,
            verifiedByRecordName: status == .verified ? "parent-cal" : nil,
            verifiedDate: status == .verified ? date : nil
        )
    }

    /// WHY file location: tests resolve production sources from the workspace root via the test file path.
    private func productionSource(relativePath: String) throws -> String {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let projectRoot = testFileURL.deletingLastPathComponent().deletingLastPathComponent()
        let targetURL = projectRoot.appendingPathComponent(relativePath)
        return try String(contentsOf: targetURL, encoding: .utf8)
    }
}
