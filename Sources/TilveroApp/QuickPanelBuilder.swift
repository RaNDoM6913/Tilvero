// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import SwiftUI
import AppKit
import PowerCore

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, quickPanel, history, updates, setup
    var id: String { rawValue }
    var title: String {
        switch self { case .general: "General"; case .quickPanel: "Quick panel"; case .history: "History"; case .updates: "Updates"; case .setup: "Setup" }
    }
}

@MainActor struct QuickPanelBuilder: View {
    @Bindable var model: TilveroModel
    @State private var wide = true
    @State private var lastWidth = WidthBox()
    /// The block whose settings are open, and the block under the pointer: both are outlined in the preview.
    @State private var expanded: OverviewMetric?
    @State private var hovered: OverviewMetric?
    @State private var previewHeight: CGFloat = 0
    @Namespace private var blocks
    /// The Settings page switcher shown in the card's heading row (`nil`: the heading alone).
    var pageSwitch: QuickMenuPageSwitch?
    init(model: TilveroModel, expanded: OverviewMetric? = nil, pageSwitch: QuickMenuPageSwitch? = nil) {
        self.model = model
        self.pageSwitch = pageSwitch
        _expanded = State(initialValue: expanded)
    }
    var body: some View {
        // One layout switched by width (not ViewThatFits): the preview of real quick-menu views is built once, not
        // measured twice on every frame of a window resize or sidebar animation.
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                          : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        let threshold = Self.wideWidth(model.overviewPreferences)
        layout {
            WindowTile { controls }
                .frame(minWidth: Self.controlsMinWidth(model.overviewPreferences), idealWidth: 340, maxWidth: .infinity, alignment: .leading)
            preview.frame(width: QuickPanelMetrics.width)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { $0.size.width >= threshold } action: { wide = $0 }
        // The breakpoint moves when a block is shown or hidden; the width is kept outside the view's state, so a
        // window resize re-renders nothing until the breakpoint is crossed.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { lastWidth.value = $0 }
        .onChange(of: threshold) { _, new in wide = lastWidth.value >= new }
    }
    private final class WidthBox { var value: CGFloat = .infinity }
    /// Controls minimum + gap (24) + preview: below it the preview moves under the builder instead of squeezing it.
    static func wideWidth(_ prefs: OverviewPreferences) -> CGFloat { controlsMinWidth(prefs) + 24 + QuickPanelMetrics.width }

    // The builder's parts around their text, measured from the real views on macOS 27.2 (13 pt; the render test
    // `NarrowSettingsRenderTests.testBuilderMinimumCoversTheRealViews` keeps these in step with the views).
    /// Shown-block row without its title: padding 12 + handle 16 + 10 + icon 28 + 10 + title + 10 + spacer 8 + 10
    /// + remove 24 + padding 12; a block with settings adds its button 24 + 10.
    static let rowChrome: CGFloat = 140
    static let rowSettingsButton: CGFloat = 34
    /// «Можно добавить» chip without its title: padding 12 + plus + 6 + block symbol + 6 + padding 12.
    static let chipChrome: CGFloat = 64
    /// Preset capsule without its name: padding 14 + symbol (≤ 20) + 6 + padding 14.
    static let capsuleChrome: CGFloat = 54
    /// The builder's own lines (title, «Высота меню ≈ 600 / 1000 pt», the reset button) fit in this.
    static let controlsFloor: CGFloat = 300

    /// The builder's narrowest width for its current content in the current language: the widest shown-block row,
    /// the widest chip, and two preset capsules side by side (the 2×2), plus the tile padding. Measured from the
    /// strings, so no block title truncates and no name wraps. Russian, default layout (four blocks shown): row
    /// «Мощность батареи» 296, chip «Мощность: общий график» 231, capsules «Минимум» 113 × 2 + 8 = 234, so
    /// 296 + 32 = 328 pt and the breakpoint 328 + 24 + 340 = 692 pt of page. With every block shown the row
    /// «Мощность: общий график» (339) sets 371 pt. Only shown blocks count, so a hidden long title never widens it.
    static func controlsMinWidth(_ prefs: OverviewPreferences) -> CGFloat {
        let row = prefs.visible.map { text($0.title, .regular) + rowChrome + ($0.hasSettings ? rowSettingsButton : 0) }.max() ?? 0
        let chip = prefs.available.map { text($0.title, .regular) + chipChrome }.max() ?? 0
        let capsule = (OverviewLayoutPreset.allCases.map(\.title) + [OverviewPresetRow.customTitle]).map { text($0, .medium) + capsuleChrome }.max() ?? 0
        let pair = 2 * capsule + OverviewPresetRow.spacing
        // The page switcher, which stands under the heading when the card is narrow, fits too.
        return max(controlsFloor, (max(row, chip, pair, QuickMenuPageSwitcher.width) + 2 * WindowTheme.tilePadding).rounded(.up))
    }
    /// Width of a localized string at 13 pt, cached per language.
    private static func text(_ key: String, _ weight: NSFont.Weight) -> CGFloat {
        let id = L10n.language + "|" + (weight == .medium ? "m" : "r") + "|" + key
        if let cached = textWidths[id] { return cached }
        let value = (L10n.text(key) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: weight)]).width
        textWidths[id] = value
        return value
    }
    private static var textWidths: [String: CGFloat] = [:]
    /// Order and visibility return to their defaults.
    static func restoreLayoutDefaults(_ model: TilveroModel) { model.overviewPreferences = OverviewPreferences() }
    private var controls: some View {
        let prefs = model.overviewPreferences
        let spring = OverviewBlockList.settle
        return VStack(alignment: .leading, spacing: 14) {
            QuickMenuEditorHeading(pageSwitch: pageSwitch)
            OverviewPresetRow(model: model, expanded: $expanded)
            Text(L10n.text("In the menu")).font(.system(size: 13, weight: .semibold)).padding(.top, 2)
            if prefs.visible.isEmpty {
                Text(L10n.text("No blocks in the menu. Add one below.")).font(.callout).foregroundStyle(.secondary)
            } else {
                OverviewBlockList(model: model, expanded: $expanded, hovered: $hovered, namespace: blocks)
            }
            Text(L10n.text("Can be added")).font(.system(size: 13, weight: .semibold)).padding(.top, 2)
            if prefs.available.isEmpty {
                Text(L10n.text("Every block is in the menu.")).font(.callout).foregroundStyle(.secondary)
            } else {
                OverviewAddChips(model: model, namespace: blocks)
            }
            OverviewHeightMeter(height: previewHeight)
            Button(L10n.text("Restore layout defaults")) {
                withAnimation(spring) { expanded = nil; Self.restoreLayoutDefaults(model) }
            }
            .studioElement("builder.reset", label: "Restore layout defaults")
        }
    }
    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.text("Live preview")).font(.headline)
                Spacer()
                Text(L10n.text("Preview only")).font(.caption).foregroundStyle(.secondary)
            }
            PassiveQuickPanelPreview(model: model)
                .environment(\.overviewHighlightedBlock, expanded ?? hovered)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { previewHeight = $0 }
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator.opacity(0.5)))
            Text(L10n.text("Preview uses your current readings and saved layout. Controls are inactive."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A read-only rendering of the quick menu, used by the builder and by the Sleep presets editor. Its pages are the real
/// panels (their appearance tasks only read), kept unreachable in `InertQuickContent` (no clicks, no keyboard focus,
/// hidden from accessibility), so nothing can apply. Only the preview's own tabs (the quick menu's and, on Sleep, Timer /
/// Keep Awake) can change here, and they change local state only. Accent and tint are the quick menu's (system blue),
/// not the main window's green.
@MainActor struct PassiveQuickPanelPreview: View {
    /// The screen of the preview: a quick-menu tab and, on Sleep, its page.
    struct Screen: Equatable {
        var section: QuickPanelSection
        var sleepPage: SleepPage?
    }
    /// A request to show the screen of a presets row. `generation` changes on every edit, so the same row brings its
    /// screen back after the owner switched away by hand.
    struct Follow: Equatable {
        var row: QuickPresets.Row
        var generation = 0
    }
    /// Where each edited presets row lives in the quick menu.
    static func screen(for row: QuickPresets.Row) -> Screen {
        switch row {
        case .sleepTimer, .sleepAtCharge: Screen(section: .awake, sleepPage: .timer)
        case .keepAwake, .awakeUntilCharge: Screen(section: .awake, sleepPage: .awake)
        case .overviewAwake: Screen(section: .overview, sleepPage: nil)
        }
    }

    var model: TilveroModel
    /// The Sleep presets editor's draft rows; `nil` reads the saved ones.
    var presets: QuickPresets? = nil
    var follow: Follow? = nil
    /// The presets editor draws both lid switches on (Screen and sound under them) and always shows the Overview's
    /// Keep Awake strip, so every edited row is in view.
    var showsEveryPresetRow = false
    @State var section: QuickPanelSection
    @State private var sleepPage: SleepPage
    /// Passed into the inert host explicitly, so the outline never depends on how the host forwards the environment.
    @Environment(\.overviewHighlightedBlock) private var highlighted

    init(model: TilveroModel, section: QuickPanelSection = .overview, presets: QuickPresets? = nil, follow: Follow? = nil,
         showsEveryPresetRow: Bool = false) {
        self.model = model; self.presets = presets; self.follow = follow; self.showsEveryPresetRow = showsEveryPresetRow
        let start = follow.map { Self.screen(for: $0.row) }
        _section = State(initialValue: start?.section ?? section)
        _sleepPage = State(initialValue: start?.sleepPage ?? .timer)
    }

    var body: some View {
        let _ = RenderProbe.hit("PassiveQuickPanelPreview." + section.rawValue + (section == .awake ? "." + sleepPage.rawValue : ""))
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(AppIdentity.displayName).font(.headline)
                Spacer()
                if model.isDemo { Text(L10n.text("Simulation")).font(.caption).foregroundStyle(.secondary) }
                HStack(spacing: 3) {   // the real header's borderless gear menu: gear + small chevron
                    Image(systemName: "gearshape")
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }.foregroundStyle(.secondary).accessibilityHidden(true)
            }
            // The real quick menu's tabs (full-width capsules); the only controls here that respond.
            QuickPanelTabs(selection: $section).frame(maxWidth: .infinity).id(L10n.language)
            if section == .awake { CompactSleepTabs(selection: $sleepPage).id(L10n.language) }
            // The live panels are shown for their look only, enabled-looking like the real menu (blue switches, full
            // colour) but unreachable: hosted where no click, keyboard focus or VoiceOver press can arrive.
            InertQuickContent(width: QuickPanelMetrics.width - 2 * QuickPanelMetrics.padding) {
                VStack(alignment: .leading, spacing: 12) {
                    switch section {
                    case .overview:
                        OverviewHero(model: model, openCharge: nil)
                        Divider()
                        if model.sleepTimer.isActive { SleepTimerActiveRow(model: model) }
                        if model.keepAwake.hasOwnedAssertion, model.overviewPreferences.hidden.contains(.keepAwake) { passiveSession }
                        // `openSleep` only draws the round «›» the popover has; the inert host never fires it.
                        OverviewMetricsPanel(model: model, openSleep: {}, awakePresets: presets?.overviewAwake, showsKeepAwake: showsEveryPresetRow)
                    case .charge:
                        // The real charge page (it only reads on appearance; nothing here can be pressed, so it never applies).
                        if !model.isDemo && model.usesNativeCharge { QuickNativeChargePanel(model: model) } else { charge }
                    case .modes: modes
                    case .awake:
                        // The real Sleep pages, as in the quick menu.
                        if sleepPage == .timer { SleepTimerPillsPanel(model: model, presets: presets) }
                        else { KeepAwakePillsPanel(model: model, presets: presets) }
                    }
                }
                .environment(\.previewsLidSwitchOn, showsEveryPresetRow)
                .environment(\.overviewHighlightedBlock, highlighted)
                .tint(.blue).accentColor(.blue)
                .environment(\.locale, L10n.locale)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
            Divider()
            HStack {
                Label(L10n.text(section == .awake ? "Open Sleep & drain…" : "History & reports…"), systemImage: section == .awake ? "moon" : "chart.bar.xaxis")
                Spacer()
                Image(systemName: "chevron.right").font(.caption)
            }.font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
        }.padding(QuickPanelMetrics.padding).frame(width: QuickPanelMetrics.width, alignment: .leading)
            // The popover is not inside the window's green tint: its tabs, switches, pills and sliders take the system blue.
            .tint(.blue).accentColor(.blue)
            .environment(\.locale, L10n.locale)
            .onChange(of: follow) { _, new in
                guard let new else { return }
                let screen = Self.screen(for: new.row)
                withAnimation(QuickPanel.pageFade) {
                    section = screen.section
                    if let page = screen.sleepPage { sleepPage = page }
                }
            }
    }
    private var passiveSession: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(L10n.text("Keep Mac Awake"), systemImage: "cup.and.saucer.fill").font(.subheadline.weight(.medium))
                    HStack(spacing: 6) {
                        Text(L10n.text(model.keepAwake.isActive ? "Active" : "Check session"))
                            .foregroundStyle(model.keepAwake.isActive ? Color.secondary : Color.orange)
                        if model.keepAwake.isActive {
                            Text(model.keepAwake.expiry == .untilStopped ? L10n.text("Until stopped") : KeepAwakePresentation.countdown(model.keepAwake.remainingSeconds)).monospacedDigit()
                        }
                    }.font(.caption)
                }
                Spacer(minLength: 6)
                inactiveButton("Stop")
                if model.keepAwake.isActive, model.keepAwake.expiry != .untilStopped {
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).frame(width: 20, height: 24)
                        .foregroundStyle(.secondary).accessibilityLabel(L10n.text("Extend session"))
                }
            }
            if model.keepAwake.isActive, let end = model.keepAwake.endDate {
                Text(KeepAwakePresentation.endTime(end)).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = model.keepAwake.message {
                Text(L10n.text(message)).font(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private var awake: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.keepAwake.hasOwnedAssertion {
                passiveSession
                Text(L10n.text("Next session")).font(.subheadline).foregroundStyle(.secondary)
            }
            else { KeepAwakeSummary(service: model.keepAwake) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(model.quickPresets.presets.keepAwake, id: \.self) { minutes in
                    passiveChoice(PresetLabel.duration(minutes), option: minutes)
                }
                passiveChoice(L10n.text("Custom…"), option: -1)
                passiveChoice(L10n.text("Until…"), option: -2)
            }
            passiveChoice("∞  " + L10n.text("Until stopped"), option: 0)
            if model.keepAwakeSelectedOption == -1 {
                HStack { Text(L10n.text("Minutes")); Spacer(); Text(model.keepAwakeCustomMinutes).monospacedDigit() }.font(.subheadline)
            }
            if case .until(let target) = model.keepAwakeDraft {
                Text(KeepAwakePresentation.endTime(target)).font(.caption).foregroundStyle(.secondary)
            }
            if model.keepAwakeDraft == .untilStopped {
                Text(L10n.text("Until stopped. Quitting Tilvero ends the session.")).font(.caption).foregroundStyle(.secondary)
            }
            if !model.keepAwake.hasOwnedAssertion { inactiveButton("Start").frame(maxWidth: .infinity, alignment: .trailing) }
            Text(L10n.text("The display can turn off. Closing the lid or choosing Sleep still works."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func passiveChoice(_ title: String, option: Int) -> some View {
        Text(title).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .foregroundStyle(model.keepAwakeSelectedOption == option ? Color.white : Color.primary)
            .background(Capsule().fill(model.keepAwakeSelectedOption == option ? Color.accentColor : Color.primary.opacity(0.07)))
    }
    private var charge: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack { Text(L10n.text("Charge limit")).font(.headline); Spacer(); Text(model.draftText + "%").monospacedDigit() }
            if model.canShowChargeControls {
                Slider(value: .constant(model.sliderIndex), in: 0...Double(max(1, model.acceptedTargets.count - 1)), step: 1).disabled(true)
                HStack {
                    Text(model.acceptedTargets.first.map { "\($0)%" } ?? "—")
                    Spacer()
                    Text(model.acceptedTargets.last.map { "\($0)%" } ?? "—")
                }.font(.caption).foregroundStyle(.secondary)
                HStack {
                    ForEach([80, 90, 100], id: \.self) { target in inactiveButton("\(target)%") }
                    Spacer()
                    inactiveButton("Apply")
                }
            }
            Text(model.effectiveLimitText).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(model.chargingStateText).font(.caption).foregroundStyle(.secondary)
            if model.canShowChargeControls {
                if model.isDemo { inactiveButton(model.isFullChargeOnceRequested ? "Cancel one-time charge" : "Charge to 100% once") }
                inactiveButton("Return to system control")
            }
        }
    }
    private var modes: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text(L10n.text("Work mode")); Spacer(); Text(L10n.text(model.selectedMode.title)).foregroundStyle(.secondary) }
            ForEach(model.modePreview(model.modeLibrary.plan(model.selectedMode)).filter { $0.status != .preserved || $0.action == .restore }) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(modeActionTitle(row.action))
                    Spacer(minLength: 8)
                    Text(L10n.text(row.status.title)).foregroundStyle(row.status == .excluded ? .orange : .secondary)
                }.font(.caption).help(L10n.text(row.detail))
            }
            HStack { inactiveButton("Edit modes…"); Spacer(); inactiveButton("Apply") }
        }
    }
    private func modeActionTitle(_ action: ModeAction) -> String {
        let plan = model.modeLibrary.plan(model.selectedMode)
        let value: String?
        switch action {
        case .charge: value = plan.chargeTarget.map { "\($0)%" }
        case .displayIdle: value = plan.displayIdleMinutes.map { "\($0) " + L10n.text("min") }
        case .brightness: value = plan.brightnessPercent.map { "\($0)%" }
        default: value = nil
        }
        return L10n.text(action.title) + (value.map { ": " + $0 } ?? "")
    }
    private func inactiveButton(_ title: String) -> some View {
        Button(L10n.text(title)) {}.disabled(true).accessibilityHint(L10n.text("Preview only"))
    }
}

/// Hosts quick-menu content for its look only. The real panels keep their enabled look (`.disabled` would grey the
/// switches and pills), while nothing reaches them: the host view takes no clicks (`hitTest` → nil), never becomes first
/// responder or a key view, makes every control inside refuse first responder (no Full Keyboard Access focus, so no
/// Space press), and exposes no accessibility children. The content inherits the surrounding environment (in Settings
/// that includes the window's green tint, so callers set the popover's tint inside `content`). Fixed width, so its
/// height follows the content.
@MainActor struct InertQuickContent<Content: View>: NSViewRepresentable {
    let width: CGFloat
    let content: Content
    init(width: CGFloat, @ViewBuilder content: () -> Content) { self.width = width; self.content = content() }
    private var root: some View { content.frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true) }

    func makeNSView(context: Context) -> InertHostingView<AnyView> {
        let view = InertHostingView(rootView: AnyView(root))
        view.sizingOptions = [.intrinsicContentSize]
        return view
    }
    func updateNSView(_ nsView: InertHostingView<AnyView>, context: Context) { nsView.rootView = AnyView(root) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: InertHostingView<AnyView>, context: Context) -> CGSize? {
        CGSize(width: width, height: nsView.fittingSize.height)
    }
}

final class InertHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
    override func layout() {
        super.layout()
        Self.refuseFocus(in: self)
    }
    /// Every AppKit control SwiftUI placed inside (switches, sliders, segmented controls) stays out of keyboard focus.
    private static func refuseFocus(in view: NSView) {
        for subview in view.subviews {
            if let control = subview as? NSControl { control.refusesFirstResponder = true }
            refuseFocus(in: subview)
        }
    }
}

/// «В меню»: the shown blocks as a list that reorders in place. A block is dragged whole (lifted, tinted, with a
/// shadow), the blocks it passes slide aside, and on release it settles into its slot. (−) hides a block; a chart
/// block opens its own settings. VoiceOver gets Move up / Move down actions.
@MainActor struct OverviewBlockList: View {
    @Bindable var model: TilveroModel
    @Binding var expanded: OverviewMetric?
    @Binding var hovered: OverviewMetric?
    let namespace: Namespace.ID
    @State private var dragging: OverviewMetric?
    @State private var translation: CGFloat = 0
    /// `frozenDrag`: a drag caught mid-way (render tests); nil in the app.
    init(model: TilveroModel, expanded: Binding<OverviewMetric?>, hovered: Binding<OverviewMetric?>, namespace: Namespace.ID,
         frozenDrag: (OverviewMetric, CGFloat)? = nil) {
        self.model = model; _expanded = expanded; _hovered = hovered; self.namespace = namespace
        _dragging = State(initialValue: frozenDrag?.0)
        _translation = State(initialValue: frozenDrag?.1 ?? 0)
    }
    static let rowHeight: CGFloat = 46
    static let spacing: CGFloat = 6
    static var pitch: CGFloat { rowHeight + spacing }
    static let settle = Animation.spring(response: 0.32, dampingFraction: 0.84)

    var body: some View {
        let order = model.overviewPreferences.visible
        let from = dragging.flatMap { order.firstIndex(of: $0) }
        let target = from.map { OverviewBlockReorder.target(from: $0, translation: translation, pitch: Self.pitch, count: order.count) }
        VStack(spacing: Self.spacing) {
            ForEach(Array(order.enumerated()), id: \.element) { index, item in
                let lifted = item == dragging
                OverviewBlockRow(model: model, item: item, lifted: lifted, expanded: expanded == item,
                                 toggleSettings: { withAnimation(Self.settle) { expanded = expanded == item ? nil : item } },
                                 remove: { withAnimation(Self.settle) {
                                     if expanded == item { expanded = nil }
                                     model.overviewPreferences.remove(item)
                                 } })
                    .frame(minHeight: Self.rowHeight)
                    .matchedGeometryEffect(id: item, in: namespace)
                    .offset(y: lifted ? translation : OverviewBlockReorder.shift(index: index, from: from, to: target, pitch: Self.pitch))
                    .zIndex(lifted ? 1 : 0)
                    .animation(lifted ? nil : Self.settle, value: target)
                    .gesture(dragGesture(for: item))
                    .onHover { inside in if inside { hovered = item } else if hovered == item { hovered = nil } }
                    .accessibilityAction(named: L10n.text("Move up")) {
                        withAnimation(Self.settle) { model.overviewPreferences.moveVisible(item, to: index - 1) }
                    }
                    .accessibilityAction(named: L10n.text("Move down")) {
                        withAnimation(Self.settle) { model.overviewPreferences.moveVisible(item, to: index + 1) }
                    }
            }
        }
        .onDisappear { dragging = nil; translation = 0 }
    }

    private func dragGesture(for item: OverviewMetric) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if dragging == nil {
                    expanded = nil   // equal row heights while a row travels
                    withAnimation(.easeOut(duration: 0.15)) { dragging = item }
                }
                if dragging == item { translation = value.translation.height }
            }
            .onEnded { value in
                guard dragging == item, let start = model.overviewPreferences.visible.firstIndex(of: item) else {
                    dragging = nil; translation = 0   // never left lifted (a block hidden mid-drag)
                    return
                }
                let slot = OverviewBlockReorder.target(from: start, translation: value.translation.height, pitch: Self.pitch,
                                                       count: model.overviewPreferences.visible.count)
                withAnimation(Self.settle) {
                    model.overviewPreferences.moveVisible(item, to: slot)
                    dragging = nil
                    translation = 0
                }
            }
    }
}

/// One shown block: grab handle, accent icon, title, settings (chart blocks), (−); open, its chart height.
@MainActor private struct OverviewBlockRow: View {
    @Bindable var model: TilveroModel
    let item: OverviewMetric
    let lifted: Bool
    let expanded: Bool
    let toggleSettings: () -> Void
    let remove: () -> Void
    @Environment(\.windowTheme) private var theme

    var body: some View {
        let title = L10n.text(item.title)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let tinted = lifted || expanded
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                    .frame(width: 16).accessibilityHidden(true)
                Image(systemName: item.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(WindowTheme.accent)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(WindowTheme.accent.opacity(0.14)))
                    .accessibilityHidden(true)
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                if item.hasSettings {
                    Button(action: toggleSettings) {
                        Image(systemName: expanded ? "chevron.up" : "slider.horizontal.3").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(expanded ? WindowTheme.accent : Color.secondary).frame(width: 24, height: 24)
                    }
                    .help(L10n.text("Block settings")).accessibilityLabel(L10n.text("Block settings") + ": " + title)
                }
                Button(action: remove) {
                    Image(systemName: "minus.circle.fill").font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 24, height: 24)
                }
                .help(L10n.text("Remove from the menu")).accessibilityLabel(L10n.text("Remove from the menu") + ": " + title)
            }
            if expanded, item == .forecast {
                BlockSettingsLine(label: L10n.text("Look (block)"), title: L10n.text("Look (block)"),
                                  selection: $model.overviewPreferences.forecastStyle,
                                  options: OverviewForecastStyle.allCases, name: { L10n.text($0.title) }, maxWidth: 220)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if expanded {
                BlockSettingsLine(label: L10n.text("Chart"), title: L10n.text("Chart size"),
                                  selection: Binding(get: { model.overviewPreferences.chartSize(for: item) },
                                                     set: { model.overviewPreferences.setChartSize($0, for: item) }),
                                  options: MetricChartSize.allCases, name: { L10n.text($0.title) }, maxWidth: 280)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(tinted ? WindowTheme.accent.opacity(0.18) : Color.primary.opacity(0.05)))
        .overlay(shape.strokeBorder(tinted ? WindowTheme.accent.opacity(0.55) : Color.primary.opacity(0.06), lineWidth: tinted ? 1 : 0.5))
        .background(shape.fill(theme.tileFill.color).opacity(lifted ? 1 : 0))   // opaque under the tint while it floats
        .shadow(color: .black.opacity(lifted ? 0.28 : 0), radius: lifted ? 12 : 0, y: lifted ? 6 : 0)
        .scaleEffect(lifted ? 1.02 : 1)
        .contentShape(shape)
        .pointerStyle(lifted ? .grabActive : .grabIdle)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .studioElement("builder.block." + item.rawValue + ".row", kind: "container", label: item.title)
    }
}

/// An open block's settings line: label and segmented picker in one row under the block's title (indented past the
/// handle and icon). At the builder's lower minimum the picker may not fit there (Russian «Полоска | Компактный |
/// Обычный» is ~264-307 pt), so the line falls back to the label above the picker with a smaller indent, and when even
/// that is too narrow, to a menu picker. Never wider than the row, so the minimum is not raised.
@MainActor struct BlockSettingsLine<Value: Hashable>: View {
    let label: String
    /// The picker's accessibility name.
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let name: (Value) -> String
    let maxWidth: CGFloat
    /// Handle 16 + 10 + icon 28 + 10: the line starts under the block's title.
    static var indent: CGFloat { 54 }
    /// Under the icon in the stacked fallbacks.
    static var stackedIndent: CGFloat { 26 }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                caption
                Spacer(minLength: 8)
                picker.pickerStyle(.segmented).frame(maxWidth: maxWidth)
            }
            .padding(.leading, Self.indent)
            VStack(alignment: .leading, spacing: 6) {
                caption
                picker.pickerStyle(.segmented)
            }
            .padding(.leading, Self.stackedIndent)
            HStack(spacing: 8) {
                caption
                Spacer(minLength: 8)
                picker.pickerStyle(.menu).fixedSize()
            }
            .padding(.leading, Self.stackedIndent)
        }
    }
    private var caption: some View { Text(label).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
    private var picker: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.self) { Text(name($0)).tag($0) }
        }
        .labelsHidden()
    }
}

/// «Можно добавить»: the hidden blocks as chips in two equal columns (`BuilderPairGrid`); short chips pair up so none
/// sits alone on a row while another short chip exists (owner decision 2026-12-07), long chips take a row each.
@MainActor struct OverviewAddChips: View {
    @Bindable var model: TilveroModel
    let namespace: Namespace.ID
    var body: some View {
        BuilderPairGrid(spacing: OverviewAddChip.spacing, pairsShortItems: true) {
            ForEach(model.overviewPreferences.available) { item in
                OverviewAddChip(item: item) { withAnimation(OverviewBlockList.settle) { model.overviewPreferences.add(item) } }
                    .matchedGeometryEffect(id: item, in: namespace)
            }
        }
    }
}

/// «Можно добавить»: a hidden block as a dashed chip; a click adds it to the end of the menu.
@MainActor struct OverviewAddChip: View {
    static let spacing: CGFloat = 8
    let item: OverviewMetric
    let add: () -> Void
    var body: some View {
        Button(action: add) {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(WindowTheme.accent)
                Image(systemName: item.symbol).foregroundStyle(.secondary)
                Text(L10n.text(item.title)).foregroundStyle(.primary).lineLimit(1)
            }
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)   // fills its grid column; natural width when asked for its ideal
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text("Add to the menu") + ": " + L10n.text(item.title))
    }
}

/// «Минимум · Энергия · Всё · Своё»: one row at a normal width; when the builder is narrow, a tidy 2×2 of equal capsules
/// (never 3 + 1), and a name never wraps inside its capsule.
@MainActor struct OverviewPresetRow: View {
    @Bindable var model: TilveroModel
    @Binding var expanded: OverviewMetric?
    static let spacing: CGFloat = 8
    static let customTitle = "Your own (layout)"
    var body: some View {
        let prefs = model.overviewPreferences
        let spring = OverviewBlockList.settle
        BuilderPairGrid(spacing: Self.spacing, singleRowWhenFits: true) {
            ForEach(OverviewLayoutPreset.allCases) { preset in
                OverviewPresetCapsule(title: L10n.text(preset.title), symbol: preset.symbol, selected: prefs.layoutPreset == preset) {
                    withAnimation(spring) { expanded = nil; model.overviewPreferences.apply(preset) }
                }
            }
            OverviewPresetCapsule(title: L10n.text(Self.customTitle), symbol: "slider.horizontal.3", selected: prefs.layoutPreset == nil) {
                withAnimation(spring) { expanded = nil; model.overviewPreferences.restoreCustomLayout() }
            }
            .disabled(prefs.layoutPreset != nil && prefs.customLayout == nil)
        }
    }
}

/// A ready-made layout: accent fill when the shown blocks match it.
@MainActor struct OverviewPresetCapsule: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) { Image(systemName: symbol); Text(title).lineLimit(1) }
                .font(.system(size: 13, weight: .medium))
                .fixedSize()
                .frame(maxWidth: .infinity)   // equal capsules in the 2×2; natural width in the single row
                .padding(.horizontal, 14).padding(.vertical, 8)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(Capsule().fill(selected ? WindowTheme.accent : Color.primary.opacity(0.07)))
                .opacity(enabled || selected ? 1 : 0.45)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The builder's tidy rows (owner request 2026-12-07). With `singleRowWhenFits` every item sits in one row at its
/// natural width while that row fits. Otherwise items go two per row in equal half-width columns, each filling its
/// column; an item whose natural width exceeds half the row takes a whole row alone. Order is kept, unless
/// `pairsShortItems` lets a short item wait for the next short one past long rows (`rows(widths:column:pairsShortItems:)`).
/// The arrangement is a pure function of the natural widths and the row width, so it only changes when the items or
/// the column width change: nothing reshuffles while the rest of the page moves.
struct BuilderPairGrid: Layout {
    var spacing: CGFloat = 8
    var singleRowWhenFits = false
    var pairsShortItems = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? Self.idealWidth(sizes, spacing: spacing, singleRowWhenFits: singleRowWhenFits)
        let frames = Self.frames(width: width, sizes: sizes, spacing: spacing, singleRowWhenFits: singleRowWhenFits, pairsShortItems: pairsShortItems)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        for (index, frame) in Self.frames(width: bounds.width, sizes: sizes, spacing: spacing, singleRowWhenFits: singleRowWhenFits, pairsShortItems: pairsShortItems).enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                  proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
    static func idealWidth(_ sizes: [CGSize], spacing: CGFloat, singleRowWhenFits: Bool) -> CGFloat {
        guard !sizes.isEmpty else { return 0 }
        if singleRowWhenFits { return sizes.map(\.width).reduce(0, +) + spacing * CGFloat(sizes.count - 1) }
        return 2 * (sizes.map(\.width).max() ?? 0) + spacing
    }
    /// Each item's frame (by index) in a row of `width`. Pure, so the arrangement is testable without rendering.
    static func frames(width: CGFloat, sizes: [CGSize], spacing: CGFloat, singleRowWhenFits: Bool, pairsShortItems: Bool = false) -> [CGRect] {
        guard !sizes.isEmpty else { return [] }
        if singleRowWhenFits, idealWidth(sizes, spacing: spacing, singleRowWhenFits: true) <= width + 0.5 {
            var x: CGFloat = 0
            return sizes.map { size in defer { x += size.width + spacing }; return CGRect(x: x, y: 0, width: size.width, height: size.height) }
        }
        let column = max(0, (width - spacing) / 2)
        let rows = rows(widths: sizes.map(\.width), column: column, pairsShortItems: pairsShortItems)
        var frames = Array(repeating: CGRect.zero, count: sizes.count), y: CGFloat = 0
        for row in rows {
            let height = row.map { sizes[$0].height }.max() ?? 0
            let alone = row.count == 1 && sizes[row[0]].width > column + 0.5
            for (slot, index) in row.enumerated() {
                frames[index] = CGRect(x: CGFloat(slot) * (column + spacing), y: y, width: alone ? width : column, height: height)
            }
            y += height + spacing
        }
        return frames
    }
    /// Rows of item indices. A "short" item fits a column (`width <= column`); a long item gets a row alone. Without
    /// `pairsShortItems` the order is kept and a short item before a long one stays alone. With it, a short item waits
    /// for the next short one (long rows go out in their place meanwhile), so short items always pair, relative order
    /// kept in both kinds; an odd last short item goes on the last row alone.
    static func rows(widths: [CGFloat], column: CGFloat, pairsShortItems: Bool) -> [[Int]] {
        var rows: [[Int]] = [], pair: [Int] = []
        for index in widths.indices {
            if widths[index] > column + 0.5 {
                if !pair.isEmpty && !pairsShortItems { rows.append(pair); pair = [] }
                rows.append([index])
            } else {
                pair.append(index)
                if pair.count == 2 { rows.append(pair); pair = [] }
            }
        }
        if !pair.isEmpty { rows.append(pair) }
        return rows
    }
}

/// How tall the quick menu gets against the screen it opens on (the preview's height, so ≈); orange when it would not fit.
@MainActor private struct OverviewHeightMeter: View {
    let height: CGFloat
    var body: some View {
        let screen = (NSScreen.main?.visibleFrame.height ?? 0) - 40   // the popover's arrow and margin
        let fits = height <= screen
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.text("Menu height")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(height > 0 && screen > 0 ? "≈ \(Int(height.rounded())) / \(Int(screen.rounded())) pt" : "—")
                    .monospacedDigit().foregroundStyle(fits ? Color.secondary : Color.orange)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(fits ? WindowTheme.accent : Color.orange)
                        .frame(width: screen > 0 ? geo.size.width * min(1, height / screen) : 0)
                        .animation(.easeInOut(duration: 0.25), value: height)
                }
            }
            .frame(height: 8)
            if !fits {
                Text(L10n.text("The menu is taller than the screen. Remove a block or make a chart smaller."))
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }
}
