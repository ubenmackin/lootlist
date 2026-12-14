//
//  PayoutPolicy.swift
//  LootList
//
//  Created by Ben Mackin on 7/21/26.
//

import Foundation

enum PayoutPolicy: String, Codable, CaseIterable, Sendable {
    case perQuest
    case allOrNothing
    case realTime

    var displayName: String {
        switch self {
        case .perQuest: "Payday (Standard)"
        case .allOrNothing: "All-or-Nothing (Advanced)"
        case .realTime: "Real-Time (Advanced)"
        }
    }

    var subtitle: String {
        switch self {
        case .perQuest: "Payday standard: money is earned per quest and settled in one batched weekly payout."
        case .allOrNothing: "Advanced: hero must complete 100% of assigned weekly quests to receive their allowance."
        case .realTime: "Advanced: each quest completion is settled and ready for payout immediately."
        }
    }

    var iconSystemName: String {
        switch self {
        case .perQuest: "banknote"
        case .allOrNothing: "trophy.fill"
        case .realTime: "bolt.circle.fill"
        }
    }

    /// Advanced payout modes hidden when Simple Mode is on; Payday standard always stays visible.
    var isAdvanced: Bool {
        switch self {
        case .allOrNothing, .realTime: true
        case .perQuest: false
        }
    }

    /// Single default for new families so onboarding lands on the predictable Payday standard.
    static var defaultForNewFamilies: PayoutPolicy { .perQuest }
}
