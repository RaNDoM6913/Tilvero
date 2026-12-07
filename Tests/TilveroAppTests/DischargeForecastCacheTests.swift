// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 RaNDoM6913

import XCTest
import PowerCore
import PowerPersistence
@testable import TilveroApp

/// The model's forecast is memoised between renders and continues across an app relaunch through the store's launch gap.
@MainActor final class DischargeForecastCacheTests: XCTestCase {
    /// Uptime keeps running across an app relaunch; the forecast requires wall and monotonic clocks to agree.
    private static func snapshot(at date: Date, percent: Int, now: Date, uptime: TimeInterval) -> BatterySnapshot {
        BatterySnapshot(chargePercent: .init(value: percent, source: "fixture", collectedAt: date),
                        isCharging: .init(value: false, source: "fixture", collectedAt: date),
                        isExternalPower: .init(value: false, source: "fixture", collectedAt: date), collectedAt: date,
                        monotonicTime: uptime + date.timeIntervalSince(now))
    }

    /// A store holding a 16-minute discharge (90 % down to 82 %) written by an earlier app session, then a new model
    /// (a relaunch) over it whose first reading arrives a minute later.
    private func relaunchedModel() async throws -> (model: TilveroModel, box: SnapshotBox, now: Date, uptime: TimeInterval,
                                                cleanup: () -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = TestDefaults.name("ForecastCache"), defaults = TestDefaults.defaults(suite)
        let url = root.appendingPathComponent("history.sqlite")
        let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
        let store = try BatteryHistoryStore(url: url)
        for minute in stride(from: 16, through: 1, by: -1) {
            try await store.record(Self.snapshot(at: now.addingTimeInterval(Double(-minute) * 60), percent: 82 + minute / 2,
                                                  now: now, uptime: uptime))
        }
        try await store.close()
        let box = SnapshotBox(Self.snapshot(at: now, percent: 82, now: now, uptime: uptime))
        let model = TilveroModel(isDemo: false, preferences: defaults, historyURL: url, snapshotProvider: { box.value })
        await model.refresh()
        await model.waitForHistoryWork()
        return (model, box, now, uptime, { model.stop(); TestDefaults.remove(suite); try? FileManager.default.removeItem(at: root) })
    }

    private func assertEqual(_ a: DischargeForecast.Estimate?, _ b: DischargeForecast.Estimate?,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a == nil, b == nil, file: file, line: line)
        guard let a, let b else { return }
        XCTAssertEqual(a.lowerSeconds, b.lowerSeconds, file: file, line: line)
        XCTAssertEqual(a.upperSeconds, b.upperSeconds, file: file, line: line)
        XCTAssertEqual(a.observedSeconds, b.observedSeconds, file: file, line: line)
        XCTAssertEqual(a.seconds, b.seconds, file: file, line: line)
        XCTAssertEqual(a.points.map(\.date), b.points.map(\.date), file: file, line: line)
        XCTAssertEqual(a.points.map(\.percent), b.points.map(\.percent), file: file, line: line)
    }

    func testTheForecastContinuesRightAfterARelaunch() async throws {
        let fixture = try await relaunchedModel()
        defer { fixture.cleanup() }
        let model = fixture.model
        XCTAssertEqual(Set(model.history.map(\.segmentID)).count, 2, "The relaunch starts a new history segment.")
        XCTAssertTrue(model.historySummary?.gaps.contains { $0.reason == .launch } == true,
                      "The first refresh after a relaunch already publishes the launch gap with the samples.")
        let forecast = try XCTUnwrap(model.dischargeForecast, "One sample after the relaunch must not reset the forecast.")
        XCTAssertEqual(forecast.observedSeconds, 16 * 60, accuracy: 1, "The observed discharge spans both app sessions.")
        XCTAssertEqual(forecast.points.count, 17)
    }

    func testTheCachedForecastEqualsAFreshEstimateAndIsComputedOncePerChange() async throws {
        let fixture = try await relaunchedModel()
        defer { fixture.cleanup() }
        let model = fixture.model
        var counter = model.dischargeForecastComputations
        let first = model.dischargeForecast
        XCTAssertNotNil(first)
        for _ in 0..<5 { assertEqual(model.dischargeForecast, first) }
        XCTAssertEqual(model.dischargeForecastComputations, counter + 1, "Six reads without a change estimate once.")
        assertEqual(first, model.uncachedDischargeForecastForTesting)

        // A new snapshot and the sample its refresh records invalidate the cache.
        fixture.box.value = Self.snapshot(at: fixture.now.addingTimeInterval(60), percent: 81, now: fixture.now, uptime: fixture.uptime)
        await model.refresh()
        await model.waitForHistoryWork()
        counter = model.dischargeForecastComputations
        let second = try XCTUnwrap(model.dischargeForecast)
        _ = model.dischargeForecast
        XCTAssertEqual(model.dischargeForecastComputations, counter + 1, "A refresh recomputes once.")
        XCTAssertEqual(second.observedSeconds, 17 * 60, accuracy: 1, "The new sample is part of the estimate.")
        assertEqual(second, model.uncachedDischargeForecastForTesting)

        // A history change alone (same snapshot) invalidates too.
        counter = model.dischargeForecastComputations
        model.eraseHistory()
        XCTAssertNil(model.dischargeForecast, "A stale forecast must not survive an erase.")
        XCTAssertEqual(model.dischargeForecastComputations, counter + 1)
        assertEqual(model.dischargeForecast, model.uncachedDischargeForecastForTesting)
    }
}
