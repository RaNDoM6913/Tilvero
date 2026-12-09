// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import AppKit
import SwiftUI
import PowerCore

/// The editing rules of the presets editor, pure so they are tested without a view (IA §5 "Validation").
enum QuickPresetEdit {
    enum Verdict: Equatable {
        case valid(Int)
        /// Not a value of this row (empty field, hours over 24, minutes over 59, zero, over 24 h, an illegal level).
        case invalid
        /// Already in the row at this index; the existing chip is highlighted.
        case duplicate(Int)
        /// The row is at its maximum (adding only).
        case full
    }

    /// Hours 0–24 and minutes 0–59 typed in the inline row; the total must be 1 min–24 h.
    static func minutes(hours: String, minutes: String) -> Int? {
        let h = hours.trimmingCharacters(in: .whitespaces), m = minutes.trimmingCharacters(in: .whitespaces)
        guard !(h.isEmpty && m.isEmpty) else { return nil }
        guard let hourValue = h.isEmpty ? 0 : Int(h), let minuteValue = m.isEmpty ? 0 : Int(m),
              (0...24).contains(hourValue), (0...59).contains(minuteValue) else { return nil }
        let total = hourValue * 60 + minuteValue
        return (1...1440).contains(total) ? total : nil
    }

    /// `editing` is the index of the chip being changed, `nil` when adding.
    static func verdict(_ value: Int?, row: QuickPresets.Row, in values: [Int], editing: Int?) -> Verdict {
        if editing == nil, values.count >= row.maximum { return .full }
        guard let value, row.accepts(value) else { return .invalid }
        if let index = values.firstIndex(of: value), index != editing { return .duplicate(index) }
        return .valid(value)
    }

    /// The row after the edit (normalised: unique, cut to the maximum). A row still in its natural order (durations
    /// ascending, levels descending) stays in it, so a new chip lands where it reads naturally; a row the user rearranged
    /// keeps that order: an edited chip stays in its place and a new one goes last.
    static func applying(_ value: Int, row: QuickPresets.Row, to values: [Int], editing: Int?) -> [Int] {
        var next = values
        if let editing, next.indices.contains(editing) { next[editing] = value } else { next.append(value) }
        if QuickPresets.isNaturallyOrdered(values, row: row) { next = QuickPresets.naturallyOrdered(next, row: row) }
        return QuickPresets.normalize(next, row: row)
    }

    /// The row with the chip at `from` dropped at `to` (both clamped to the row).
    static func moving(_ values: [Int], from: Int, to: Int) -> [Int] {
        guard values.indices.contains(from) else { return values }
        var next = values
        let value = next.remove(at: from)
        next.insert(value, at: min(max(to, 0), next.count))
        return next
    }

    /// The last chip of a row stays.
    static func canRemove(_ values: [Int]) -> Bool { values.count > 1 }
    static func removing(at index: Int, row: QuickPresets.Row, from values: [Int]) -> [Int] {
        guard canRemove(values), values.indices.contains(index) else { return values }
        var next = values; next.remove(at: index)
        return QuickPresets.normalize(next, row: row)
    }
    static func canAdd(_ values: [Int], row: QuickPresets.Row) -> Bool { values.count < row.maximum }

    /// Levels the row may still take, in display order.
    static func freeLevels(row: QuickPresets.Row, in values: [Int]) -> [Int] {
        row.legalLevels.filter { !values.contains($0) }
    }

    /// Fixed tail pills: never removable in step 1.
    static func fixedTail(_ row: QuickPresets.Row) -> [(label: String, spoken: String)] {
        switch row {
        case .sleepTimer: [(L10n.text("Custom timer time"), L10n.text("Custom timer time"))]
        case .keepAwake: [("∞", L10n.text("Until stopped")), (L10n.text("Until…"), L10n.text("Until…"))]
        case .overviewAwake: [("∞", L10n.text("Until stopped"))]
        case .sleepAtCharge, .awakeUntilCharge: []
        }
    }

    static func chipLabel(_ value: Int, row: QuickPresets.Row) -> String {
        row.kind == .level ? PresetLabel.level(value) : PresetLabel.duration(value, form: row == .overviewAwake ? .narrow : .standard)
    }
    static func spoken(_ value: Int, row: QuickPresets.Row) -> String {
        row.kind == .level ? PresetLabel.spokenLevel(value) : PresetLabel.spokenDuration(value)
    }

    /// VoiceOver names of a chip's two buttons and of a fixed chip.
    static func editLabel(_ value: Int, row: QuickPresets.Row) -> String { L10n.text("Change") + " " + spoken(value, row: row) }
    static func removeLabel(_ value: Int, row: QuickPresets.Row) -> String { L10n.text("Remove") + " " + spoken(value, row: row) }
    static func lockedLabel(_ spoken: String) -> String { spoken + ", " + L10n.text("cannot be removed") }

    static func title(_ row: QuickPresets.Row) -> String {
        switch row {
        case .sleepTimer: L10n.text("Sleep timer")
        case .keepAwake: L10n.text("Keep Awake")
        case .sleepAtCharge: L10n.text("Sleep at charge")
        case .awakeUntilCharge: L10n.text("Keep awake until charge")
        case .overviewAwake: L10n.text("Overview: Keep Awake")
        }
    }
    static func info(_ row: QuickPresets.Row) -> [String] {
        let first: String = switch row {
        case .sleepTimer: L10n.text("Sleep timer pills in the quick menu, up to 7. Custom always stays for any other time.")
        case .keepAwake: L10n.text("Keep Awake pills in the quick menu, up to 6. ∞ and Until… always stay.")
        case .sleepAtCharge: L10n.text("Sleep at charge levels, up to 6, from 5 to 95 %. Levels at or above the current charge are unavailable.")
        case .awakeUntilCharge: L10n.text("Keep awake until charge levels, up to 6, from 5 to 95 %. Levels at or above the current charge are unavailable.")
        case .overviewAwake: L10n.text("The Keep Awake strip of the quick Overview, up to 4. ∞ always stays.")
        }
        return [first, L10n.text("Drag pills to change their order. Editing never changes a running session.")]
    }
}

/// Settings › Quick menu: «Блоки обзора · Пресеты сна». Blocks is today's builder; Presets edits the five pill rows
/// with a full-size quick-menu preview built from the real pages.
@MainActor struct QuickMenuSettingsEditor: View {
    enum Page: String, CaseIterable, Identifiable {
        case blocks, presets
        var id: String { rawValue }
        var title: String { L10n.text(self == .blocks ? "Overview blocks" : "Sleep presets") }
    }
    var model: TilveroModel
    @State var page: Page = .blocks
    /// An open inline duration row to start with (render tests).
    var presetDraft: QuickPresetDurationDraft? = nil

    /// The page the switcher slides away from: each page draws its own switcher (in its card's heading row,
    /// `QuickMenuEditorHeading`), so the new one starts its selection here and slides to the new page.
    @State var origin: Page? = nil

    var body: some View {
        let control = QuickMenuPageSwitch(page: Binding(get: { page }, set: { new in
            guard new != page else { return }
            origin = page; page = new
        }), origin: $origin)
        switch page {
        case .blocks: QuickPanelBuilder(model: model, pageSwitch: control)
        case .presets: QuickPresetsEditor(model: model, initialDraft: presetDraft, pageSwitch: control)
        }
    }
}

/// What a page needs to draw the «Блоки обзора | Пресеты сна» switcher: the selection and the page it slides from.
struct QuickMenuPageSwitch {
    var page: Binding<QuickMenuSettingsEditor.Page>
    var origin: Binding<QuickMenuSettingsEditor.Page?>
}

/// The first row of the builder and presets cards: «Конструктор быстрого меню» on the left and, in Settings, the
/// «Блоки обзора | Пресеты сна» switcher on the right. When both do not fit on one line the switcher moves under the
/// heading, left-aligned; the heading wraps only between words.
@MainActor struct QuickMenuEditorHeading: View {
    var pageSwitch: QuickMenuPageSwitch?
    static let font = Font.system(size: 15, weight: .semibold)

    var body: some View {
        let title = Text(L10n.text("Quick panel builder")).font(Self.font).accessibilityAddTraits(.isHeader)
        if let pageSwitch {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    title.lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    QuickMenuPageSwitcher(control: pageSwitch)
                }
                VStack(alignment: .leading, spacing: 10) {
                    title.fixedSize(horizontal: false, vertical: true)
                    QuickMenuPageSwitcher(control: pageSwitch)
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { RenderProbe.frame("quick-menu-heading", $0) }
        } else {
            title
        }
    }
}

/// «Блоки обзора | Пресеты сна»: a Liquid Glass capsule track with the selected page as a solid accent capsule and
/// white semibold text, the other in regular primary text. Both segments have one fixed width, sized for the wider
/// semibold title, so the track never changes width; the selection slides from the previous page (instantly with
/// Reduce Motion). VoiceOver reads two buttons in a group, the current one selected; with Full Keyboard Access each
/// segment takes focus.
@MainActor struct QuickMenuPageSwitcher: View {
    typealias Page = QuickMenuSettingsEditor.Page
    let control: QuickMenuPageSwitch
    /// Where the accent capsule is drawn: starts at the page switched from and slides to the current one.
    @State private var shown: Page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(control: QuickMenuPageSwitch) {
        self.control = control
        _shown = State(initialValue: control.origin.wrappedValue ?? control.page.wrappedValue)
    }

    static let segmentHeight: CGFloat = 26
    static let inset: CGFloat = 3
    static let titlePadding: CGFloat = 16
    static let font = Font.system(size: 13, weight: .semibold)
    static let unselectedFont = Font.system(size: 13)

    /// One segment: the widest page title in semibold 13 pt plus its padding, cached per language.
    static var segmentWidth: CGFloat {
        if let cached = widths[L10n.language] { return cached }
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let widest = Page.allCases.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let value = (widest + 2 * titlePadding).rounded(.up)
        widths[L10n.language] = value
        return value
    }
    private static var widths: [String: CGFloat] = [:]
    /// The whole track.
    static var width: CGFloat { CGFloat(Page.allCases.count) * segmentWidth + 2 * inset }

    private var page: Page { control.page.wrappedValue }
    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.3) }

    var body: some View {
        let index = CGFloat(Page.allCases.firstIndex(of: shown) ?? 0)
        GlassEffectContainer {
            HStack(spacing: 0) {
                ForEach(Page.allCases) { item in segment(item) }
            }
            .background(alignment: .leading) {
                Capsule().fill(WindowTheme.accent)
                    .frame(width: Self.segmentWidth, height: Self.segmentHeight)
                    .offset(x: index * Self.segmentWidth)
            }
            .padding(Self.inset)
            .glassEffect(.regular, in: Capsule())
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("Quick menu"))
        .accessibilityIdentifier("quick-menu-editor-page")
        .onAppear { slide() }
        .onChange(of: page) { slide() }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { RenderProbe.frame("quick-menu-editor-page", $0) }
    }

    private func slide() {
        if control.origin.wrappedValue != nil { control.origin.wrappedValue = nil }
        guard shown != page else { return }
        withAnimation(animation) { shown = page }
    }

    private func segment(_ item: Page) -> some View {
        let lit = item == shown
        return Button { control.page.wrappedValue = item } label: {
            Text(item.title)
                .font(lit ? Self.font : Self.unselectedFont)
                .foregroundStyle(lit ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .frame(width: Self.segmentWidth, height: Self.segmentHeight)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(item == page ? [.isSelected] : [])
        .accessibilityIdentifier("quick-menu-editor-page-" + item.rawValue)
    }
}

/// The inline duration row's draft: which row, which chip (`nil` = a new one) and the two fields.
struct QuickPresetDurationDraft: Equatable {
    var row: QuickPresets.Row
    var index: Int?
    var hours: String
    var minutes: String
    var value: Int? { QuickPresetEdit.minutes(hours: hours, minutes: minutes) }
}

@MainActor struct QuickPresetsEditor: View {
    var model: TilveroModel
    private var store: QuickPresetStore { model.quickPresets }
    @State private var draft: QuickPresetDurationDraft?
    /// The group being edited; every edit bumps the generation, so the preview brings that group's screen back.
    @State private var follow: PassiveQuickPanelPreview.Follow
    /// The only width fact the layout uses: the body rebuilds when the breakpoint is crossed, not on every resize point.
    @State private var wide = true

    /// The Settings page switcher shown in the card's heading row (`nil`: the heading alone).
    var pageSwitch: QuickMenuPageSwitch?

    init(model: TilveroModel, initialDraft: QuickPresetDurationDraft? = nil, pageSwitch: QuickMenuPageSwitch? = nil) {
        self.model = model
        self.pageSwitch = pageSwitch
        _draft = State(initialValue: initialDraft)
        _follow = State(initialValue: .init(row: initialDraft?.row ?? .sleepTimer))
    }

    /// The saved presets with a valid draft applied, for the preview.
    private var previewPresets: QuickPresets {
        var value = store.presets
        if let draft, let minutes = draft.value,
           case .valid = QuickPresetEdit.verdict(minutes, row: draft.row, in: value[draft.row], editing: draft.index) {
            value[draft.row] = QuickPresetEdit.applying(minutes, row: draft.row, to: value[draft.row], editing: draft.index)
        }
        return value
    }

    /// Groups set the focus on every edit; each set is a new follow request, even for the same group.
    private var focus: Binding<QuickPresets.Row> {
        Binding(get: { follow.row }, set: { follow = .init(row: $0, generation: follow.generation &+ 1) })
    }

    var body: some View {
        let _ = RenderProbe.hit("QuickPresetsEditor")
        // One layout object switched at the breakpoint, so the drafts (state of the editor below) survive the switch.
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: Self.gap))
                          : AnyLayout(VStackLayout(alignment: .leading, spacing: Self.gap))
        layout {
            VStack(alignment: .leading, spacing: 12) {
                WindowTile {
                    VStack(alignment: .leading, spacing: 0) {
                        // The builder's 14 pt under the heading, plus the group's own 10 pt top padding (as in the H1 mockup).
                        QuickMenuEditorHeading(pageSwitch: pageSwitch).padding(.bottom, 14)
                        ForEach(QuickPresets.Row.allCases) { row in
                            if row != QuickPresets.Row.allCases.first { Divider() }
                            QuickPresetGroup(row: row, values: store[row], draft: $draft, focus: focus,
                                             commit: { store.set(row, $0) })
                        }
                    }
                }
                Button(L10n.text("Restore defaults")) { draft = nil; store.resetToDefaults() }
                    .buttonStyle(.borderless).foregroundStyle(WindowTheme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(WindowTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    .disabled(store.isDefault && draft == nil)
                    .accessibilityIdentifier("quick-presets-reset")
            }
            .frame(minWidth: Self.editorMinWidth, maxWidth: .infinity, alignment: .leading)
            QuickPresetsPreview(model: model, presets: previewPresets, follow: follow)
        }
        // minWidth 0: the frame reports the offered width, not the wider side-by-side child, so a narrow window stacks.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { Self.isWide($0.size.width) } action: { wide = $0 }
    }

    static let editorMinWidth: CGFloat = 380
    /// The builder's gap too, so the card (and the switcher in its heading) keeps its place when the page changes.
    static let gap: CGFloat = 24
    /// Editor minimum (380) + gap (24) + the quick menu (340): the preview stands beside the editor from here on.
    static let wideWidth: CGFloat = editorMinWidth + gap + QuickPanelMetrics.width
    static func isWide(_ width: CGFloat) -> Bool { width >= wideWidth }
}

/// The drag-to-reorder geometry of a group's chips, pure so it is tested without a view. Chips flow left to right and
/// wrap (`QuickPresetFlow`); while one is dragged the others take the places they will have once it is dropped.
enum QuickPresetReorder {
    /// Top-left corners of items of these sizes flowed into `width`, and the total height.
    static func flow(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> (points: [CGPoint], height: CGFloat) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width { y += line + spacing; x = 0; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing; line = max(line, size.height)
        }
        return (points, sizes.isEmpty ? 0 : y + line)
    }

    /// Item indices in display order with the item at `from` moved to `to`.
    static func order(count: Int, move: (from: Int, to: Int)?) -> [Int] {
        guard let move, (0..<count).contains(move.from) else { return Array(0..<count) }
        return QuickPresetEdit.moving(Array(0..<count), from: move.from, to: move.to)
    }

    /// The slot (0..<chips) whose drop place is nearest the dragged chip's centre: its start place plus the drag.
    /// `sizes` are the chips only (they come first in the flow, so the tail pills never shift them).
    static func target(from: Int, translation: CGSize, sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> Int {
        guard sizes.indices.contains(from), width > 0 else { return from }
        let size = sizes[from]
        func centre(slot: Int) -> CGPoint {
            let order = order(count: sizes.count, move: (from, slot))
            let point = flow(order.map { sizes[$0] }, width: width, spacing: spacing).points[slot]
            return CGPoint(x: point.x + size.width / 2, y: point.y + size.height / 2)
        }
        let start = centre(slot: from)
        let dragged = CGPoint(x: start.x + translation.width, y: start.y + translation.height)
        func distance(_ point: CGPoint) -> CGFloat { hypot(point.x - dragged.x, point.y - dragged.y) }
        var best = from, bestDistance = distance(start)
        for slot in sizes.indices where slot != from {
            let candidate = distance(centre(slot: slot))
            if candidate < bestDistance - 0.5 { best = slot; bestDistance = candidate }
        }
        return best
    }
}

/// One group: title, (i), counter, chips, «+ Добавить», and the inline duration row while one of its chips is edited.
/// Chips reorder by dragging, like the Overview blocks: the dragged chip is lifted and tinted, the others slide to
/// their new places, and on release it settles into its slot. The fixed tail pills and «+» never move.
@MainActor private struct QuickPresetGroup: View {
    let row: QuickPresets.Row
    let values: [Int]
    @Binding var draft: QuickPresetDurationDraft?
    @Binding var focus: QuickPresets.Row
    let commit: ([Int]) -> Void
    @State private var dragging: Int?
    @State private var translation: CGSize = .zero
    @State private var chipSizes: [Int: CGSize] = [:]
    @State private var flowWidth: CGFloat = 0
    static let spacing: CGFloat = 6

    private var ownDraft: QuickPresetDurationDraft? { draft?.row == row ? draft : nil }
    private var verdict: QuickPresetEdit.Verdict? {
        ownDraft.map { QuickPresetEdit.verdict($0.value, row: row, in: values, editing: $0.index) }
    }

    var body: some View {
        let from = dragging.flatMap { values.firstIndex(of: $0) }
        let target = from.map { slot(from: $0, translation: translation) }
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                Text(QuickPresetEdit.title(row)).font(.headline)
                SectionInfoButton(title: QuickPresetEdit.title(row), paragraphs: QuickPresetEdit.info(row), id: "quick-presets-info-" + row.rawValue)
                Spacer(minLength: 8)
                Text("\(values.count) / \(row.maximum)").foregroundStyle(.secondary).monospacedDigit()
                    .accessibilityLabel(QuickPresetEdit.title(row) + ": \(values.count) / \(row.maximum)")
            }
            QuickPresetFlow(spacing: Self.spacing, move: from.flatMap { start in target.map { (start, $0) } }) {
                ForEach(Array(values.enumerated()), id: \.element) { index, value in
                    let lifted = value == dragging
                    chip(index: index, value: value, lifted: lifted)
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { chipSizes[value] = $0 }
                        .offset(lifted ? translation : .zero)
                        .zIndex(lifted ? 1 : 0)
                        .animation(lifted ? nil : OverviewBlockList.settle, value: target)
                }
                ForEach(QuickPresetEdit.fixedTail(row), id: \.label) { tail in
                    QuickPresetLockedChip(label: tail.label, spoken: tail.spoken)
                        .animation(OverviewBlockList.settle, value: target)
                }
                addButton.animation(OverviewBlockList.settle, value: target)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { flowWidth = $0 }
            if let ownDraft { durationRow(ownDraft) }
        }
        .padding(.vertical, 10)
        .onDisappear { dragging = nil; translation = .zero }
    }

    private func slot(from: Int, translation: CGSize) -> Int {
        let sizes = values.compactMap { chipSizes[$0] }
        guard sizes.count == values.count else { return from }
        return QuickPresetReorder.target(from: from, translation: translation, sizes: sizes, width: flowWidth, spacing: Self.spacing)
    }

    /// Commits a new order; an open inline row follows its chip.
    private func move(from: Int, to: Int) {
        guard to != from, values.indices.contains(from) else { return }
        let next = QuickPresetEdit.moving(values, from: from, to: to)
        focus = row
        if let index = ownDraft?.index, values.indices.contains(index) { draft?.index = next.firstIndex(of: values[index]) }
        commit(next)
    }

    @ViewBuilder private func chip(index: Int, value: Int, lifted: Bool) -> some View {
        let editing = ownDraft?.index == index
        let duplicate: Bool = { if case .duplicate(let other) = verdict { return other == index }; return false }()
        QuickPresetChip(label: QuickPresetEdit.chipLabel(value, row: row), editing: editing, duplicate: duplicate, lifted: lifted,
                        canRemove: QuickPresetEdit.canRemove(values),
                        editLabel: QuickPresetEdit.editLabel(value, row: row),
                        removeLabel: QuickPresetEdit.removeLabel(value, row: row),
                        levelChoices: row.kind == .level ? QuickPresetEdit.freeLevels(row: row, in: values) : nil,
                        canMoveLeft: index > 0, canMoveRight: index < values.count - 1,
                        edit: {
                            focus = row
                            draft = QuickPresetDurationDraft(row: row, index: index, hours: String(value / 60), minutes: String(value % 60))
                        },
                        replace: { level in
                            focus = row
                            commit(QuickPresetEdit.applying(level, row: row, to: values, editing: index))
                        },
                        remove: {
                            focus = row
                            if ownDraft != nil { draft = nil }
                            commit(QuickPresetEdit.removing(at: index, row: row, from: values))
                        },
                        step: { offset in
                            withAnimation(OverviewBlockList.settle) { move(from: index, to: index + offset) }
                        },
                        dragChanged: { travel in
                            if dragging != value {
                                focus = row
                                withAnimation(.easeOut(duration: 0.15)) { dragging = value }
                            }
                            if dragging == value { translation = travel }
                        },
                        dragEnded: { travel in
                            guard dragging == value, let start = values.firstIndex(of: value) else {
                                dragging = nil; translation = .zero   // never left lifted
                                return
                            }
                            let slot = slot(from: start, translation: travel)
                            withAnimation(OverviewBlockList.settle) {
                                move(from: start, to: slot)
                                dragging = nil
                                translation = .zero
                            }
                        })
    }

    @ViewBuilder private var addButton: some View {
        let canAdd = QuickPresetEdit.canAdd(values, row: row)
        let limit = L10n.text("Maximum") + " \(row.maximum)"
        Group {
            if row.kind == .level {
                Menu {
                    ForEach(QuickPresetEdit.freeLevels(row: row, in: values), id: \.self) { level in
                        Button(PresetLabel.level(level)) {
                            focus = row
                            commit(QuickPresetEdit.applying(level, row: row, to: values, editing: nil))
                        }
                    }
                } label: { QuickPresetAddLabel() }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
            } else {
                Button {
                    focus = row
                    draft = QuickPresetDurationDraft(row: row, index: nil, hours: "0", minutes: "")
                } label: { QuickPresetAddLabel() }
                    .buttonStyle(.plain)
            }
        }
        .disabled(!canAdd)
        .opacity(canAdd ? 1 : 0.45)
        .help(canAdd ? L10n.text("Add") : limit)
        .accessibilityLabel(L10n.text("Add") + ": " + QuickPresetEdit.title(row))
        .accessibilityHint(canAdd ? "" : limit)
        .accessibilityIdentifier("quick-presets-add-" + row.rawValue)
    }

    private func durationRow(_ current: QuickPresetDurationDraft) -> some View {
        let valid: Bool = { if case .valid = verdict { return true }; return false }()
        return HStack(spacing: 8) {
            Text(L10n.text("Duration")).foregroundStyle(.secondary)
            field(text: Binding(get: { draft?.hours ?? "" }, set: { draft?.hours = $0 }), label: L10n.text("h"), valid: valid)
            Text(L10n.text("h"))
            field(text: Binding(get: { draft?.minutes ?? "" }, set: { draft?.minutes = $0 }), label: L10n.text("min"), valid: valid)
            Text(L10n.text("min"))
            Spacer(minLength: 8)
            Button(L10n.text("Cancel")) { draft = nil }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("quick-presets-cancel")
            Button(L10n.text("Done")) { confirm() }
                .buttonStyle(.borderedProminent).tint(WindowTheme.accent)
                .keyboardShortcut(.defaultAction)
                .disabled(!valid)
                .accessibilityIdentifier("quick-presets-done")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .padding(.bottom, 2)
    }

    private func field(text: Binding<String>, label: String, valid: Bool) -> some View {
        TextField(label, text: text)
            .textFieldStyle(.roundedBorder).monospacedDigit().multilineTextAlignment(.center)
            .frame(width: 44)
            .onSubmit { confirm() }
            .onExitCommand { draft = nil }
            .accessibilityLabel(label)
    }

    private func confirm() {
        guard let current = ownDraft, case .valid(let value) = verdict else { return }
        commit(QuickPresetEdit.applying(value, row: row, to: values, editing: current.index))
        draft = nil
    }
}

/// A preset chip: a click on it edits (durations: the inline row; levels: a popover of the free levels), ✕ removes,
/// dragging it reorders. One gesture handles both click and drag (a click is a drag of under 4 pt), so the whole chip is
/// a drag handle. Keyboard: Space/Return edits, Delete removes; VoiceOver adds Move left / Move right.
@MainActor private struct QuickPresetChip: View {
    let label: String
    let editing: Bool
    let duplicate: Bool
    let lifted: Bool
    let canRemove: Bool
    let editLabel: String
    let removeLabel: String
    /// Level rows: the free levels the chip can change to (a popover instead of the inline row).
    let levelChoices: [Int]?
    let canMoveLeft: Bool
    let canMoveRight: Bool
    let edit: () -> Void
    let replace: (Int) -> Void
    let remove: () -> Void
    /// VoiceOver: −1 / +1 places.
    let step: (Int) -> Void
    let dragChanged: (CGSize) -> Void
    let dragEnded: (CGSize) -> Void
    @State private var showsLevels = false
    @State private var travelling = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 5) {
            Text(label).font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(Color.primary).lineLimit(1)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(editLabel)
                .accessibilityAction { activate() }
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 14, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!canRemove).opacity(canRemove ? 1 : 0.35)
            .accessibilityLabel(removeLabel)
            .help(removeLabel)
        }
        .padding(.horizontal, 11).padding(.vertical, 5)
        .background(Capsule().fill(tinted ? WindowTheme.accent.opacity(0.18) : duplicate ? Color.orange.opacity(0.18) : Color.primary.opacity(0.07)))
        .overlay(Capsule().strokeBorder(stroke, lineWidth: tinted || duplicate ? 1.2 : 1))
        .background(Capsule().fill(.background).opacity(lifted ? 1 : 0))   // the lifted chip hides what it passes over
        .shadow(color: .black.opacity(lifted ? 0.18 : 0), radius: lifted ? 8 : 0, y: lifted ? 3 : 0)
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                if travelling || hypot(value.translation.width, value.translation.height) >= 4 {
                    travelling = true
                    dragChanged(value.translation)
                }
            }
            .onEnded { value in
                if travelling { dragEnded(value.translation) } else { activate() }
                travelling = false
            })
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.space, .return]) { _ in activate(); return .handled }
        .onDeleteCommand { if canRemove { remove() } }
        .popover(isPresented: $showsLevels, arrowEdge: .bottom) { levels }
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            if canMoveLeft { Button(L10n.text("Move left")) { step(-1) } }
            if canMoveRight { Button(L10n.text("Move right")) { step(1) } }
        }
    }

    private var tinted: Bool { editing || lifted }

    private func activate() {
        if levelChoices != nil { showsLevels = true } else { edit() }
    }

    /// The free levels, as chips, four to a row.
    private var levels: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(58), spacing: 6), count: 4), spacing: 6) {
            ForEach(levelChoices ?? [], id: \.self) { level in
                Button {
                    showsLevels = false
                    replace(level)
                } label: {
                    Text(PresetLabel.level(level)).font(.callout.weight(.medium)).monospacedDigit()
                        .frame(width: 58, height: 26)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PresetLabel.spokenLevel(level))
            }
        }
        .padding(12)
    }

    private var stroke: Color {
        if tinted { return WindowTheme.accent }
        if duplicate { return .orange }
        return contrast == .increased ? Color.primary.opacity(0.4) : .clear
    }
}

/// A fixed tail pill (lock mark): «Своё», ∞, «До…».
@MainActor private struct QuickPresetLockedChip: View {
    let label: String
    let spoken: String
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.tertiary)
            Text(label).font(.callout.weight(.medium)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 11).padding(.vertical, 5)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .overlay(Capsule().strokeBorder(contrast == .increased ? Color.primary.opacity(0.4) : .clear))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(QuickPresetEdit.lockedLabel(spoken))
        .help(L10n.text("cannot be removed"))
    }
}

@MainActor private struct QuickPresetAddLabel: View {
    var body: some View {
        Label(L10n.text("Add"), systemImage: "plus").font(.callout.weight(.medium)).labelStyle(.titleAndIcon)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .foregroundStyle(WindowTheme.accent)
            .contentShape(Capsule())
    }
}

/// Chips wrap onto the next line. While a chip is dragged (`move`), the other items take the places they will have once
/// it is dropped at `to`; the dragged one keeps its own place (its offset follows the pointer from there).
struct QuickPresetFlow: Layout {
    var spacing: CGFloat = 6
    var move: (from: Int, to: Int)? = nil
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let order = QuickPresetReorder.order(count: sizes.count, move: move)
        let moved = QuickPresetReorder.flow(order.map { sizes[$0] }, width: width, spacing: spacing).height
        let resting = QuickPresetReorder.flow(sizes, width: width, spacing: spacing).height
        return CGSize(width: width, height: max(moved, resting))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let order = QuickPresetReorder.order(count: sizes.count, move: move)
        let moved = QuickPresetReorder.flow(order.map { sizes[$0] }, width: bounds.width, spacing: spacing).points
        let resting = QuickPresetReorder.flow(sizes, width: bounds.width, spacing: spacing).points
        for (slot, index) in order.enumerated() {
            let point = index == move?.from ? resting[index] : moved[slot]
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}

/// The quick menu as it will look with the edited rows: one full-size, 340 pt preview whose tabs (Overview / Sleep /
/// Charge and, on Sleep, Timer / Keep Awake) switch screens like the real popover, built from the real pages
/// (`PassiveQuickPanelPreview`). Everything but the tabs is inert. It shows the screen of the group being edited and
/// switches there on every edit; the owner can still switch by hand.
@MainActor struct QuickPresetsPreview: View {
    let model: TilveroModel
    let presets: QuickPresets
    let follow: PassiveQuickPanelPreview.Follow

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        PassiveQuickPanelPreview(model: model, presets: presets, follow: follow, showsEveryPresetRow: true)
            // The Overview strip being edited is outlined, as the builder outlines its blocks.
            .environment(\.overviewHighlightedBlock, follow.row == .overviewAwake ? .keepAwake : nil)
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(.separator.opacity(0.5)))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
            .frame(width: QuickPanelMetrics.width)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.text("Live preview"))
            .accessibilityIdentifier("quick-presets-preview")
    }
}
