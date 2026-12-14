//
//  EffortDotsView.swift
//  LootList
//
//  Created by Ben Mackin on 12/14/26.
//

import SwiftUI

/// Display-only effort indicator rendering 1-3 dots. No payout scaling.
struct EffortDotsView: View {
    let effortLevel: Int

    private var clampedLevel: Int {
        min(max(effortLevel, 1), 3)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0 ..< clampedLevel, id: \.self) { index in
                Circle()
                    .fill(Color(DesignSystemConstants.Colors.pendingAmber))
                    .frame(width: 6, height: 6)
                    .accessibilityIdentifier("effortDots.dot-\(index)")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("effortDots")
        .accessibilityLabel("Effort level \(clampedLevel) of 3")
        .accessibilityValue("\(clampedLevel) out of 3 effort dots")
    }
}
