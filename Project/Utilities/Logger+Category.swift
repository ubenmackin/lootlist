//
//  Logger+Category.swift
//  LootList
//
//  Created by Ben Mackin on 9/08/26.
//

import Foundation
import os

extension Logger {
    init(category: String, subsystem: String = Bundle.main.bundleIdentifier ?? "LootList") {
        self.init(subsystem: subsystem, category: category)
    }

    func warning(_ message: String, family: String, zone: String) {
        log(level: .default, "\(message, privacy: .public) family=\(family, privacy: .private) zone=\(zone, privacy: .private)")
    }

    func info(_ message: String, family: String, zone: String) {
        log(level: .info, "\(message, privacy: .public) family=\(family, privacy: .private) zone=\(zone, privacy: .private)")
    }

    func error(_ message: String, family: String, zone: String) {
        log(level: .error, "\(message, privacy: .public) family=\(family, privacy: .private) zone=\(zone, privacy: .private)")
    }
}
