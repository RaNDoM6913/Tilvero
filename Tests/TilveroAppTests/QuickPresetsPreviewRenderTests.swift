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

/// Settings › Quick menu › Sleep presets: both sleep menus in the preview with their current rows (owner report
/// 2026-12-07), and chips that reorder by dragging. Fixture data only; no production preferences, journals or control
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

    func testPreviewShowsBothSleepMenusWithTheirCurrentRows() {
        XCTAssertEqual(QuickPresetsPreview.sections(.sleepTimer, lidAvailable: true, comfortAvailable: true),
                       [.timerPills, .sleepAtCharge, .lidClosed, .lidComfort])
        XCTAssertEqual(QuickPresetsPreview.sections(.keepAwake, lidAvailable: true, comfortAvailable: true),
                       [.awakePills, .awakeUntilCharge, .lidClosed, .lidComfort])
        XCTAssertEqual(QuickPresetsPreview.sections(.sleepTimer, lidAvailable: false, comfortAvailable: true),
                       [.timerPills, .sleepAtCharge], "the timer page has no lid row where the switch is unavailable")
        XCTAssertEqual(QuickPresetsPreview.sections(.keepAwake, lidAvailable: false, comfortAvailable: false),
                       [.awakePills, .awakeUntilCharge, .lidClosed], "Keep Awake always shows its lid row")
        XCTAssertEqual(QuickPresetsPreview.sections(.overview, lidAvailable: true, comfortAvailable: true), [.overviewStrip])
        // Wide: the editor beside one column, two once both menus fit; narrow: under the editor, two when they fit.
        XCTAssertEqual(QuickPresetsEditor.wideWidth, 740)
        XCTAssertEqual(QuickPresetsEditor.previewColumns(width: 740), 1)
        XCTAssertEqual(QuickPresetsEditor.previewColumns(width: 1095), 1)
        XCTAssertEqual(QuickPresetsEditor.previewColumns(width: 1096), 2)
        XCTAssertEqual(QuickPresetsEditor.previewColumns(width: 739), 2)
        XCTAssertEqual(QuickPresetsEditor.previewColumns(width: 695), 1)
    }

    /// The preview grows by the Screen and sound rows when the feature is available, and holds three panels.
    func testPreviewRendersTheLidComfortRows() {
        func height(comfort: Bool) -> CGFloat {
            let r = rig(comfort: comfort); defer { r.cleanup() }
            let view = QuickPresetsPreview(model: r.model, presets: r.model.quickPresets.presets, focus: .sleepTimer)
            return NSHostingController(rootView: view).sizeThatFits(in: NSSize(width: 400, height: 4000)).height
        }
        let with = height(comfort: true), without = height(comfort: false)
        XCTAssertGreaterThan(with - without, 2 * 30, "a Screen and sound row under each lid switch")
    }

    // MARK: Gallery

    /// PNGs for the owner, written only when `TILVERO_RENDER_PNG_DIR` is set (display must be awake; windows flash on
    /// screen): the Sleep presets page in the real window shell at the narrowest window, the default size and wide, and
    /// the preview panels alone with each group focused. Russian, light.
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

        let widths: [(String, CGFloat)] = [("narrowest", MainWindowController.minimumSize.width),
                                           ("default", MainWindowController.defaultSize.width), ("wide", 1500)]
        for (name, width) in widths {
            let height: CGFloat = 1500
            let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: width, height: height),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            MainWindowController.configure(window)
            window.appearance = NSAppearance(named: .aqua)
            let root = WindowThemeResolver {
                WindowShell(model: model) {
                    WindowTabbedPage { SettingsTabPicker(selection: .constant(.quickPanel), tabs: SettingsPage.allCases) } content: {
                        SettingsScroll { QuickMenuSettingsEditor(model: model, page: .presets) }
                            .background { WindowCanvas().ignoresSafeArea() }
                    }
                    .navigationTitle(WindowSection.entry(.settings).title)
                }
            }.environment(\.locale, L10n.locale).font(.system(size: 13))
            let host = NSHostingView(rootView: root)
            host.sceneBridgingOptions = [.title, .toolbars]
            host.sizingOptions = []
            window.contentView = host
            window.setContentSize(NSSize(width: width, height: height))
            try await capture(window, "settings-sleep-presets-ru-\(name)-\(Int(width)).png")
        }

        for focus in [QuickPresets.Row.sleepTimer, .keepAwake, .overviewAwake] {
            for columns in [1, 2] {
                let view = QuickPresetsPreview(model: model, presets: model.quickPresets.presets, focus: focus, columns: columns)
                    .padding(24).background(WindowCanvas()).environment(\.locale, L10n.locale).font(.system(size: 13))
                let host = NSHostingView(rootView: view)
                let size = host.fittingSize
                let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: .aqua)
                window.contentView = host
                try await capture(window, "presets-preview-ru-\(columns)col-focus-\(focus.rawValue).png")
            }
        }
        XCTAssertFalse(model.keepAwake.hasOwnedAssertion)
    }
}
