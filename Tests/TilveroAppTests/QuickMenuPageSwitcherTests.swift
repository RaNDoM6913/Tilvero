// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import AppKit
import SwiftUI
import XCTest
@testable import TilveroApp

/// Settings › Quick menu: the «Блоки обзора | Пресеты сна» switcher in the heading row of the page's card (owner
/// design H1, 2026-12-09). Fixture data only; nothing here changes charging, power or sleep.
@MainActor final class QuickMenuPageSwitcherTests: XCTestCase {
    private var savedArguments: [String: Any] = [:]
    override func setUp() async throws {
        savedArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(savedArguments.merging(["language": "ru"]) { _, value in value },
                                               forName: UserDefaults.argumentDomain)
    }
    override func tearDown() async throws {
        RenderProbe.isEnabled = false; RenderProbe.reset()
        UserDefaults.standard.setVolatileDomain(savedArguments, forName: UserDefaults.argumentDomain)
    }

    private struct Hosted {
        let window: NSWindow
        let host: NSHostingView<AnyView>
    }

    private func host(_ view: some View, width: CGFloat) -> Hosted {
        // Top-aligned: a hosting view centres shorter content, which would move the switcher with the page height.
        let host = NSHostingView(rootView: AnyView(view.frame(maxHeight: .infinity, alignment: .top)
            .environment(\.locale, L10n.locale).font(.system(size: 13))))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: width, height: 1600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        return Hosted(window: window, host: host)
    }

    private func settle(_ host: NSView) async {
        for _ in 0..<12 { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(40)) }
    }

    private func frames(of page: QuickMenuSettingsEditor.Page, model: TilveroModel, width: CGFloat) async -> (switcher: CGRect, heading: CGRect)? {
        RenderProbe.reset(); RenderProbe.isEnabled = true
        let hosted = host(QuickMenuSettingsEditor(model: model, page: page), width: width)
        defer { hosted.window.close() }
        await settle(hosted.host)
        RenderProbe.isEnabled = false
        guard let switcher = RenderProbe.frames["quick-menu-editor-page"], let heading = RenderProbe.frames["quick-menu-heading"] else { return nil }
        return (switcher, heading)
    }

    /// A real click (mouse down and up) at a point of the window's content, top-left origin.
    private func click(_ window: NSWindow, at point: CGPoint) async {
        window.orderFrontRegardless()
        let location = NSPoint(x: point.x, y: window.contentView!.bounds.height - point.y)
        for (number, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
            let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: number + 1, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(60))
        }
    }

    func testSegmentsHaveOneFixedWidthForTheSemiboldTitles() {
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        for page in QuickMenuSettingsEditor.Page.allCases {
            let title = (page.title as NSString).size(withAttributes: [.font: font]).width
            XCTAssertGreaterThanOrEqual(QuickMenuPageSwitcher.segmentWidth, title + 2 * QuickMenuPageSwitcher.titlePadding - 0.5, page.title)
        }
        XCTAssertEqual(QuickMenuPageSwitcher.width,
                       2 * QuickMenuPageSwitcher.segmentWidth + 2 * QuickMenuPageSwitcher.inset)
    }

    /// Clicking «Пресеты сна» shows the presets editor, and «Блоки обзора» brings the builder back; the switcher stays put.
    func testSwitcherSwitchesPages() async throws {
        let fixture = try await WindowFixture.make()
        defer { fixture.cleanup() }
        RenderProbe.reset(); RenderProbe.isEnabled = true
        let hosted = host(QuickMenuSettingsEditor(model: fixture.model), width: 1100)
        defer { hosted.window.close() }
        await settle(hosted.host)
        XCTAssertEqual(RenderProbe.counts["QuickPresetsEditor", default: 0], 0, "Overview blocks is the starting page")
        let track = try XCTUnwrap(RenderProbe.frames["quick-menu-editor-page"])
        let segment = QuickMenuPageSwitcher.segmentWidth, inset = QuickMenuPageSwitcher.inset
        func centre(_ index: CGFloat) -> CGPoint { CGPoint(x: track.minX + inset + segment * (index + 0.5), y: track.midY) }

        RenderProbe.reset()
        await click(hosted.window, at: centre(1))
        await settle(hosted.host)
        XCTAssertGreaterThan(RenderProbe.counts["QuickPresetsEditor", default: 0], 0, "the presets editor is shown")
        XCTAssertEqual(try XCTUnwrap(RenderProbe.frames["quick-menu-editor-page"]), track, "the switcher keeps its place")

        RenderProbe.reset()
        await click(hosted.window, at: centre(0))
        await settle(hosted.host)
        XCTAssertEqual(RenderProbe.counts["QuickPresetsEditor", default: 0], 0, "back on Overview blocks")
        XCTAssertEqual(try XCTUnwrap(RenderProbe.frames["quick-menu-editor-page"]), track)
    }

    /// The switcher stands at the same place on both pages, side by side with the heading (right edge of the card)
    /// when the preview stands beside the card, and also when both stack.
    func testSwitcherHasTheSameFrameOnBothPages() async throws {
        let fixture = try await WindowFixture.make()
        defer { fixture.cleanup() }
        for width: CGFloat in [1100, 900, 620] {
            let blocks = try XCTUnwrapAsync(await frames(of: .blocks, model: fixture.model, width: width))
            let presets = try XCTUnwrapAsync(await frames(of: .presets, model: fixture.model, width: width))
            XCTAssertEqual(blocks.switcher.minX, presets.switcher.minX, accuracy: 0.5, "x at \(width)")
            XCTAssertEqual(blocks.switcher.minY, presets.switcher.minY, accuracy: 0.5, "y at \(width)")
            XCTAssertEqual(blocks.switcher.size.width, presets.switcher.size.width, accuracy: 0.5)
            XCTAssertEqual(blocks.switcher.size.width, QuickMenuPageSwitcher.width, accuracy: 0.5, "the track never changes width")
            XCTAssertEqual(blocks.switcher.maxX, blocks.heading.maxX, accuracy: 0.5, "one row, switcher on the right at \(width)")
            XCTAssertEqual(blocks.switcher.minY, blocks.heading.minY, accuracy: 0.5)
        }
    }

    /// In a narrow card the switcher moves under the heading, left-aligned, instead of squeezing it.
    func testNarrowCardStacksTheSwitcherUnderTheHeading() async throws {
        let fixture = try await WindowFixture.make()
        defer { fixture.cleanup() }
        for page in QuickMenuSettingsEditor.Page.allCases {
            let narrow = try XCTUnwrapAsync(await frames(of: page, model: fixture.model, width: 420))
            XCTAssertEqual(narrow.switcher.minX, narrow.heading.minX, accuracy: 0.5, "left-aligned (\(page))")
            XCTAssertGreaterThan(narrow.switcher.minY, narrow.heading.minY + 15, "under the heading (\(page))")
            XCTAssertEqual(narrow.switcher.size.width, QuickMenuPageSwitcher.width, accuracy: 0.5)
        }
    }

    private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        try XCTUnwrap(value, "the switcher and heading reported their frames", file: file, line: line)
    }

    // MARK: Gallery

    /// PNGs for the owner, written only when `TILVERO_RENDER_PNG_DIR` is set (display must be awake; windows flash on
    /// screen): the real window shell on Settings › Quick menu, Russian: blocks 1240, presets 1240, blocks 980,
    /// blocks 1240 dark.
    func testSwitcherGallery() async throws {
        guard let path = ProcessInfo.processInfo.environment["TILVERO_RENDER_PNG_DIR"] else { throw XCTSkip("TILVERO_RENDER_PNG_DIR is not set") }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixture = try await WindowFixture.make()
        defer { fixture.cleanup() }
        let model = fixture.model
        model.language = "ru"
        model.navigation.sidebarCollapsed = false
        model.navigation.navigate(to: .settings(.quickPanel))
        let shots: [(QuickMenuSettingsEditor.Page, CGFloat, Bool)] = [(.blocks, 1240, false), (.presets, 1240, false),
                                                                      (.blocks, 980, false), (.blocks, 1240, true)]
        for (page, width, dark) in shots {
            let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: width, height: 860),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            MainWindowController.configure(window)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let root = WindowThemeResolver {
                WindowShell(model: model) {
                    WindowTabbedPage { SettingsTabPicker(selection: .constant(.quickPanel), tabs: SettingsPage.allCases) } content: {
                        SettingsScroll { QuickMenuSettingsEditor(model: model, page: page) }.background { WindowCanvas().ignoresSafeArea() }
                    }
                    .navigationTitle(WindowSection.entry(.settings).title)
                }
            }.environment(\.locale, L10n.locale).font(.system(size: 13))
            let host = NSHostingView(rootView: root)
            host.sceneBridgingOptions = [.title, .toolbars]
            host.sizingOptions = []
            window.contentView = host
            window.setContentSize(NSSize(width: width, height: 860))
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            try? await Task.sleep(for: .seconds(2))
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            let name = "\(page.rawValue)-\(Int(width))\(dark ? "-dark" : "").png"
            process.arguments = ["-x", "-o", "-l\(window.windowNumber)", output.appendingPathComponent(name).path]
            try process.run(); process.waitUntilExit()
            window.close()
        }
        XCTAssertFalse(model.keepAwake.hasOwnedAssertion, "rendering never starts a control")
    }
}
