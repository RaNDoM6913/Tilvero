// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import Foundation

/// Which dormant or in-progress surfaces this build shows. Resolved once at launch and stored on the model, so the
/// quick menu and the window read the same value. A flag only hides UI: permission to write stays with
/// `HardwareQualification`, each service's own `allowed` state and `launchPolicy.monitoringOnly`.
struct FeatureFlags: Equatable, Sendable {
    /// Quick-menu Modes tab and the mode editor.
    var modes = false
    /// "Profiles & schedules" and schedule evaluation.
    var profilesAndSchedules = false
    /// Fan controls (they also need hardware qualification, or the simulation).
    var fanControls = false
    /// Simulation panel and the DEMO badge.
    var simulationControls = false
    /// Settings › Features (today's Setup page).
    var setupPage = true

    /// Pure resolution, so every build kind is testable.
    /// - development: debug and laboratory builds (`QuickPanelSection.showsDevelopmentSections`).
    static func resolve(development: Bool, isDemo: Bool, canShowSetup: Bool) -> FeatureFlags {
        FeatureFlags(modes: development,
                     profilesAndSchedules: development,
                     fanControls: development || isDemo,
                     simulationControls: isDemo,
                     setupPage: canShowSetup)
    }
}
