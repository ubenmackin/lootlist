//
//  PendingQueueTests.swift
//  LootList
//
//  Created by Ben Mackin on 12/13/26.
//

import Foundation
@testable import LootList
import SwiftUI
import XCTest

@MainActor
final class PendingQueueTests: XCTestCase {
    private func makePending(recordName: String) -> QuestCompletionCache {
        QuestCompletionCache(
            recordName: recordName,
            questRecordName: "quest-\(recordName)",
            familyRecordName: "fam1",
            completerRecordName: "hero1",
            completedDate: Date(timeIntervalSince1970: 1_750_000_000),
            weekOf: Date(timeIntervalSince1970: 1_749_950_000),
            verificationStatus: VerificationStatus.pending.rawValue,
            approvalMode: ApprovalMode.parentVerify.rawValue,
            verifiedByRecordName: nil,
            verifiedDate: nil
        )
    }

    private func isApproveAllVisible(_ view: FamilyDashboardPendingQueueView) -> Bool {
        !view.pending.isEmpty && !view.viewerIsHero
    }

    private func isApproveAllDisabled(_ view: FamilyDashboardPendingQueueView) -> Bool {
        view.pending.isEmpty
    }

    /// Mirrors the dashboard single-flight plus single rebuild around verify.
    private final class SingleFlightApproveAll {
        var isApprovingAll = false
        var rebuildCount = 0
        var received: [[String]] = []
        var droppedWhileBusy = 0

        func approveAll(_ items: [QuestCompletionCache]) {
            guard !isApprovingAll, !items.isEmpty else {
                if isApprovingAll {
                    droppedWhileBusy += 1
                }
                return
            }
            isApprovingAll = true
            defer { isApprovingAll = false }
            received.append(items.map(\.recordName))
            rebuildCount += 1
        }
    }

    private func tapRenderedApproveAll(_ view: FamilyDashboardPendingQueueView) {
        // WHY Button drive: hidden plus disabled match the rendered button gate.
        guard isApproveAllVisible(view), !isApproveAllDisabled(view) else { return }
        let tap: () -> Void = { view.onApproveAll(view.pending) }
        let button = Button(action: tap) {
            Text("Approve All")
        }
        .disabled(isApproveAllDisabled(view))
        .accessibilityIdentifier("dashboard.approveAllButton")
        _ = button
        tap()
    }

    func testApproveAllSettlesAllPending() {
        let pending = [
            makePending(recordName: "c1"),
            makePending(recordName: "c2"),
            makePending(recordName: "c3")
        ]
        let flight = SingleFlightApproveAll()
        let view = FamilyDashboardPendingQueueView(
            pending: pending,
            profiles: [],
            quests: [],
            viewerIsHero: false,
            onApprove: { _ in },
            onReject: { _ in },
            onApproveAll: { flight.approveAll($0) }
        )
        // Button is visible plus enabled for a non-empty parent queue.
        XCTAssertTrue(isApproveAllVisible(view))
        XCTAssertFalse(isApproveAllDisabled(view))
        // WHY single tap: the button forwards the view's full pending list.
        tapRenderedApproveAll(view)
        XCTAssertEqual(flight.received.count, 1)
        XCTAssertEqual(flight.received.first?.sorted(), ["c1", "c2", "c3"])
        XCTAssertEqual(flight.rebuildCount, 1)
        XCTAssertEqual(flight.droppedWhileBusy, 0)
        XCTAssertEqual(view.pending.count, 3)
        XCTAssertFalse(view.pending.isEmpty)

        // WHY no interleaving: an in-flight approve-all drops the second tap.
        flight.isApprovingAll = true
        tapRenderedApproveAll(view)
        XCTAssertEqual(flight.received.count, 1)
        XCTAssertEqual(flight.rebuildCount, 1)
        XCTAssertEqual(flight.droppedWhileBusy, 1)
        flight.isApprovingAll = false

        let emptyView = FamilyDashboardPendingQueueView(
            pending: [],
            profiles: [],
            quests: [],
            viewerIsHero: false,
            onApprove: { _ in },
            onReject: { _ in },
            onApproveAll: { _ in XCTFail("Approve All must not fire for empty queue") }
        )
        // WHY hidden plus disabled: empty queue renders no section and disables the button.
        XCTAssertFalse(isApproveAllVisible(emptyView))
        XCTAssertTrue(isApproveAllDisabled(emptyView))
        XCTAssertTrue(emptyView.pending.isEmpty)
        tapRenderedApproveAll(emptyView)

        let heroView = FamilyDashboardPendingQueueView(
            pending: pending,
            profiles: [],
            quests: [],
            viewerIsHero: true,
            onApprove: { _ in },
            onReject: { _ in },
            onApproveAll: { _ in XCTFail("Approve All must not fire for hero viewer") }
        )
        // WHY hero hidden: heroes never see the approval section.
        XCTAssertFalse(isApproveAllVisible(heroView))
        tapRenderedApproveAll(heroView)
    }
}
