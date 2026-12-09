// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import XCTest
import SwiftUI
import AppKit
import PowerCore
import PowerTelemetry
import ComfortBackends
@testable import TilveroApp

/// Render fakes: never the real display, audio or lid.
private struct InertDisplay: DisplayBrightnessTransport {
    func read() async throws -> DisplayBrightnessReading { throw ComfortBackendError.unavailable }
    func set(_ value: Double, displayID: UInt32) async throws { throw ComfortBackendError.unavailable }
}
private struct InertAudio: OutputVolumeTransport {
    private final class Sub: ComfortSubscription, @unchecked Sendable { func cancel() {} }
    func defaultOutput() async throws -> OutputVolumeReading { throw ComfortBackendError.unavailable }
    func volume(deviceUID: String) async throws -> Double? { throw ComfortBackendError.deviceMissing }
    func setVolume(_ value: Double, deviceUID: String) async throws { throw ComfortBackendError.unavailable }
    func observeDefaultOutputChanges(_ handler: @escaping @Sendable () -> Void) -> any ComfortSubscription { Sub() }
}
private final class InertClamshell: LidComfortClamshell, @unchecked Sendable {
    private final class Sub: ComfortSubscription, @unchecked Sendable { func cancel() {} }
    func sample() -> ClamshellSample { ClamshellSample(lidClosed: false, causesSleep: true) }
    func observe(_ handler: @escaping @Sendable (ClamshellSample) -> Void) -> any ComfortSubscription { Sub() }
}

/// Drives the preview's follow request like the editor does.
@MainActor @Observable private final class FollowDriver { var follow = PassiveQuickPanelPreview.Follow(row: .overviewAwake) }
@MainActor private struct FollowHost: View {
    let model: TilveroModel
    let driver: FollowDriver
    var body: some View { PassiveQuickPanelPreview(model: model, presets: model.quickPresets.presets, follow: driver.follow) }
}

/// Settings › Quick menu › Sleep presets: one full-size quick-menu preview with clickable tabs that follows the group
/// being edited (owner request 2026-12-07), and chips that reorder by dragging. Fixture data only; no production preferences, journals or control
/// services, and nothing here changes charging, power or sleep.
@MainActor final class QuickPresetsPreviewRenderTests: XCTestCase {
    private var savedArguments: [String: Any] = [:]
    override func setUp() async throws {
        savedArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(savedArguments.merging(["language": "ru"]) { _, value in value },
                                               forName: UserDefaults.argumentDomain)
    }
    override func tearDown() async throws {
        UserDefaults.standard.setVolatileDomain(savedArguments, forName: UserDefaults.argumentDomain)
    }

    private struct Rig {
        let model: TilveroModel
        let cleanup: () -> Void
    }
    /// The lid switch and Screen and sound available (fakes), sleep and Keep Awake on in-memory transports.
    private func rig(comfort: Bool = true) -> Rig {
        let suite = TestDefaults.name("PresetsPreview"), prefs = TestDefaults.defaults(suite)
        prefs.set(false, forKey: "historyEnabled")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let service = LidComfortService(display: InertDisplay(), audio: InertAudio(), clamshell: InertClamshell(), defaults: prefs, allowed: comfort)
        let model = TilveroModel(isDemo: false, preferences: prefs, historyURL: root.appendingPathComponent("History.sqlite"),
                                 snapshotProvider: { .unavailable(reason: "Presets preview fixture") },
                                 keepAwakeService: KeepAwakeService(driver: AwakeFixture()),
                                 sleepTimerService: SleepTimerService(driver: CountdownTimerTransport(), allowed: true),
                                 lidSleepSystem: CountdownLid(), lidComfortService: service)
        return Rig(model: model, cleanup: { model.stop(); TestDefaults.remove(suite); try? FileManager.default.removeItem(at: root) })
    }

    // MARK: Reorder model

    func testMovingKeepsTheUserOrderAndPersistsIt() {
        XCTAssertEqual(QuickPresetEdit.moving([15, 30, 60], from: 0, to: 2), [30, 60, 15])
        XCTAssertEqual(QuickPresetEdit.moving([15, 30, 60], from: 2, to: 0), [60, 15, 30])
        XCTAssertEqual(QuickPresetEdit.moving([15, 30, 60], from: 0, to: 9), [30, 60, 15], "clamped to the row")
        XCTAssertEqual(QuickPresetEdit.moving([15, 30, 60], from: 5, to: 0), [15, 30, 60], "no such chip")
        XCTAssertEqual(QuickPresetEdit.moving([15, 30, 60], from: 1, to: 1), [15, 30, 60])

        let r = rig(); defer { r.cleanup() }
        let store = r.model.quickPresets
        store.set(.sleepTimer, QuickPresetEdit.moving(store[.sleepTimer], from: 2, to: 0))
        XCTAssertEqual(store[.sleepTimer], [60, 15, 30], "the store keeps the dragged order")
        store.set(.sleepAtCharge, [5, 50, 30])
        XCTAssertEqual(store[.sleepAtCharge], [5, 50, 30])
        let reloaded = QuickPresets.load(try? JSONEncoder().encode(store.presets))
        XCTAssertEqual(reloaded.sleepTimer, [60, 15, 30], "and so does a reload")
    }

    func testAddingAndEditingRespectTheOrder() {
        XCTAssertEqual(QuickPresetEdit.applying(45, row: .sleepTimer, to: [15, 30, 60], editing: nil), [15, 30, 45, 60],
                       "a row in natural order stays in it")
        XCTAssertEqual(QuickPresetEdit.applying(45, row: .sleepTimer, to: [60, 15, 30], editing: nil), [60, 15, 30, 45],
                       "a rearranged row: the new chip goes last")
        XCTAssertEqual(QuickPresetEdit.applying(90, row: .sleepTimer, to: [60, 15, 30], editing: 0), [90, 15, 30],
                       "an edited chip keeps its place")
        XCTAssertEqual(QuickPresetEdit.applying(60, row: .sleepAtCharge, to: [5, 50, 30], editing: nil), [5, 50, 30, 60])
        XCTAssertEqual(QuickPresetEdit.applying(60, row: .sleepAtCharge, to: [50, 30, 5], editing: nil), [60, 50, 30, 5])
        XCTAssertEqual(QuickPresetEdit.removing(at: 0, row: .sleepTimer, from: [60, 15, 30]), [15, 30])
    }

    func testDragTargetFollowsTheDraggedChipThroughTheFlow() {
        let chip = CGSize(width: 60, height: 26), sizes = Array(repeating: chip, count: 4)
        // One line at 300 pt: chips at x 0, 66, 132, 198.
        let line = QuickPresetReorder.flow(sizes, width: 300, spacing: 6)
        XCTAssertEqual(line.points.map(\.x), [0, 66, 132, 198]); XCTAssertEqual(line.height, 26)
        func target(_ from: Int, _ dx: CGFloat, _ dy: CGFloat = 0, width: CGFloat = 300) -> Int {
            QuickPresetReorder.target(from: from, translation: CGSize(width: dx, height: dy), sizes: sizes, width: width, spacing: 6)
        }
        XCTAssertEqual(target(0, 20), 0, "a short drag stays")
        XCTAssertEqual(target(0, 70), 1); XCTAssertEqual(target(0, 140), 2); XCTAssertEqual(target(0, 200), 3)
        XCTAssertEqual(target(0, 1000), 3, "past the end: last")
        XCTAssertEqual(target(3, -1000), 0)
        XCTAssertEqual(target(2, -70), 1)
        // Two to a line at 140 pt: (0,0) (66,0) / (0,32) (66,32).
        let grid = QuickPresetReorder.flow(sizes, width: 140, spacing: 6)
        XCTAssertEqual(grid.points, [CGPoint(x: 0, y: 0), CGPoint(x: 66, y: 0), CGPoint(x: 0, y: 32), CGPoint(x: 66, y: 32)])
        XCTAssertEqual(grid.height, 58)
        XCTAssertEqual(target(0, 0, 32, width: 140), 2, "down a line")
        XCTAssertEqual(target(0, 66, 32, width: 140), 3)
        XCTAssertEqual(target(3, -66, -32, width: 140), 0)
        XCTAssertEqual(QuickPresetReorder.order(count: 4, move: (0, 2)), [1, 2, 0, 3])
        XCTAssertEqual(QuickPresetReorder.order(count: 4, move: nil), [0, 1, 2, 3])
        XCTAssertEqual(QuickPresetReorder.target(from: 0, translation: CGSize(width: 70, height: 0), sizes: sizes, width: 0, spacing: 6), 0,
                       "not measured yet: no move")
    }

    // MARK: Preview content

    /// One quick-menu preview: each edited group lives on its own screen, and the layout's only width fact is the
    /// side-by-side breakpoint.
    func testPreviewShowsTheScreenOfTheEditedGroup() {
        typealias Screen = PassiveQuickPanelPreview.Screen
        XCTAssertEqual(PassiveQuickPanelPreview.screen(for: .sleepTimer), Screen(section: .awake, sleepPage: .timer))
        XCTAssertEqual(PassiveQuickPanelPreview.screen(for: .sleepAtCharge), Screen(section: .awake, sleepPage: .timer))
        XCTAssertEqual(PassiveQuickPanelPreview.screen(for: .keepAwake), Screen(section: .awake, sleepPage: .awake))
        XCTAssertEqual(PassiveQuickPanelPreview.screen(for: .awakeUntilCharge), Screen(section: .awake, sleepPage: .awake))
        XCTAssertEqual(PassiveQuickPanelPreview.screen(for: .overviewAwake), Screen(section: .overview, sleepPage: nil))
        XCTAssertEqual(QuickPresetsEditor.wideWidth, 380 + 24 + QuickPanelMetrics.width, "the builder's 24 pt gap")
        XCTAssertFalse(QuickPresetsEditor.isWide(QuickPresetsEditor.wideWidth - 1))
        XCTAssertTrue(QuickPresetsEditor.isWide(QuickPresetsEditor.wideWidth))
        // The Overview strip stays in view in the presets preview even when its block is hidden.
        XCTAssertEqual(OverviewMetricsPanel.items(visible: [.forecast], showsKeepAwake: true), [.forecast, .keepAwake])
        XCTAssertEqual(OverviewMetricsPanel.items(visible: [.keepAwake, .forecast], showsKeepAwake: true), [.keepAwake, .forecast])
        XCTAssertEqual(OverviewMetricsPanel.items(visible: [.forecast], showsKeepAwake: false), [.forecast])
    }

    /// Both Sleep screens draw With lid closed on and Screen and sound under it when the feature is available.
    func testPreviewRendersTheLidComfortRows() {
        func height(comfort: Bool, row: QuickPresets.Row) -> CGFloat {
            let r = rig(comfort: comfort); defer { r.cleanup() }
            let view = PassiveQuickPanelPreview(model: r.model, presets: r.model.quickPresets.presets,
                                                follow: .init(row: row), showsEveryPresetRow: true)
            return NSHostingController(rootView: view).sizeThatFits(in: NSSize(width: 400, height: 4000)).height
        }
        for row in [QuickPresets.Row.sleepTimer, .keepAwake] {
            XCTAssertGreaterThan(height(comfort: true, row: row) - height(comfort: false, row: row), 30, "Screen and sound, \(row)")
        }
    }

    /// An edit switches the preview to the group's screen, also back to a screen the owner left by hand (the
    /// generation changes even when the group does not).
    func testPreviewFollowsEveryEdit() async throws {
        let r = rig(); defer { r.cleanup() }
        let driver = FollowDriver()
        let host = NSHostingView(rootView: FollowHost(model: r.model, driver: driver))
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 340, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        func drawn(after change: () -> Void) async -> Set<String> {
            RenderProbe.isEnabled = true; RenderProbe.reset()
            change()
            for _ in 0..<10 { host.layoutSubtreeIfNeeded(); host.display(); try? await Task.sleep(for: .milliseconds(40)) }
            RenderProbe.isEnabled = false
            return Set(RenderProbe.counts.keys.filter { $0.hasPrefix("PassiveQuickPanelPreview.") })
        }
        defer { RenderProbe.isEnabled = false }
        let start = await drawn { host.needsDisplay = true; host.rootView = FollowHost(model: r.model, driver: driver) }
        XCTAssertTrue(start.isSubset(of: ["PassiveQuickPanelPreview.overview"]), "\(start)")
        let timer = await drawn { driver.follow = .init(row: .sleepTimer, generation: 1) }
        XCTAssertTrue(timer.contains("PassiveQuickPanelPreview.awake.timer"), "\(timer)")
        let awake = await drawn { driver.follow = .init(row: .awakeUntilCharge, generation: 2) }
        XCTAssertTrue(awake.contains("PassiveQuickPanelPreview.awake.awake"), "\(awake)")
        let back = await drawn { driver.follow = .init(row: .overviewAwake, generation: 3) }
        XCTAssertTrue(back.contains("PassiveQuickPanelPreview.overview"), "\(back)")
        // The case the generation exists for: the owner edits a group, leaves its screen with the preview's own tabs,
        // then edits the same group again; the request repeats the row, so only the new generation brings it back.
        let edited = await drawn { driver.follow = .init(row: .sleepTimer, generation: 4) }
        XCTAssertTrue(edited.contains("PassiveQuickPanelPreview.awake.timer"), "\(edited)")
        func descendants(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(descendants) }
        let tabs = try XCTUnwrap(descendants(host).compactMap { $0 as? NSSegmentedControl }.first { $0.accessibilityIdentifier() == "quick.tabs" })
        let left = await drawn {
            tabs.selectedSegment = try! XCTUnwrap(QuickPanelSection.visible.firstIndex(of: .overview))
            _ = tabs.sendAction(tabs.action, to: tabs.target)
        }
        XCTAssertTrue(left.contains("PassiveQuickPanelPreview.overview"), "the owner's tab click shows Overview: \(left)")
        let again = await drawn { driver.follow = .init(row: .sleepTimer, generation: 5) }
        XCTAssertTrue(again.contains("PassiveQuickPanelPreview.awake.timer"), "the same group's next edit jumps back: \(again)")
        XCTAssertFalse(r.model.keepAwake.hasOwnedAssertion, "the preview never starts a control")
        XCTAssertFalse(r.model.sleepTimer.isActive)
    }

    /// The editor's body is rebuilt when the side-by-side breakpoint is crossed, not on every point of a resize.
    func testEditorRebuildsOnlyAtTheBreakpoint() async throws {
        let r = rig(); defer { r.cleanup() }
        let host = NSHostingView(rootView: QuickPresetsEditor(model: r.model).environment(\.locale, L10n.locale))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1000, height: 1400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close(); RenderProbe.isEnabled = false }
        func resize(through widths: [CGFloat]) async -> Int {
            for _ in 0..<5 { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(30)) }
            RenderProbe.isEnabled = true; RenderProbe.reset()
            for width in widths {
                window.setContentSize(NSSize(width: width, height: 1400))
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(30))
            }
            for _ in 0..<5 { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(30)) }
            RenderProbe.isEnabled = false
            return RenderProbe.counts["QuickPresetsEditor", default: 0]
        }
        let wide = await resize(through: stride(from: 1000, through: 1200, by: 10).map { CGFloat($0) })
        XCTAssertEqual(wide, 0, "resizing while wide rebuilds nothing")
        let crossing = await resize(through: [800, 760, 739, 700])
        XCTAssertGreaterThan(crossing, 0, "crossing the breakpoint rebuilds the layout")
        let narrow = await resize(through: stride(from: 700, through: 600, by: -10).map { CGFloat($0) })
        XCTAssertEqual(narrow, 0, "resizing while narrow rebuilds nothing")
    }

    // MARK: Gallery

    /// PNGs for the owner, written only when `TILVERO_RENDER_PNG_DIR` is set (display must be awake; windows flash on
    /// screen): the Sleep presets page in the real window shell at the narrowest window, the default size and wide;
    /// the preview alone on the screen of each group; the builder with its preview (blue switches) and an open chart
    /// block at the builder's minimum. Russian, light.
    func testPresetsPageGallery() async throws {
        guard let path = ProcessInfo.processInfo.environment["TILVERO_RENDER_PNG_DIR"] else { throw XCTSkip("TILVERO_RENDER_PNG_DIR is not set") }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let r = rig(); defer { r.cleanup() }
        let model = r.model
        model.language = "ru"
        model.quickPresets.replace(QuickPresets(sleepTimer: [15, 30, 45, 90], keepAwake: QuickPresets.defaults.keepAwake,
                                                overviewAwake: QuickPresets.defaults.overviewAwake,
                                                sleepAtCharge: [60, 40, 20, 10, 5], awakeUntilCharge: QuickPresets.defaults.awakeUntilCharge))
        model.navigation.sidebarCollapsed = false
        model.navigation.navigate(to: .settings(.quickPanel))

        func capture(_ window: NSWindow, _ name: String) async throws {
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            try? await Task.sleep(for: .seconds(2))
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l\(window.windowNumber)", output.appendingPathComponent(name).path]
            try process.run(); process.waitUntilExit()
            window.close()
        }
        func shell<Content: View>(width: CGFloat, height: CGFloat, name: String, @ViewBuilder _ content: () -> Content) async throws {
            let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: width, height: height),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            MainWindowController.configure(window)
            window.appearance = NSAppearance(named: .aqua)
            let page = content()
            let root = WindowThemeResolver {
                WindowShell(model: model) {
                    WindowTabbedPage { SettingsTabPicker(selection: .constant(.quickPanel), tabs: SettingsPage.allCases) } content: {
                        SettingsScroll { page }.background { WindowCanvas().ignoresSafeArea() }
                    }
                    .navigationTitle(WindowSection.entry(.settings).title)
                }
            }.environment(\.locale, L10n.locale).font(.system(size: 13))
            let host = NSHostingView(rootView: root)
            host.sceneBridgingOptions = [.title, .toolbars]
            host.sizingOptions = []
            window.contentView = host
            window.setContentSize(NSSize(width: width, height: height))
            try await capture(window, name)
        }

        let widths: [(String, CGFloat)] = [("narrowest", MainWindowController.minimumSize.width),
                                           ("default", MainWindowController.defaultSize.width), ("wide", 1500)]
        for (name, width) in widths {
            try await shell(width: width, height: 1500, name: "settings-sleep-presets-ru-\(name)-\(Int(width)).png") {
                QuickMenuSettingsEditor(model: model, page: .presets)
            }
        }
        try await shell(width: MainWindowController.defaultSize.width, height: 1500, name: "settings-sleep-presets-ru-default-editing-awake.png") {
            QuickMenuSettingsEditor(model: model, page: .presets, presetDraft: QuickPresetDurationDraft(row: .keepAwake, index: 0, hours: "0", minutes: "20"))
        }

        for row in QuickPresets.Row.allCases {
            let view = QuickPresetsPreview(model: model, presets: model.quickPresets.presets, follow: .init(row: row))
                .padding(24).background(WindowCanvas()).tint(WindowTheme.accent)   // inside the window's green tint, as in the app
                .environment(\.locale, L10n.locale).font(.system(size: 13))
            let host = NSHostingView(rootView: view)
            let size = host.fittingSize
            let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = host
            try await capture(window, "presets-preview-ru-\(row.rawValue).png")
        }

        // The Overview blocks builder: its preview on Sleep (blue switches), and an open chart block at the minimum.
        var prefs = OverviewPreferences(); prefs.apply(.minimum); prefs.add(.temperature)
        model.overviewPreferences = prefs
        let chrome = WindowColumn.inset(progress: 0) + WindowTheme.pagePadding.leading + WindowTheme.pagePadding.trailing
        let minimum = (chrome + QuickPanelBuilder.wideWidth(prefs)).rounded(.up)
        try await shell(width: minimum, height: 1100, name: "settings-blocks-ru-minimum-open-temperature-\(Int(minimum)).png") {
            QuickPanelBuilder(model: model, expanded: .temperature)
        }
        let view = PassiveQuickPanelPreview(model: model, section: .awake)
            .padding(24).background(WindowCanvas()).tint(WindowTheme.accent)
            .environment(\.locale, L10n.locale).font(.system(size: 13))
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        try await capture(window, "builder-preview-ru-sleep.png")
        XCTAssertFalse(model.keepAwake.hasOwnedAssertion)
        XCTAssertFalse(model.sleepTimer.isActive)
    }
}
