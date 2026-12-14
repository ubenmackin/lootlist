//
//  ChoreRotationService.swift
//  LootList
//
//  Created by Ben Mackin on 12/13/26.
//

import Foundation

nonisolated enum ChoreRotationService {
    static func nextAssignee(
        templateRecordName: String,
        history: [String: [String]],
        eligibleHeroes: [String]
    ) -> String? {
        guard !eligibleHeroes.isEmpty else { return nil }
        let candidates = Set(eligibleHeroes)
        let assignments = history[templateRecordName] ?? []
        var counts: [String: Int] = Dictionary(uniqueKeysWithValues: candidates.map { ($0, 0) })
        for assignee in assignments where counts[assignee] != nil {
            counts[assignee, default: 0] += 1
        }
        // WHY deterministic tie-break: alphabetical order keeps rotation stable across devices without extra state.
        return candidates.sorted().min {
            let lhsCount = counts[$0, default: 0]
            let rhsCount = counts[$1, default: 0]
            if lhsCount != rhsCount {
                return lhsCount < rhsCount
            }
            return $0 < $1
        }
    }
}
