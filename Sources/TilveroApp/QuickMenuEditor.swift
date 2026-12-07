// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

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
/// with a passive 340 pt preview of the quick menu built from the real pill views.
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

    var body: some View {
        VStack(alignment: .leading, spacing: WindowTheme.tileGap) {
            Picker(L10n.text("Quick menu"), selection: $page) {
                ForEach(Page.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 300)
            .accessibilityIdentifier("quick-menu-editor-page")
            switch page {
            case .blocks: QuickPanelBuilder(model: model)
            case .presets: QuickPresetsEditor(model: model, initialDraft: presetDraft)
            }
        }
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
    /// The group being edited: its preview panel is emphasised.
    @State private var focus: QuickPresets.Row
    @State private var width: CGFloat = 1000

    init(model: TilveroModel, initialDraft: QuickPresetDurationDraft? = nil) {
        self.model = model
        _draft = State(initialValue: initialDraft)
        _focus = State(initialValue: initialDraft?.row ?? .sleepTimer)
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

    var body: some View {
        let wide = width >= Self.wideWidth
        // One layout object switched by width, so the drafts (state of the editor below) survive the switch.
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: Self.gap))
                          : AnyLayout(VStackLayout(alignment: .leading, spacing: Self.gap))
        layout {
            VStack(alignment: .leading, spacing: 12) {
                WindowTile {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(QuickPresets.Row.allCases) { row in
                            if row != QuickPresets.Row.allCases.first { Divider() }
                            QuickPresetGroup(row: row, values: store[row], draft: $draft, focus: $focus,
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
            QuickPresetsPreview(model: model, presets: previewPresets, focus: focus, columns: Self.previewColumns(width: width))
        }
        // minWidth 0: the frame reports the offered width, not the wider side-by-side child, so a narrow window stacks.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    static let editorMinWidth: CGFloat = 380
    static let gap: CGFloat = 20
    /// Editor minimum (380) + gap (20) + one preview column (340).
    static let wideWidth: CGFloat = editorMinWidth + gap + QuickPanelMetrics.width
    /// The two sleep menus side by side when the room left for the preview holds both, one above the other otherwise.
    static func previewColumns(width: CGFloat) -> Int {
        let room = width >= wideWidth ? width - editorMinWidth - gap : width
        return room >= 2 * QuickPanelMetrics.width + QuickPresetsPreview.spacing ? 2 : 1
    }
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

/// The quick menu's two sleep pages as they will look, 340 pt wide each, built from the real pill and row views:
/// Sleep timer (with Sleep at charge, With lid closed and Screen and sound) and Keep Awake (with Keep awake until charge,
/// With lid closed and Screen and sound), plus the Overview's Keep Awake strip, so every edited list is in view. The
/// panel of the group being edited is outlined. Passive (no hit testing, constant switches, no actions) and hidden from
/// VoiceOver.
@MainActor struct QuickPresetsPreview: View {
    let model: TilveroModel
    let presets: QuickPresets
    let focus: QuickPresets.Row
    var columns = 1
    static let spacing: CGFloat = 16

    enum Surface: Equatable, CaseIterable { case sleepTimer, keepAwake, overview }
    static func surface(for row: QuickPresets.Row) -> Surface {
        switch row {
        case .sleepTimer, .sleepAtCharge: .sleepTimer
        case .keepAwake, .awakeUntilCharge: .keepAwake
        case .overviewAwake: .overview
        }
    }

    /// The rows of a panel, top to bottom, as the quick menu's page has them.
    enum Section: Equatable, Hashable { case timerPills, sleepAtCharge, awakePills, awakeUntilCharge, lidClosed, lidComfort, overviewStrip }
    /// The timer page shows With lid closed only where the lid switch is available; Keep Awake always shows it.
    /// Screen and sound sits under it while the switch is on (as drawn here) and the feature is available.
    static func sections(_ surface: Surface, lidAvailable: Bool, comfortAvailable: Bool) -> [Section] {
        switch surface {
        case .sleepTimer: [.timerPills, .sleepAtCharge] + (lidAvailable ? [.lidClosed] + (comfortAvailable ? [.lidComfort] : []) : [])
        case .keepAwake: [.awakePills, .awakeUntilCharge, .lidClosed] + (comfortAvailable ? [.lidComfort] : [])
        case .overview: [.overviewStrip]
        }
    }
    private func sections(_ surface: Surface) -> [Section] {
        Self.sections(surface, lidAvailable: model.lidSleep.isAvailable, comfortAvailable: model.lidComfort.isAvailable)
    }

    var body: some View {
        let focused = Self.surface(for: focus)
        VStack(alignment: .leading, spacing: Self.spacing) {
            if columns >= 2 {
                HStack(alignment: .top, spacing: Self.spacing) {
                    panel(.sleepTimer, focused: focused == .sleepTimer)
                    panel(.keepAwake, focused: focused == .keepAwake)
                }
            } else {
                panel(.sleepTimer, focused: focused == .sleepTimer)
                panel(.keepAwake, focused: focused == .keepAwake)
            }
            panel(.overview, focused: focused == .overview)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .environment(\.locale, L10n.locale)
    }

    private func panel(_ surface: Surface, focused: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            if surface != .overview { CompactSleepTabs(selection: .constant(surface == .sleepTimer ? .timer : .awake)) }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(sections(surface), id: \.self) { section(surface, $0) }
            }
        }
        .padding(QuickPanelMetrics.padding)
        .frame(width: QuickPanelMetrics.width, alignment: .leading)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(focused ? AnyShapeStyle(WindowTheme.accent) : AnyShapeStyle(.separator), lineWidth: focused ? 1.5 : 0.5))
        .shadow(color: .black.opacity(focused ? 0.2 : 0.12), radius: focused ? 14 : 10, y: 6)
        .accessibilityIdentifier("quick-presets-preview-" + String(describing: surface))
    }

    @ViewBuilder private func section(_ surface: Surface, _ section: Section) -> some View {
        switch section {
        case .timerPills: durationPills(title: L10n.text("Sleep timer"), values: presets.sleepTimer, tail: .sleepTimer)
        case .awakePills: durationPills(title: L10n.text("Keep Awake"), values: presets.keepAwake, tail: .keepAwake)
        case .sleepAtCharge: levelPills(title: L10n.text("Sleep at charge"), values: presets.sleepAtCharge)
        case .awakeUntilCharge: levelPills(title: L10n.text("Keep awake until charge"), values: presets.awakeUntilCharge)
        case .lidClosed:
            Divider().padding(.vertical, 2)
            heading(L10n.text("With lid closed"), on: true)
        case .lidComfort:
            // The real row (collapsed: title, the two levels, chevron), so it shows the user's brightness and volume.
            LidComfortRow(model: model, mode: surface == .sleepTimer ? .scheduledSleep : .keepAwake).padding(.top, -2)
        case .overviewStrip: overview
        }
    }

    private func heading(_ title: String, on: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 14, weight: .semibold)).fixedSize()
            Image(systemName: "info.circle").font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Toggle(title, isOn: .constant(on)).toggleStyle(.switch).controlSize(.regular).labelsHidden().fixedSize()
        }
        .frame(height: 32)
    }

    /// The pill grid as `SleepTimerPillsPanel` / `KeepAwakePillsPanel` lay it out (four columns, tail pills last).
    private func durationPills(title: String, values: [Int], tail: QuickPresets.Row) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(title)
            SleepPillRows(pillWidth: nil) {
                ForEach(values, id: \.self) { minutes in
                    SleepDurationPill(title: PresetLabel.duration(minutes), selected: false,
                                      id: "preview.duration.\(minutes)", captionID: "preview.duration.\(minutes).caption", action: {})
                }
                ForEach(QuickPresetEdit.fixedTail(tail), id: \.label) { item in
                    SleepDurationPill(title: item.label, selected: false, id: "preview.tail." + item.label,
                                      captionID: "preview.tail." + item.label + ".caption", action: {})
                }
            }
        }
    }

    private func levelPills(title: String, values: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().padding(.vertical, 2)
            heading(title)
            HStack(spacing: 6) {
                ForEach(values, id: \.self) { level in
                    SleepAtChargePill(title: PresetLabel.level(level), selected: false, enabled: true,
                                      id: "preview.level.\(level)", action: {})
                }
            }
        }
    }

    /// The Overview's Keep Awake block as `OverviewKeepAwake` draws it (header, segments in their track, ∞, ›) with plain
    /// labels instead of its buttons, so nothing here can be pressed and it is not dimmed.
    private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(L10n.text("Keep Awake"), systemImage: "cup.and.saucer").font(.overviewBlockTitle)
                Spacer(minLength: 8)
                Toggle(L10n.text("Keep Awake"), isOn: .constant(false)).toggleStyle(.switch).controlSize(.regular).labelsHidden().fixedSize()
            }.frame(height: 26)
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    ForEach(presets.overviewAwake, id: \.self) { minutes in
                        Text(OverviewKeepAwake.label(minutes)).font(.system(size: 12, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 26)
                    }
                }
                .padding(3).background(Color.primary.opacity(0.07), in: Capsule())
                round { Text("∞").font(.system(size: 15, weight: .semibold)) }
                round { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
            }
        }
    }
    private func round<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(width: 34, height: 34).background(Color.primary.opacity(0.07), in: Circle())
    }
}
