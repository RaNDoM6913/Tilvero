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

    /// The view rendered at a fixed width on white (light), split into its drawn shapes: bands of rows that hold any
    /// non-white pixel, and in each band the runs of columns that do (a capsule or chip is one run: its fill spans its
    /// width and the 8 pt gaps between them stay white). Points, top-left origin.
    private func shapes<V: View>(_ view: V, width: CGFloat) -> [[CGRect]] {
        let root = view.frame(width: width).fixedSize(horizontal: false, vertical: true).background(Color.white)
            .environment(\.locale, L10n.locale).font(.system(size: 13))
        let hosting = NSHostingView(rootView: root)
        hosting.appearance = NSAppearance(named: .aqua)
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: width, height: size.height), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        defer { window.close() }
        hosting.frame = NSRect(origin: .zero, size: NSSize(width: width, height: size.height))
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return [] }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / width
        func inked(_ x: Int, _ y: Int) -> Bool {
            guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
            return color.alphaComponent > 0.5 && min(color.redComponent, color.greenComponent, color.blueComponent) < 252 / 255
        }
        func runs(_ count: Int, _ hit: (Int) -> Bool) -> [Range<Int>] {
            var result: [Range<Int>] = [], start: Int?
            for index in 0..<count {
                if hit(index) { if start == nil { start = index } } else if let first = start { result.append(first..<index); start = nil }
            }
            if let first = start { result.append(first..<count) }
            return result
        }
        return runs(rep.pixelsHigh) { y in (0..<rep.pixelsWide).contains { inked($0, y) } }.map { band in
            runs(rep.pixelsWide) { x in band.contains { inked(x, $0) } }.map { columns in
                CGRect(x: CGFloat(columns.lowerBound) / scale, y: CGFloat(band.lowerBound) / scale,
                       width: CGFloat(columns.count) / scale, height: CGFloat(band.count) / scale)
            }
        }
    }
    private func presetTitles() -> [String] {
        (OverviewLayoutPreset.allCases.map(\.title) + [OverviewPresetRow.customTitle]).map { L10n.text($0) }
    }

    /// The builder's minimum is measured from the shown blocks; below `wideWidth` the preview moves under the builder
    /// instead of squeezing it. At the default window size with the column open both stay side by side (the usual look),
    /// and the default layout needs less than every block shown.
    func testBuilderBreakpointKeepsTheUsualLookAtTheDefaultSize() throws {
        let suite = TestDefaults.name("NarrowBreakpoint"), preferences = TestDefaults.defaults(suite)
        defer { TestDefaults.remove(suite) }
        let model = TilveroModel(isDemo: true, preferences: preferences)
        let page = MainWindowController.defaultSize.width - WindowColumn.inset(progress: 0)
            - WindowTheme.pagePadding.leading - WindowTheme.pagePadding.trailing
        var everything = OverviewPreferences(); everything.hidden = []
        for language in ["ru", "en"] {
            setLanguage(language, model: model)
            let defaults = OverviewPreferences()
            XCTAssertGreaterThanOrEqual(QuickPanelBuilder.controlsMinWidth(defaults), QuickPanelBuilder.controlsFloor, language)
            XCTAssertEqual(QuickPanelBuilder.wideWidth(defaults), QuickPanelBuilder.controlsMinWidth(defaults) + 24 + QuickPanelMetrics.width, language)
            XCTAssertGreaterThanOrEqual(page, QuickPanelBuilder.wideWidth(defaults), "side by side at the default size, \(language)")
            XCTAssertLessThan(QuickPanelBuilder.controlsMinWidth(defaults), QuickPanelBuilder.controlsMinWidth(everything), language)
        }
    }

    /// The minimum's constants against the real views (Russian and English, every block): the widest row, chip and
    /// capsule pair fit inside it, and it is not padded by more than a few points beyond them.
    func testBuilderMinimumCoversTheRealViews() throws {
        struct Rows: View {
            @Namespace var space
            let model: TilveroModel
            var body: some View { OverviewBlockList(model: model, expanded: .constant(nil), hovered: .constant(nil), namespace: space) }
        }
        let suite = TestDefaults.name("NarrowMinimum"), preferences = TestDefaults.defaults(suite)
        defer { TestDefaults.remove(suite) }
        let model = TilveroModel(isDemo: true, preferences: preferences)
        for language in ["ru", "en"] {
            setLanguage(language, model: model)
            let rows = OverviewMetric.allCases.map { item -> CGFloat in
                var one = OverviewPreferences(); one.order = [item]; one.hidden = []
                model.overviewPreferences = one
                return fitting(Rows(model: model).fixedSize(), width: nil).width
            }
            let chips = OverviewMetric.allCases.map { fitting(OverviewAddChip(item: $0) {}.fixedSize(), width: nil).width }
            let capsules = presetTitles().map { fitting(OverviewPresetCapsule(title: $0, symbol: "square.grid.2x2", selected: false) {}.fixedSize(), width: nil).width }
            var everything = OverviewPreferences(); everything.hidden = []
            var nothing = OverviewPreferences(); nothing.hidden = Set(OverviewMetric.allCases)
            let shownContent = QuickPanelBuilder.controlsMinWidth(everything) - 2 * WindowTheme.tilePadding
            let hiddenContent = QuickPanelBuilder.controlsMinWidth(nothing) - 2 * WindowTheme.tilePadding
            let row = rows.max() ?? 0, chip = chips.max() ?? 0, pair = 2 * (capsules.max() ?? 0) + OverviewPresetRow.spacing
            XCTAssertGreaterThanOrEqual(shownContent + 0.5, row, "widest row, \(language)")
            XCTAssertLessThanOrEqual(shownContent, max(row, pair) + 6, "no slack beyond the widest row, \(language)")
            XCTAssertGreaterThanOrEqual(hiddenContent + 0.5, max(chip, pair), "widest chip and the capsule pair, \(language)")
        }
    }

    /// An open block's settings line at the builder's narrowest width (review 2026-12-07): the Minimum layout plus
    /// Temperature sets the lowest minimum that still has a chart block, and the Russian picker «Полоска | Компактный |
    /// Обычный» (~264-307 pt) cannot sit beside its label there. The line falls back (label above, then a menu picker)
    /// and stays inside the row. Proven against the single-row version: without the fallbacks the open Temperature row
    /// measures 413 pt (Russian) and 338.5 pt (English) against 268 pt of content, and the first assertion fails.
    func testOpenBlockSettingsFitAtTheBuilderMinimum() throws {
        struct Rows: View {
            @Namespace var space
            let model: TilveroModel
            let open: OverviewMetric
            var body: some View { OverviewBlockList(model: model, expanded: .constant(open), hovered: .constant(nil), namespace: space) }
        }
        let suite = TestDefaults.name("NarrowSettingsLine"), preferences = TestDefaults.defaults(suite)
        defer { TestDefaults.remove(suite) }
        let model = TilveroModel(isDemo: true, preferences: preferences)
        for language in ["ru", "en"] {
            setLanguage(language, model: model)
            var prefs = OverviewPreferences()
            prefs.apply(.minimum)
            prefs.add(.temperature)
            model.overviewPreferences = prefs
            XCTAssertEqual(prefs.visible, OverviewLayoutPreset.minimum.blocks + [.temperature], language)
            let content = QuickPanelBuilder.controlsMinWidth(prefs) - 2 * WindowTheme.tilePadding
            let open = fitting(Rows(model: model, open: .temperature), width: content)
            let closed = fitting(Rows(model: model, open: .forecast), width: content)
            XCTAssertLessThanOrEqual(open.width, content + 0.5, "the open Temperature row fits in \(content), \(language)")
            XCTAssertLessThanOrEqual(closed.width, content + 0.5, "the open forecast row fits in \(content), \(language)")
            // The single-row line alone, for the proof: it is wider than what the row leaves it.
            let single = fitting(HStack(spacing: 8) {
                Text(L10n.text("Chart")); Spacer(minLength: 8)
                Picker("", selection: .constant(MetricChartSize.moderate)) {
                    ForEach(MetricChartSize.allCases, id: \.self) { Text(L10n.text($0.title)).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 280)
            }.padding(.leading, BlockSettingsLine<MetricChartSize>.indent).fixedSize(), width: nil).width
            if language == "ru" { XCTAssertGreaterThan(single, content - 24, "the case needs the fallback, \(language)") }
        }
    }

    /// Russian presets (the longest names) in a fixed width: one row when it fits; below that a tidy 2×2 of equal
    /// capsules (never 3 + 1), every capsule one line tall. Proven against a plain HStack: that version puts all four
    /// capsules on one line and wraps their names, so the 2×2 and the single-line height checks fail.
    func testPresetCapsulesLayOutInOneRowOrTwoByTwo() throws {
        let suite = TestDefaults.name("NarrowBuilder"), preferences = TestDefaults.defaults(suite)
        defer { TestDefaults.remove(suite) }
        let model = TilveroModel(isDemo: true, preferences: preferences)
        setLanguage("ru", model: model)
        let titles = presetTitles()
        // Each capsule alone, drawn the same way: the height of a single-line capsule (the tallest symbol and name).
        let symbols = OverviewLayoutPreset.allCases.map(\.symbol) + ["slider.horizontal.3"]
        let alone = zip(titles, symbols).compactMap { shapes(OverviewPresetCapsule(title: $0, symbol: $1, selected: false) {}.fixedSize(), width: 300).first?.first?.height }
        let line = (alone.min() ?? 0)...(alone.max() ?? 0)
        XCTAssertGreaterThan(line.lowerBound, 20); XCTAssertLessThan(line.upperBound, 40)
        func oneLine(_ shape: CGRect) -> Bool { shape.height >= line.lowerBound - 1 && shape.height <= line.upperBound + 1 }
        // Wide: one row of single-line capsules.
        let wide = shapes(OverviewPresetRow(model: model, expanded: .constant(nil)), width: 600)
        XCTAssertEqual(wide.map(\.count), [4], "one row of four capsules when it fits")
        wide.joined().forEach { XCTAssertTrue(oneLine($0), "one line, wide: \($0.height) in \(line)") }
        // The builder's narrowest content width (default layout): a 2×2 of equal capsules in aligned columns, one line each.
        let narrowest = QuickPanelBuilder.controlsMinWidth(OverviewPreferences()) - 2 * WindowTheme.tilePadding
        let grid = shapes(OverviewPresetRow(model: model, expanded: .constant(nil)), width: narrowest)
        XCTAssertEqual(grid.map(\.count), [2, 2], "a tidy 2×2, never 3 + 1, at \(narrowest)")
        grid.joined().forEach { XCTAssertTrue(oneLine($0), "one line at \(narrowest): \($0.height) in \(line)") }
        guard grid.map(\.count) == [2, 2] else { return }
        XCTAssertEqual(grid[0][0].minX, grid[1][0].minX, accuracy: 0.5); XCTAssertEqual(grid[0][1].minX, grid[1][1].minX, accuracy: 0.5)
        grid.joined().forEach { XCTAssertEqual($0.width, grid[0][0].width, accuracy: 0.5, "equal capsules") }
        XCTAssertEqual(grid[1][1].maxX, narrowest, accuracy: 0.5, "the columns fill the row")
    }

    /// «Можно добавить» (Russian, default hidden blocks) in a stacked builder: two equal columns; short chips always
    /// pair up (one odd short chip may stay alone, on the last row), and a chip too long for half the row takes the
    /// whole row alone.
    func testAddChipsPairShortChipsAndLongChipsAlone() throws {
        let suite = TestDefaults.name("NarrowChips"), preferences = TestDefaults.defaults(suite)
        defer { TestDefaults.remove(suite) }
        let model = TilveroModel(isDemo: true, preferences: preferences)
        setLanguage("ru", model: model)
        struct Chips: View {
            @Namespace var space
            let model: TilveroModel
            var body: some View { OverviewAddChips(model: model, namespace: space) }
        }
        let ideal = model.overviewPreferences.available.map { fitting(OverviewAddChip(item: $0) {}.fixedSize(), width: nil).width }
        // The builder's content width just below the breakpoint, stacked: a page of 440 pt minus the tile padding.
        let page: CGFloat = 440
        XCTAssertLessThan(page, QuickPanelBuilder.wideWidth(model.overviewPreferences), "stacked layout")
        let content = page - 2 * WindowTheme.tilePadding
        let column = (content - OverviewAddChip.spacing) / 2
        let short = ideal.filter { $0 <= column }.count, long = ideal.count - short
        XCTAssertGreaterThanOrEqual(short, 3, "the fixture has short chips to pair"); XCTAssertGreaterThan(long, 0, "and a long chip")
        // The fixture puts a long chip between short ones, where the order-keeping grid strands a short chip alone.
        XCTAssertTrue(BuilderPairGrid.rows(widths: ideal, column: column, pairsShortItems: false)
            .dropLast().contains { $0.count == 1 && ideal[$0[0]] <= column }, "order alone would leave a short chip alone mid-grid")
        let rows = shapes(Chips(model: model), width: content)
        XCTAssertEqual(rows.joined().count, ideal.count)
        XCTAssertEqual(rows.filter { $0.count == 2 }.count, short / 2, "every short chip but an odd one has a partner")
        XCTAssertEqual(rows.filter { $0.count == 1 }.count, long + short % 2)
        for (number, row) in rows.enumerated() {
            for (index, chip) in row.enumerated() {
                XCTAssertEqual(chip.minX, CGFloat(index) * (column + OverviewAddChip.spacing), accuracy: 1)
                if row.count == 2 { XCTAssertEqual(chip.width, column, accuracy: 1, "a paired chip fills its column") }
                else if chip.width < content - 1 {
                    XCTAssertEqual(chip.width, column, accuracy: 1)
                    XCTAssertEqual(number, rows.count - 1, "the one short chip left alone comes last")
                } else { XCTAssertEqual(chip.width, content, accuracy: 1, "a long chip fills its row") }
            }
        }
    }

    /// The pure arrangement: one row when it fits, pairs otherwise, a long item alone, order kept.
    func testPairGridArrangement() {
        let sizes = [CGSize(width: 60, height: 30), CGSize(width: 50, height: 30), CGSize(width: 150, height: 30), CGSize(width: 40, height: 30)]
        let row = BuilderPairGrid.frames(width: 400, sizes: sizes, spacing: 8, singleRowWhenFits: true)
        XCTAssertEqual(row.map(\.minY), [0, 0, 0, 0]); XCTAssertEqual(row.map(\.minX), [0, 68, 126, 284])
        let grid = BuilderPairGrid.frames(width: 208, sizes: sizes, spacing: 8, singleRowWhenFits: true)
        XCTAssertEqual(grid.map(\.minY), [0, 0, 38, 76]); XCTAssertEqual(grid.map(\.minX), [0, 108, 0, 0])
        XCTAssertEqual(grid.map(\.width), [100, 100, 208, 100])
        let chips = BuilderPairGrid.frames(width: 208, sizes: [sizes[0], sizes[2], sizes[1], sizes[3]], spacing: 8, singleRowWhenFits: false)
        XCTAssertEqual(chips.map(\.minY), [0, 38, 76, 76]); XCTAssertEqual(chips.map(\.width), [100, 208, 100, 100])
        // Short items paired past a long one: the long row goes first, the waiting short item pairs with the next.
        let paired = BuilderPairGrid.frames(width: 208, sizes: [sizes[0], sizes[2], sizes[1], sizes[3]], spacing: 8,
                                            singleRowWhenFits: false, pairsShortItems: true)
        XCTAssertEqual(paired.map(\.minY), [38, 0, 38, 76]); XCTAssertEqual(paired.map(\.minX), [0, 0, 108, 0])
        XCTAssertEqual(paired.map(\.width), [100, 208, 100, 100])
    }

    /// Pairing short chips (column 100): pairs in their relative order, long items alone in theirs, an odd short item
    /// last; without pairing, the order is kept and short items get stranded next to long ones.
    func testPairGridPairsShortItems() {
        func rows(_ widths: [CGFloat], pairing: Bool = true) -> [[Int]] { BuilderPairGrid.rows(widths: widths, column: 100, pairsShortItems: pairing) }
        let L: CGFloat = 150, S: CGFloat = 60
        // Pairs and a long item between two short ones.
        XCTAssertEqual(rows([S, L, S]), [[1], [0, 2]])
        XCTAssertEqual(rows([S, L, S], pairing: false), [[0], [1], [2]], "the old order-keeping grid strands both")
        // The Russian default shape: short, short, long, short, long, short, short.
        XCTAssertEqual(rows([S, S, L, S, L, S, S]), [[0, 1], [2], [4], [3, 5], [6]])
        XCTAssertEqual(rows([S, S, L, S, L, S, S], pairing: false), [[0, 1], [2], [3], [4], [5, 6]])
        // An odd leftover short item goes last, even after long rows.
        XCTAssertEqual(rows([S, S, S, L, L]), [[0, 1], [3], [4], [2]])
        // Long items alone, in order; the boundary (exactly half) counts as short.
        XCTAssertEqual(rows([L, L]), [[0], [1]])
        XCTAssertEqual(rows([100, 100.4, 101]), [[0, 1], [2]])
        XCTAssertEqual(rows([]), [])
        // At most one short item alone, and only on the last row, for every mix of up to 8 items.
        for mask in 0..<(1 << 8) {
            let widths = (0..<8).map { mask & (1 << $0) != 0 ? L : S }
            let result = rows(widths)
            XCTAssertEqual(result.joined().sorted(), Array(widths.indices))
            let lonelyShort = result.indices.filter { result[$0].count == 1 && widths[result[$0][0]] <= 100 }
            XCTAssertLessThanOrEqual(lonelyShort.count, 1); if let last = lonelyShort.first { XCTAssertEqual(last, result.count - 1) }
            XCTAssertEqual(result.joined().filter { widths[$0] <= 100 }, widths.indices.filter { widths[$0] <= 100 }, "short order kept")
            XCTAssertEqual(result.joined().filter { widths[$0] > 100 }, widths.indices.filter { widths[$0] > 100 }, "long order kept")
        }
    }

    /// PNGs of the real composited window for the owner, written only when `TILVERO_RENDER_PNG_DIR` is set (display must
    /// be awake; windows flash on screen): the minimum width, one point below the side-by-side breakpoint, the breakpoint and a wide
    /// window, Russian, light.
    func testNarrowSettingsGallery() async throws {
        guard let path = ProcessInfo.processInfo.environment["TILVERO_RENDER_PNG_DIR"] else { throw XCTSkip("TILVERO_RENDER_PNG_DIR is not set") }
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
                                           ("breakpoint-below", (chrome + QuickPanelBuilder.wideWidth(model.overviewPreferences) - 1).rounded(.down)),
                                           ("breakpoint-above", (chrome + QuickPanelBuilder.wideWidth(model.overviewPreferences)).rounded(.up)),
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
                                 output.appendingPathComponent("settings-overview-blocks-ru-\(name)-\(Int(width)).png").path]
            try capture.run(); capture.waitUntilExit()
            window.close()
        }
        XCTAssertFalse(model.keepAwake.hasOwnedAssertion)
    }
}
