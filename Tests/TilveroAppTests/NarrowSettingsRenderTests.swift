// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import XCTest
import AppKit
import SwiftUI
import PowerCore
@testable import TilveroApp

/// Settings › Quick menu in a narrow window (owner report 2026-12-07): the layout presets wrapped letter by letter
/// and the page tabs ran out of room. Fixture data only; no production preferences, journals or control services.
@MainActor final class NarrowSettingsRenderTests: XCTestCase {
    private var savedArguments: [String: Any] = [:]

    override func setUp() async throws {
        savedArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(savedArguments.merging(["language": "ru"]) { _, value in value },
                                               forName: UserDefaults.argumentDomain)
    }
    override func tearDown() async throws {
        UserDefaults.standard.setVolatileDomain(savedArguments, forName: UserDefaults.argumentDomain)
    }

    private func fitting<V: View>(_ view: V, width: CGFloat?) -> NSSize {
        let host = NSHostingController(rootView: view.environment(\.locale, L10n.locale).font(.system(size: 13)))
        return host.sizeThatFits(in: NSSize(width: width ?? 10_000, height: 10_000))
    }

    private func setLanguage(_ language: String, model: TilveroModel) {
        UserDefaults.standard.setVolatileDomain(savedArguments.merging(["language": language]) { _, value in value },
                                               forName: UserDefaults.argumentDomain)
        model.language = language
    }

    /// The builder's minimum is measured from the strings; below `wideWidth` the preview moves under the builder
    /// instead of squeezing it. At the default window size with the column open both stay side by side (the usual look).
    func testBuilderBreakpointKeepsTheUsualLookAtTheDefaultSize() throws {
        let suite = TestDefaults.name("NarrowBreakpoint"), preferences = TestDefaults.defaults(suite)
        defer { TestDefaults.remove(suite) }
        let model = TilveroModel(isDemo: true, preferences: preferences)
        let page = MainWindowController.defaultSize.width - WindowColumn.inset(progress: 0)
            - WindowTheme.pagePadding.leading - WindowTheme.pagePadding.trailing
        for language in ["ru", "en"] {
            setLanguage(language, model: model)
            XCTAssertGreaterThanOrEqual(QuickPanelBuilder.controlsMinWidth, 300, language)
            XCTAssertEqual(QuickPanelBuilder.wideWidth, QuickPanelBuilder.controlsMinWidth + 24 + QuickPanelMetrics.width, language)
            XCTAssertGreaterThanOrEqual(page, QuickPanelBuilder.wideWidth, "side by side at the default size, \(language)")
        }
    }

    /// At the builder's narrowest width (Russian, the longest names) every preset capsule stays one line: whole
    /// capsules move to a second row, a name never wraps letter by letter.
    func testPresetCapsulesNeverWrapTheirNames() throws {
        let suite = TestDefaults.name("NarrowBuilder"), preferences = TestDefaults.defaults(suite)
        defer { TestDefaults.remove(suite) }
        let model = TilveroModel(isDemo: true, preferences: preferences)
        setLanguage("ru", model: model)
        let row = OverviewPresetRow(model: model, expanded: .constant(nil))
        let line = fitting(row, width: 2000).height
        XCTAssertGreaterThan(line, 20)
        XCTAssertLessThan(line, 40, "one row of single-line capsules at a wide width")
        // The narrowest content width the builder can get: its minimum in the side-by-side layout (the stacked layout
        // gives it the whole page, which is wider).
        let narrowest = QuickPanelBuilder.controlsMinWidth - 2 * WindowTheme.tilePadding
        let narrow = fitting(row, width: narrowest).height
        XCTAssertLessThanOrEqual(narrow, 2 * line + OverviewPresetRow.spacing + 0.5, "at most two rows of single-line capsules")
        // Even far below anything the window allows, a capsule keeps one line (rows only grow by whole capsules).
        let tiny = fitting(row, width: 120).height
        XCTAssertLessThanOrEqual(tiny, 4 * line + 3 * OverviewPresetRow.spacing + 0.5)
    }

    /// PNGs of the real composited window for the owner, written only when `NARROW_SETTINGS_OUT` is set (display must
    /// be awake; windows flash on screen): the minimum width, one point below the side-by-side breakpoint, the breakpoint and a wide
    /// window, Russian, light.
    func testNarrowSettingsGallery() async throws {
        guard let path = ProcessInfo.processInfo.environment["NARROW_SETTINGS_OUT"] else { throw XCTSkip("NARROW_SETTINGS_OUT is not set") }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixture = try await WindowFixture.make()
        defer { fixture.cleanup() }
        let model = fixture.model
        setLanguage("ru", model: model)
        model.navigation.sidebarCollapsed = false
        model.navigation.navigate(to: .settings(.quickPanel))
        let chrome = WindowColumn.inset(progress: 0) + WindowTheme.pagePadding.leading + WindowTheme.pagePadding.trailing
        let widths: [(String, CGFloat)] = [("narrowest", MainWindowController.minimumSize.width),
                                           ("breakpoint-minus-1", (chrome + QuickPanelBuilder.wideWidth - 1).rounded(.down)),
                                           ("breakpoint", (chrome + QuickPanelBuilder.wideWidth).rounded(.up)),
                                           ("wide", 1240)]
        for (name, width) in widths {
            // The window's own minimum is left off so the point below the breakpoint can be shown.
            let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: width, height: 900),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            MainWindowController.configure(window)
            window.appearance = NSAppearance(named: .aqua)
            // The real Settings › Quick menu page in the real shell, with all five tabs (the signed app's set; the
            // fixture build hides Features).
            let root = WindowThemeResolver {
                WindowShell(model: model) {
                    WindowTabbedPage { SettingsTabPicker(selection: .constant(.quickPanel), tabs: SettingsPage.allCases) } content: {
                        SettingsQuickMenuPane(model: model).background { WindowCanvas().ignoresSafeArea() }
                    }
                    .navigationTitle(WindowSection.entry(.settings).title)
                }
            }.environment(\.locale, L10n.locale).font(.system(size: 13))
            let host = NSHostingView(rootView: root)
            host.sceneBridgingOptions = [.title, .toolbars]
            host.sizingOptions = []
            window.contentView = host
            window.setContentSize(NSSize(width: width, height: 900))
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            try? await Task.sleep(for: .seconds(2))
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l\(window.windowNumber)",
                                 output.appendingPathComponent("settings-quick-menu-ru-\(name)-\(Int(width)).png").path]
            try capture.run(); capture.waitUntilExit()
            window.close()
        }
        XCTAssertFalse(model.keepAwake.hasOwnedAssertion)
    }
}
