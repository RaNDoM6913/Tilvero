// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import SwiftUI
import Charts
import PowerCore

// Building blocks of the main window (direction C). Tiles take value types, never the model, so a telemetry change
// re-renders only the tiles that show it.

/// Green-tinted gradient behind the detail column (opaque paint: unchanged under Reduce Transparency).
struct WindowCanvas: View {
    @Environment(\.windowTheme) private var theme
    var body: some View {
        LinearGradient(colors: [theme.canvasTop.color, theme.canvasBottom.color],
                       startPoint: .topLeading, endPoint: UnitPoint(x: 0.5, y: 0.75))
    }
}

/// A page with sub-page tabs (Battery, Sleep & drain, Settings). The tabs are a toolbar item in the title row, the same
/// control and place as the Overview range picker (owner 2026-11-23). When the window is too narrow for the segmented
/// control the item turns into a pop-up of the same tabs (`WindowToolbarSpace`), so AppKit never moves it into the
/// toolbar's overflow «»: that menu opened empty on macOS 27.2 (owner report, build 111).
struct WindowTabbedPage<Tabs: View, Content: View>: View {
    /// Other trailing toolbar items the page shows beside the tabs (Battery › All data: Filter; Sleep › Reports:
    /// Refresh).
    var extraItems: Int
    @ViewBuilder var tabs: () -> Tabs
    @ViewBuilder var content: () -> Content
    @Environment(\.windowToolbarLeading) private var leading
    @State private var room = WindowToolbarRoom()

    init(extraItems: Int = 0, @ViewBuilder tabs: @escaping () -> Tabs, @ViewBuilder content: @escaping () -> Content) {
        self.extraItems = extraItems
        self.tabs = tabs
        self.content = content
    }

    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // The page's trailing edge is the window's (the content never sits under a trailing inset). Only the tabs
            // read the width, so a resize re-renders the toolbar item, not the page.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { width in
                if room.windowWidth != width { room.windowWidth = width }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    tabs().environment(\.windowToolbarSpace, WindowToolbarSpace(room: room, leading: leading, extraItems: extraItems))
                }
            }
    }
}

/// The window width a tabbed page last laid out at. A class, so a resize invalidates only the views that read it.
@MainActor @Observable final class WindowToolbarRoom {
    var windowWidth: CGFloat = 0
}

/// Room the page tabs have in the toolbar. Computed from the window width and the shell's reserved title width,
/// never read back from the toolbar (a measured toolbar item fed back into the toolbar layout and jittered).
/// Measured on macOS 27.2: the toolbar draws the segmented control with equal segments, `count × (widest title + 21…23)`
/// (Russian Settings 570 pt, English 465 pt); AppKit keeps it in the row while the window is at least
/// `leading + tabs + 42` wide (962 pt for Russian Settings beside the open column, 802 pt beside the rail), and an icon
/// button beside it takes 44 pt more.
struct WindowToolbarSpace {
    let room: WindowToolbarRoom
    /// Window x where the first trailing-side item can start: the first item's place plus the title spacer.
    let leading: CGFloat
    let extraItems: Int

    static let segmentPadding: CGFloat = 24
    /// Gaps and the trailing margin (42–43 pt measured) plus spare.
    static let trailingAllowance: CGFloat = 48
    static let extraItemWidth: CGFloat = 44

    @MainActor static func segmentedWidth(_ titles: [String]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widest = titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return (CGFloat(titles.count) * (widest + segmentPadding)).rounded(.up)
    }

    static func needed(tabs: CGFloat, leading: CGFloat, extraItems: Int) -> CGFloat {
        leading + tabs + CGFloat(extraItems) * extraItemWidth + trailingAllowance
    }

    /// Whether the full segmented control fits. An unknown width (before the first layout) counts as room.
    @MainActor func fitsSegmented(_ titles: [String]) -> Bool {
        let width = room.windowWidth
        return width <= 0 || width >= Self.needed(tabs: Self.segmentedWidth(titles), leading: leading, extraItems: extraItems)
    }
}

extension EnvironmentValues {
    /// Set by the window shell: `WindowPageTitle.firstItemX` plus the title spacer (and the DEMO badge).
    @Entry var windowToolbarLeading: CGFloat = 0
    /// Set by `WindowTabbedPage` on its tabs.
    @Entry var windowToolbarSpace: WindowToolbarSpace? = nil
}

/// Sub-page tabs: the system segmented picker exactly as the Overview range picker uses it in the toolbar, or a pop-up
/// with the current tab's name when the toolbar has no room for it.
struct WindowPageTabs<Value: Hashable & Identifiable>: View {
    let label: String
    @Binding var selection: Value
    let values: [Value]
    let title: (Value) -> String
    @Environment(\.windowToolbarSpace) private var space

    /// The segment the control already shows while its slide plays; the page follows after `settle`.
    @State private var shown: Value?
    @State private var commit: Task<Void, Never>?
    /// Building a heavy page (Settings › Quick menu ≈ 110–140 ms, Battery ≈ 60–90 ms, debug, 2026-11-23) on the main
    /// thread froze the segmented control's slide mid-way. The control moves first; the page is swapped once the slide
    /// is over. A later click cancels the pending swap, so only the last choice builds.
    static var settle: Duration { .milliseconds(180) }

    private var choice: Binding<Value> {
        Binding(get: { shown ?? selection }, set: { value in
            shown = value
            commit?.cancel()
            commit = Task { @MainActor in
                try? await Task.sleep(for: Self.settle)
                guard !Task.isCancelled else { return }
                selection = value
                commit = nil
            }
        })
    }

    var body: some View {
        Group {
            if space?.fitsSegmented(values.map(title)) ?? true {
                Picker(label, selection: choice) { ForEach(values) { Text(title($0)).tag($0) } }
                    .pickerStyle(.segmented)
            } else {
                Picker(label, selection: choice) { ForEach(values) { Text(title($0)).tag($0) } }
                    .pickerStyle(.menu)
            }
        }
        .fixedSize().labelsHidden()
        // A page changed from elsewhere (a link, a route) or the committed swap: the control shows the page again.
        .onChange(of: selection) { _, new in
            // A change that is not the pending click (a link, a route) wins: the pending swap is dropped.
            if commit == nil || new != shown { commit?.cancel(); commit = nil; shown = nil }
        }
        .onDisappear { commit?.cancel(); commit = nil; shown = nil }
    }
}

/// Opaque rounded tile.
struct WindowTile<Content: View>: View {
    @Environment(\.windowTheme) private var theme
    var padding: CGFloat = WindowTheme.tilePadding
    @ViewBuilder var content: () -> Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WindowTheme.tileRadius, style: .continuous)
        content().padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(theme.tileFill.color))
            .overlay(shape.strokeBorder(theme.tileStroke.color, lineWidth: theme.tileStrokeWidth))
    }
}

/// Number with a smaller secondary unit: «18,6» + « Вт».
struct WindowNumber: View {
    @Environment(\.windowTheme) private var theme
    let display: ReadingDisplay
    var size: CGFloat = WindowTheme.tileValueSize
    var tint: Color = .primary
    var body: some View {
        let secondary: Color = theme.secondaryIsPrimary ? .primary : .secondary
        if display.masked {
            Text(display.text).font(.system(size: size, weight: .semibold)).foregroundStyle(secondary)
        } else if let number = display.number {
            let valueTint: Color = display.state == .stale ? secondary : tint
            (Text(display.approximate ? "≈ " : "").foregroundStyle(secondary)
             + Text(number).foregroundStyle(valueTint)
             + Text(display.unit.isEmpty ? "" : " " + display.unit)
                .font(.system(size: size * 0.62, weight: .medium)).foregroundStyle(secondary))
                .font(.system(size: size, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        } else {
            Text("—").font(.system(size: size, weight: .semibold)).foregroundStyle(.tertiary)
        }
    }
}

/// Clock for stale, minus for unavailable: state is never colour alone.
struct ReadingStateBadge: View {
    let state: ReadingDisplay.State
    var body: some View {
        switch state {
        case .stale: Image(systemName: "clock").font(.caption).foregroundStyle(.secondary).accessibilityLabel(L10n.text("Stale"))
        case .unavailable: Image(systemName: "minus.circle").font(.caption).foregroundStyle(.tertiary).accessibilityLabel(L10n.text("Unavailable"))
        case .live, .freshnessUnknown: EmptyView()
        }
    }
}

/// One cell of a reading strip.
struct ReadingStripItem: Identifiable {
    let id: String
    let title: String
    let display: ReadingDisplay
    var tint: Color = .primary
    /// The reading behind the value, for the (i) (meaning, source, freshness).
    var reading: CatalogReading?
}

/// Several readings in one tile, separated by hairlines (avoids a wall of equal tiles).
struct ReadingStrip<Info: View>: View {
    @Environment(\.windowTheme) private var theme
    let items: [ReadingStripItem]
    @ViewBuilder var info: (ReadingStripItem) -> Info
    var body: some View {
        WindowTile(padding: 0) {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().padding(.vertical, 14) }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Text(item.title).foregroundStyle(theme.secondaryIsPrimary ? .primary : .secondary).lineLimit(1)
                            info(item)
                            Spacer(minLength: 0)
                            ReadingStateBadge(state: item.display.state)
                        }
                        WindowNumber(display: item.display, tint: item.tint)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Label left, value right, hairline separators; an optional destination makes the row a button with a chevron.
struct WindowRow: Identifiable {
    let id: String
    let label: String
    let value: String
    var dim = false
    var action: (@MainActor () -> Void)?
}

struct WindowRowsTile: View {
    @Environment(\.windowTheme) private var theme
    let rows: [WindowRow]
    var body: some View {
        WindowTile(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    rowView(row).padding(.horizontal, 16)
                    if index < rows.count - 1 { Divider().padding(.leading, 16) }
                }
            }.padding(.vertical, 4)
        }
    }
    @ViewBuilder private func rowView(_ row: WindowRow) -> some View {
        let content = HStack(spacing: 4) {
            Text(row.label)
            Spacer(minLength: 12)
            Text(row.value).monospacedDigit().multilineTextAlignment(.trailing)
                .foregroundStyle(row.dim ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            if row.action != nil {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }.padding(.vertical, WindowTheme.rowVerticalPadding).contentShape(Rectangle())
        if let action = row.action {
            Button(action: action) { content }.buttonStyle(.plain)
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
}

/// Big lead without a card: 56 pt value, coloured status, one detail line.
struct LeadLine<Info: View>: View {
    @Environment(\.windowTheme) private var theme
    let lead: LeadDisplay
    @ViewBuilder var info: () -> Info
    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 14) {
            Text(lead.value).font(.system(size: WindowTheme.leadValueSize, weight: .semibold)).monospacedDigit()
                .foregroundStyle(lead.stale || lead.value == "—" ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if lead.stale { Image(systemName: "clock").foregroundStyle(.orange).accessibilityHidden(true) }
                    Text(lead.status).font(.system(size: 15, weight: .semibold)).foregroundStyle(Self.color(lead.tone))
                    info()
                }
                if !lead.detail.isEmpty {
                    Text(lead.detail).foregroundStyle(theme.secondaryIsPrimary ? .primary : .secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }
    static func color(_ tone: LeadDisplay.Tone) -> Color {
        switch tone {
        case .accent: WindowTheme.accent
        case .input: WindowTheme.inputPower
        case .battery: WindowTheme.batteryPower
        case .attention: .orange
        case .neutral: .primary
        case .secondary: .secondary
        }
    }
}

/// Title (with its unit) and the range word, trailing content (legend or link).
struct TileHeading<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            if let detail { Text(detail).foregroundStyle(.secondary) }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

/// Empty / unavailable frame inside a chart tile (fixed height, no "empty" claim while loading).
struct EmptyFrame: View {
    let symbol: String
    let title: String
    var detail: String?
    var loading = false
    var height: CGFloat = 110
    var body: some View {
        VStack(spacing: 6) {
            if loading { ProgressView().controlSize(.small) }
            else { Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(.tertiary).accessibilityHidden(true) }
            if !loading {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                if let detail { Text(detail).font(.callout).foregroundStyle(.tertiary).multilineTextAlignment(.center) }
            }
        }.frame(maxWidth: .infinity, minHeight: height)
    }
}

/// One notice under the lead: icon, text, at most one button.
struct NoticeTile: View {
    let symbol: String
    let text: String
    var tint: Color = .orange
    var button: (title: String, action: @MainActor () -> Void)?
    var body: some View {
        WindowTile(padding: 12) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
                Text(text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let button { Button(button.title, action: button.action) }
            }
        }
    }
}

/// Legend dot + word.
struct ChartLegendItem: View {
    let title: String
    let color: Color
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(title)
        }
    }
}

/// One line of a window chart.
struct WindowChartSeries: Identifiable {
    let id: String
    let points: [HistoryChartPoint]
    let color: Color
}

/// A stretch without recorded points between two drawn segments of one line (drawn dashed).
struct WindowChartGap: Identifiable {
    let id: String
    let start: HistoryChartPoint
    let end: HistoryChartPoint

    /// Connectors between consecutive segments of each line. Nothing is invented: the dash joins two recorded points
    /// and only marks that the time between them has no measurements.
    static func connectors(_ series: [WindowChartSeries]) -> [WindowChartGap] {
        var result: [WindowChartGap] = []
        for line in series {
            for (index, pair) in zip(line.points, line.points.dropFirst()).enumerated() where pair.1.series != pair.0.series {
                result.append(WindowChartGap(id: line.id + "|gap\(index)", start: pair.0, end: pair.1))
            }
        }
        return result
    }
}

/// Swift Charts line chart of the window: trailing Y axis, coordinate grid (horizontal at the value marks, vertical at
/// quarters of the window), no area fill. Gaps stay gaps: a new `series` id breaks the solid line and the empty time
/// is drawn as a grey dashed connector. X labels under the plot (start, middle, end of the window).
struct WindowLineChart: View {
    let series: [WindowChartSeries]
    let window: ClosedRange<Date>
    let yDomain: ClosedRange<Double>
    var yValues: [Double]?
    var xLabels: [String]
    static let gridStyle = Color.secondary.opacity(0.22)
    static let gapStroke = StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [3, 4])

    private var verticalGrid: [Date] {
        let span = window.upperBound.timeIntervalSince(window.lowerBound)
        return (0...4).map { window.lowerBound.addingTimeInterval(span * Double($0) / 4) }
    }

    var body: some View {
        VStack(spacing: 4) {
            Chart {
                ForEach(WindowChartGap.connectors(series)) { gap in
                    LineMark(x: .value("Time", gap.start.date), y: .value("Value", gap.start.value), series: .value("Series", gap.id))
                        .foregroundStyle(Color.secondary).lineStyle(Self.gapStroke)
                    LineMark(x: .value("Time", gap.end.date), y: .value("Value", gap.end.value), series: .value("Series", gap.id))
                        .foregroundStyle(Color.secondary).lineStyle(Self.gapStroke)
                }
                ForEach(series) { line in
                    ForEach(line.points) { point in
                        LineMark(x: .value("Time", point.date), y: .value("Value", point.value),
                                 series: .value("Series", line.id + "|" + point.series))
                            .foregroundStyle(line.color)
                            .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.linear)
                    }
                }
            }
            .chartXScale(domain: window)
            .chartXAxis {
                AxisMarks(values: verticalGrid) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6)).foregroundStyle(Self.gridStyle)
                }
            }
            .chartYScale(domain: yDomain)
            .chartLegend(.hidden)
            .chartYAxis {
                if let yValues {
                    AxisMarks(position: .trailing, values: yValues) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6)).foregroundStyle(Self.gridStyle)
                        AxisValueLabel().font(.system(size: 10))
                    }
                } else {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6)).foregroundStyle(Self.gridStyle)
                        AxisValueLabel().font(.system(size: 10))
                    }
                }
            }
            if !xLabels.isEmpty {
                HStack {
                    ForEach(Array(xLabels.enumerated()), id: \.offset) { index, label in
                        if index > 0 { Spacer(minLength: 4) }
                        Text(label)
                    }
                }
                .font(.system(size: 10)).foregroundStyle(.secondary).padding(.trailing, 26)
                .accessibilityHidden(true)
            }
        }
    }
}
