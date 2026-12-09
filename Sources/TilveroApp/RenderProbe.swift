// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import CoreGraphics

/// Test-only body-evaluation counter. A few key views call `RenderProbe.hit(_:)` from `body`; debug builds count
/// while a test has switched it on (`RenderInvalidationTests`), release builds compile it to nothing. It measures what
/// SwiftUI actually re-rendered after one model or service change, the cost the state split is meant to cut.
@MainActor enum RenderProbe {
    #if DEBUG
    static var isEnabled = false
    private(set) static var counts: [String: Int] = [:]
    /// The last text each `StudioText` id drew while enabled: a render test reads what is on screen, not a helper's result.
    private(set) static var texts: [String: String] = [:]
    /// Whether each readout id was last drawn as the value macOS holds now (primary) or as one not confirmed (dimmed).
    private(set) static var heldReadouts: [String: Bool] = [:]
    /// The last window frame of each probed view id while enabled (placement tests).
    private(set) static var frames: [String: CGRect] = [:]
    static func reset() { counts = [:]; texts = [:]; heldReadouts = [:]; frames = [:] }
    #endif

    @inline(__always) static func hit(_ name: @autoclosure () -> String) {
        #if DEBUG
        guard isEnabled else { return }
        counts[name(), default: 0] += 1
        #endif
    }

    @inline(__always) static func text(_ id: @autoclosure () -> String, _ value: @autoclosure () -> String) {
        #if DEBUG
        guard isEnabled else { return }
        texts[id()] = value()
        #endif
    }

    @inline(__always) static func held(_ id: @autoclosure () -> String, _ value: Bool) {
        #if DEBUG
        guard isEnabled else { return }
        heldReadouts[id()] = value
        #endif
    }

    @inline(__always) static func frame(_ id: @autoclosure () -> String, _ value: CGRect) {
        #if DEBUG
        guard isEnabled else { return }
        frames[id()] = value
        #endif
    }
}
