// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import AppKit
import SwiftUI
import PowerCore

/// Creates the main window. The configuration is the one the lab renders
/// proved on macOS 27.2: full-size content, a unified `NSToolbar`, transparent title bar and the hosting view as
/// content, so SwiftUI `navigationTitle` and `.toolbar` reach the window. No forced appearance: light and dark follow
/// the system.
@MainActor enum MainWindowController {
    static let defaultSize = NSSize(width: 1000, height: 720)
    /// The one minimum width of the window. Page tabs no longer set it: when the segmented tabs do not fit the toolbar
    /// they turn into a pop-up (`WindowToolbarSpace`), so nothing reaches AppKit's overflow menu at any width. Measured
    /// on macOS 27.2 at 940 pt, Russian and English, column open and collapsed: every page keeps all of its toolbar
    /// items in the row (`WindowShellRenderTests.testNoToolbarItemOverflowsAtMinimumWidth`); the five Russian Settings
    /// tabs themselves need 962 pt beside the open column and 802 pt beside the rail. Below the quick-menu builder's
    /// breakpoint its preview moves under the builder (`QuickPanelBuilder.wideWidth`).
    static let minimumSize = NSSize(width: 940, height: 560)
    static let frameName = "TilveroMainWindow.v2"

    /// - remembersFrame: false in tests, so no window frame is written to the test runner's defaults.
    static func makeWindow(model: TilveroModel, remembersFrame: Bool = true) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: defaultSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        configure(window)
        let host = NSHostingView(rootView: MainWindowView(model: model))
        host.sceneBridgingOptions = [.title, .toolbars]
        // No min/ideal/max sizing from SwiftUI: those three extra passes over the whole page on every frame made the
        // sidebar animation and window resizing stutter. The window's minimum is set directly below.
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(defaultSize)
        window.contentMinSize = minimumSize
        window.center()
        if remembersFrame { window.setFrameAutosaveName(frameName) }
        return window
    }

    /// Window chrome shared by the app and the render tests.
    static func configure(_ window: NSWindow) {
        window.title = AppIdentity.displayName
        window.titlebarAppearsTransparent = true
        window.toolbar = NSToolbar(identifier: "TilveroMainWindow")
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.appearance = nil
    }
}
