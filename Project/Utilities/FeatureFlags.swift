//
//  FeatureFlags.swift
//  LootList
//
//  Created by Ben Mackin on 8/24/26.
//

import Foundation
import Observation
import SwiftUI

/// Device-local feature toggles. Flags hide UI surfaces only — the code behind
/// them remains compiled and functional so any surface can be switched back on
/// without recovery work.
enum FeatureFlags {
    fileprivate static let rpgImmersiveKey = "featureflags.rpgImmersive"
    fileprivate static let simpleSavingsModeKey = "featureflags.simpleSavingsMode"

    /// Toggles the fantasy-RPG presentation layer (off by default for utility-first UI).
    static var rpgImmersive: Bool {
        get { UserDefaults.standard.bool(forKey: rpgImmersiveKey) }
        set { UserDefaults.standard.set(newValue, forKey: rpgImmersiveKey) }
    }

    /// Single owner for RPG visibility; views read this instead of the toggle directly.
    static var isRpgVisible: Bool { rpgImmersive }

    /// Returns false while hidden, otherwise evaluates content.
    static func gate(_ content: () -> Bool) -> Bool {
        guard isRpgVisible else { return false }
        return content()
    }

    /// Hides the advanced save buckets while on (on for fresh installs).
    static var simpleSavingsMode: Bool {
        get {
            // WHY missing-key check: bool(forKey:) returns false for absent keys,
            // which would expose advanced buckets on fresh installs.
            if UserDefaults.standard.object(forKey: simpleSavingsModeKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: simpleSavingsModeKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: simpleSavingsModeKey) }
    }

    /// Seeds fresh-install defaults without overwriting stored values.
    /// Invoked by `configureForStartup` from `LootListApp.init` and by
    /// `FeatureFlagsStore.init` so a fresh install resolves Simple Mode on
    /// before any view reads the flag.
    static func register(defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            rpgImmersiveKey: false,
            simpleSavingsModeKey: true
        ])
    }

    /// App-launch hook — invokes `register(defaults:)` on the shared suite so
    /// fresh installs default Simple Mode on. Called from `LootListApp.init`.
    /// Safe to call more than once; registration never overwrites a stored opt-out.
    static func configureForStartup(defaults: UserDefaults = .standard) {
        register(defaults: defaults)
    }
}

/// Observable counterpart to `FeatureFlags` for SwiftUI auto-refresh.
///
/// WHY observable store: the static reads UserDefaults on every access but never
/// notifies, so views reading `FeatureFlags.rpgImmersive` directly in `body`
/// keep stale chrome until relaunch. Views that read this store via the
/// environment (`@Environment(FeatureFlagsStore.self)`) refresh on toggle mid-run.
///
/// WHY shared key: the store persists through the same UserDefaults key that the
/// `@AppStorage("featureflags.rpgImmersive")` in settings views uses, so a toggle
/// from either surface converges on one value. External `@AppStorage` writes
/// bypass the store, so call `refreshFromDefaults()` on appear or after a
/// settings change to pull them in.
///
/// Inject via `.environment(FeatureFlagsStore())` at the root and read via
/// `@Environment(FeatureFlagsStore.self) var flags` alongside the static for
/// non-view code.
@MainActor
@Observable
final class FeatureFlagsStore {
    /// UserDefaults key shared with the `@AppStorage` settings toggle.
    static let rpgImmersiveDefaultsKey = FeatureFlags.rpgImmersiveKey
    static let simpleSavingsModeDefaultsKey = FeatureFlags.simpleSavingsModeKey

    var rpgImmersive: Bool {
        didSet {
            guard oldValue != rpgImmersive else { return }
            defaults.set(rpgImmersive, forKey: Self.rpgImmersiveDefaultsKey)
            FeatureFlags.rpgImmersive = rpgImmersive
        }
    }

    var simpleSavingsMode: Bool {
        didSet {
            guard oldValue != simpleSavingsMode else { return }
            defaults.set(simpleSavingsMode, forKey: Self.simpleSavingsModeDefaultsKey)
            FeatureFlags.simpleSavingsMode = simpleSavingsMode
        }
    }

    @ObservationIgnored
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        // WHY seed registration domain: fresh installs resolve on without
        // overwriting a stored opt-out.
        FeatureFlags.register(defaults: defaults)
        self.defaults = defaults
        self.rpgImmersive = defaults.bool(forKey: Self.rpgImmersiveDefaultsKey)
        // WHY missing-key fallback: a fresh defaults suite stores nothing yet,
        // so Simple Mode stays on until the user explicitly opts out.
        if defaults.object(forKey: Self.simpleSavingsModeDefaultsKey) == nil {
            self.simpleSavingsMode = true
        } else {
            self.simpleSavingsMode = defaults.bool(forKey: Self.simpleSavingsModeDefaultsKey)
        }
    }

    /// Pulls external writes (e.g. a settings `@AppStorage` toggle) into the
    /// observed property so injected views refresh mid-run.
    func refreshFromDefaults() {
        let current = defaults.bool(forKey: Self.rpgImmersiveDefaultsKey)
        if current != rpgImmersive {
            rpgImmersive = current
        }
        // WHY missing-key fallback: an external toggle with default true may
        // leave no stored value; treat absence as on so refresh converges.
        let currentSimple: Bool = if defaults.object(forKey: Self.simpleSavingsModeDefaultsKey) == nil {
            true
        } else {
            defaults.bool(forKey: Self.simpleSavingsModeDefaultsKey)
        }
        if currentSimple != simpleSavingsMode {
            simpleSavingsMode = currentSimple
        }
    }

    func setRPGImmersive(_ value: Bool) {
        rpgImmersive = value
    }

    func setSimpleSavingsMode(_ value: Bool) {
        simpleSavingsMode = value
    }
}
