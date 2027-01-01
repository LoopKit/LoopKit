//
//  TemporaryScheduleOverrideTests.swift
//  LoopKitTests
//
//  Created by Michael Pangburn on 1/2/19.
//  Copyright © 2019 LoopKit Authors. All rights reserved.
//

import XCTest
import HealthKit

@testable import LoopKit

extension TimeZone {
    static var fixtureTimeZone: TimeZone {
        return TimeZone(secondsFromGMT: 25200)! // -0700
    }
    
    static var utcTimeZone: TimeZone {
        return TimeZone(secondsFromGMT: 0)!
    }
}

extension ISO8601DateFormatter {
    static func fixtureFormatter(timeZone: TimeZone = .fixtureTimeZone) -> Self {
        let formatter = self.init()

        formatter.formatOptions = .withInternetDateTime
        formatter.formatOptions.subtract(.withTimeZone)
        formatter.timeZone = timeZone

        return formatter
    }
}

class TemporaryScheduleOverrideTests: XCTestCase {

    let dateFormatter = ISO8601DateFormatter.localTimeDate()
    let epsilon = 1e-6

    let basalRateSchedule = BasalRateSchedule(dailyItems: [
        RepeatingScheduleValue(startTime: .hours(0), value: 1.2),
        RepeatingScheduleValue(startTime: .hours(6), value: 1.4),
        RepeatingScheduleValue(startTime: .hours(20), value: 1.0)
    ])!

    private func date(at time: String) -> Date {
        return dateFormatter.date(from: "2019-01-01T\(time):00")!
    }

    private func basalUpOverride(start: String, end: String) -> TemporaryScheduleOverride {
        return TemporaryScheduleOverride(
            context: .custom,
            settings: TemporaryPresetSettings(
                unit: .milligramsPerDeciliter,
                targetRange: nil,
                insulinNeedsScaleFactor: 1.5
            ),
            startDate: date(at: start),
            duration: .finite(date(at: end).timeIntervalSince(date(at: start))),
            enactTrigger: .local,
            syncIdentifier: UUID()
        )
    }

    private func applyingActiveBasalOverride(from start: String, to end: String, on schedule: BasalRateSchedule, referenceDate: Date? = nil) -> BasalRateSchedule {
        let override = basalUpOverride(start: start, end: end)
        let referenceDate = referenceDate ?? override.startDate
        return schedule.applyingBasalRateMultiplier(from: override, relativeTo: referenceDate)
    }

    // Override start aligns with schedule item start
    func testBasalRateScheduleOverrideStartTimeMatch() {
        let overrideBasalSchedule = applyingActiveBasalOverride(from: "00:00", to: "01:00", on: basalRateSchedule)
        let expected = BasalRateSchedule(dailyItems: [
            RepeatingScheduleValue(startTime: .hours(0), value: 1.8),
            RepeatingScheduleValue(startTime: .hours(1), value: 1.2),
            RepeatingScheduleValue(startTime: .hours(6), value: 1.4),
            RepeatingScheduleValue(startTime: .hours(20), value: 1.0)
        ])!

        XCTAssert(overrideBasalSchedule.equals(expected, accuracy: epsilon))
    }

    // Override contained fully within a schedule item
    func testBasalRateScheduleOverrideContained() {
        let overridden = applyingActiveBasalOverride(from: "02:00", to: "04:00", on: basalRateSchedule)
        let expected = BasalRateSchedule(dailyItems: [
            RepeatingScheduleValue(startTime: .hours(0), value: 1.2),
            RepeatingScheduleValue(startTime: .hours(2), value: 1.8),
            RepeatingScheduleValue(startTime: .hours(4), value: 1.2),
            RepeatingScheduleValue(startTime: .hours(6), value: 1.4),
            RepeatingScheduleValue(startTime: .hours(20), value: 1.0)
        ])!

        XCTAssert(overridden.equals(expected, accuracy: epsilon))
    }

    // Override end aligns with schedule item start
    func testBasalRateScheduleOverrideEndTimeMatch() {
        let overridden = applyingActiveBasalOverride(from: "02:00", to: "06:00", on: basalRateSchedule)
        let expected = BasalRateSchedule(dailyItems: [
            RepeatingScheduleValue(startTime: .hours(0), value: 1.2),
            RepeatingScheduleValue(startTime: .hours(2), value: 1.8),
            RepeatingScheduleValue(startTime: .hours(6), value: 1.4),
            RepeatingScheduleValue(startTime: .hours(20), value: 1.0)
        ])!

        XCTAssert(overridden.equals(expected, accuracy: epsilon))
    }

    // Override completely encapsulates schedule item
    func testBasalRateScheduleOverrideEncapsulate() {
        let overridden = applyingActiveBasalOverride(from: "02:00", to: "22:00", on: basalRateSchedule)
        let expected = BasalRateSchedule(dailyItems: [
            RepeatingScheduleValue(startTime: .hours(0), value: 1.2),
            RepeatingScheduleValue(startTime: .hours(2), value: 1.8),
            RepeatingScheduleValue(startTime: .hours(6), value: 2.1),
            RepeatingScheduleValue(startTime: .hours(20), value: 1.5),
            RepeatingScheduleValue(startTime: .hours(22), value: 1.0),
        ])!

        XCTAssert(overridden.equals(expected, accuracy: epsilon))
    }

    func testSingleBasalRateSchedule() {
        let basalRateSchedule = BasalRateSchedule(dailyItems: [
            RepeatingScheduleValue(startTime: .hours(0), value: 1.0)
        ])!
        let overridden = applyingActiveBasalOverride(from: "08:00", to: "12:00", on: basalRateSchedule)
        let expected = BasalRateSchedule(dailyItems: [
            RepeatingScheduleValue(startTime: .hours(0), value: 1.0),
            RepeatingScheduleValue(startTime: .hours(8), value: 1.5),
            RepeatingScheduleValue(startTime: .hours(12), value: 1.0)
        ])!

        XCTAssert(overridden.equals(expected, accuracy: epsilon))
    }

    func testOverrideCrossingMidnight() {
        var override = basalUpOverride(start: "22:00", end: "23:00")
        override.duration += .hours(5) // override goes from 10pm to 4am of the next day

        let overridden = basalRateSchedule.applyingBasalRateMultiplier(from: override, relativeTo: date(at: "22:00"))
        let expected = BasalRateSchedule(dailyItems: [
            RepeatingScheduleValue(startTime: .hours(0), value: 1.8),
            RepeatingScheduleValue(startTime: .hours(4), value: 1.2),
            RepeatingScheduleValue(startTime: .hours(6), value: 1.4),
            RepeatingScheduleValue(startTime: .hours(20), value: 1.0),
            RepeatingScheduleValue(startTime: .hours(22), value: 1.5)
        ])!

        XCTAssert(overridden.equals(expected, accuracy: epsilon))
    }

    func testMultiDayOverride() {
        var override = basalUpOverride(start: "02:00", end: "22:00")
        override.duration += .hours(48) // override goes from 2am until 10pm two days later

        let overridden = basalRateSchedule.applyingBasalRateMultiplier(
            from: override,
            relativeTo: date(at: "02:00") + .hours(24)
        )

        // expect full schedule override; start/end dates are too distant to have an effect
        let expected = BasalRateSchedule(dailyItems: [
            RepeatingScheduleValue(startTime: .hours(0), value: 1.8),
            RepeatingScheduleValue(startTime: .hours(6), value: 2.1),
            RepeatingScheduleValue(startTime: .hours(20), value: 1.5)
        ])!

        XCTAssert(overridden.equals(expected, accuracy: epsilon))
    }

    func testOutdatedOverride() {
        let overridden = applyingActiveBasalOverride(from: "02:00", to: "04:00", on: basalRateSchedule,
                                                     referenceDate: date(at: "12:00").addingTimeInterval(.hours(24)))
        let expected = basalRateSchedule

        XCTAssert(overridden.equals(expected, accuracy: epsilon))
    }

    func testFarFutureOverride() {
        let overridden = applyingActiveBasalOverride(from: "10:00", to: "12:00", on: basalRateSchedule,
                                                     referenceDate: date(at: "02:00").addingTimeInterval(-.hours(24)))
        let expected = basalRateSchedule

        XCTAssert(overridden.equals(expected, accuracy: epsilon))
    }

    func testIndefiniteOverride() {
        var override = basalUpOverride(start: "02:00", end: "22:00")
        override.duration = .indefinite
        let overridden = basalRateSchedule.applyingBasalRateMultiplier(from: override, relativeTo: date(at: "02:00"))

        // expect full schedule overridden
        let expected = BasalRateSchedule(dailyItems: [
            RepeatingScheduleValue(startTime: .hours(0), value: 1.8),
            RepeatingScheduleValue(startTime: .hours(6), value: 2.1),
            RepeatingScheduleValue(startTime: .hours(20), value: 1.5)
        ])!

        XCTAssert(overridden.equals(expected, accuracy: epsilon))
    }
    
    func testDurationIsInfinite() {
        let tempOverride = TemporaryScheduleOverride(context: .custom,
                                                     settings: .init(unit: .milligramsPerDeciliter, targetRange: DoubleRange(minValue: 120, maxValue: 150)),
                                                     startDate: Date(),
                                                     duration: .indefinite,
                                                     enactTrigger: .local,
                                                     syncIdentifier: UUID())
        XCTAssertTrue(tempOverride.duration.isInfinite)
    }

    // MARK: - Target range tests

    func testActiveTargetRangeOverride() {
        let overrideRange = DoubleRange(minValue: 120, maxValue: 140)
        let overrideStart = Date()
        let overrideDuration = TimeInterval(hours: 4)
        let settings = TemporaryPresetSettings(unit: .milligramsPerDeciliter, targetRange: overrideRange)
        let override = TemporaryScheduleOverride(context: .custom, settings: settings, startDate: overrideStart, duration: .finite(overrideDuration), enactTrigger: .local, syncIdentifier: UUID())
        let normalRange = DoubleRange(minValue: 95, maxValue: 105)
        let rangeSchedule = GlucoseRangeSchedule(unit: .milligramsPerDeciliter, dailyItems: [RepeatingScheduleValue(startTime: 0, value: normalRange)])!.applyingOverride(override)

        XCTAssertEqual(rangeSchedule.value(at: overrideStart), overrideRange)
        XCTAssertEqual(rangeSchedule.value(at: overrideStart + overrideDuration / 2), overrideRange)
        XCTAssertEqual(rangeSchedule.value(at: overrideStart + overrideDuration), overrideRange)
        XCTAssertEqual(rangeSchedule.value(at: overrideStart + overrideDuration + .hours(2)), overrideRange)
    }

    func testFutureTargetRangeOverride() {
        let overrideRange = DoubleRange(minValue: 120, maxValue: 140)
        let overrideStart = Date() + .hours(2)
        let overrideDuration = TimeInterval(hours: 4)
        let settings = TemporaryPresetSettings(unit: .milligramsPerDeciliter, targetRange: overrideRange)
        let futureOverride = TemporaryScheduleOverride(context: .custom, settings: settings, startDate: overrideStart, duration: .finite(overrideDuration), enactTrigger: .local, syncIdentifier: UUID())
        let normalRange = DoubleRange(minValue: 95, maxValue: 105)
        let rangeSchedule = GlucoseRangeSchedule(unit: .milligramsPerDeciliter, dailyItems: [RepeatingScheduleValue(startTime: 0, value: normalRange)])!.applyingOverride(futureOverride)

        XCTAssertEqual(rangeSchedule.value(at: overrideStart + .minutes(-5)), normalRange)
        XCTAssertEqual(rangeSchedule.value(at: overrideStart), overrideRange)
        XCTAssertEqual(rangeSchedule.value(at: overrideStart + overrideDuration), overrideRange)
        XCTAssertEqual(rangeSchedule.value(at: overrideStart + overrideDuration + .hours(2)), overrideRange)
    }

    func testTimelineCarbRatioApplication() {
        let timeline: [AbsoluteScheduleValue<Double>] = [
            AbsoluteScheduleValue(startDate: .t(1) , endDate: .t(2), value: 10),
            AbsoluteScheduleValue(startDate: .t(2) , endDate: .t(3), value: 12),
            AbsoluteScheduleValue(startDate: .t(3) , endDate: .t(4), value: 15),
            AbsoluteScheduleValue(startDate: .t(4) , endDate: .t(5), value: 10),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(2.5), end: .t(3.5)),
            .custom(scale: 0.2, start: .t(4.5), end: .t(5))
        ]

        let applied = overrides.applyCarbRatio(over: timeline)

        let times = applied.map { $0.startDate }
        let expectedTimes: [Date] = [.t(1), .t(2), .t(2.5), .t(3), .t(3.5), .t(4), .t(4.5)]
        XCTAssertEqual(expectedTimes, times)

        let values = applied.map { $0.value }
        let expectedValues: [Double] = [10, 12, 24, 30, 15, 10, 50]
        XCTAssertEqual(expectedValues, values)
    }

    func testTimelineSensitivityApplicationOverrideCoveringEntireFirstSegment() {
        let testingDateFormatter = DateFormatter.descriptionFormatter

        func d(_ input: String) -> Date {
            return testingDateFormatter.date(from: input)!
        }

        let timeline: [AbsoluteScheduleValue<Double>] = [
            AbsoluteScheduleValue(startDate: d("2025-09-10 00:05:00 +0000") , endDate: d("2025-09-10 05:00:00 +0000"), value: 55),
            AbsoluteScheduleValue(startDate: d("2025-09-10 05:00:00 +0000") , endDate: d("2025-09-10 14:00:00 +0000"), value: 45),
            AbsoluteScheduleValue(startDate: d("2025-09-10 14:00:00 +0000") , endDate: d("2025-09-11 02:10:00 +0000"), value: 45),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.1, start: d("2025-07-22 21:35:24 +0000"), end: d("2025-09-10 18:59:54 +0000")),
            .custom(scale: 0.2, start: d("2025-09-10 18:59:54 +0000"), end: d("2025-09-10 19:00:39 +0000"))
        ]

        let applied = overrides.applySensitivity(over: timeline)

        XCTAssertEqual(5, applied.count)

        XCTAssertEqual(d("2025-09-10 00:05:00 +0000"), applied[0].startDate)
        XCTAssertEqual(d("2025-09-10 05:00:00 +0000"), applied[0].endDate)
        XCTAssertEqual(550, applied[0].value)

        XCTAssertEqual(d("2025-09-10 05:00:00 +0000"), applied[1].startDate)
        XCTAssertEqual(d("2025-09-10 14:00:00 +0000"), applied[1].endDate)
        XCTAssertEqual(450, applied[1].value)

        XCTAssertEqual(d("2025-09-10 14:00:00 +0000"), applied[2].startDate)
        XCTAssertEqual(d("2025-09-10 18:59:54 +0000"), applied[2].endDate)
        XCTAssertEqual(450, applied[2].value)

        XCTAssertEqual(d("2025-09-10 18:59:54 +0000"), applied[3].startDate)
        XCTAssertEqual(d("2025-09-10 19:00:39 +0000"), applied[3].endDate)
        XCTAssertEqual(225, applied[3].value)

        XCTAssertEqual(d("2025-09-10 19:00:39 +0000"), applied[4].startDate)
        XCTAssertEqual(d("2025-09-11 02:10:00 +0000"), applied[4].endDate)
        XCTAssertEqual(45, applied[4].value)
    }

    func testDeletedOverridesShouldBeIgnored() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(0) , endDate: .t(24), value: 50.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            TemporaryScheduleOverride(
                context: .custom,
                settings: TemporaryPresetSettings(targetRange: nil, insulinNeedsScaleFactor: 0.5),
                startDate: .t(-200),
                duration: .indefinite,
                enactTrigger: .local,
                syncIdentifier: UUID(),
                actualEnd: .deleted
            ),
            TemporaryScheduleOverride(
                context: .custom,
                settings: TemporaryPresetSettings(targetRange: nil, insulinNeedsScaleFactor: 0.5),
                startDate: .t(-100),
                duration: .indefinite,
                enactTrigger: .local,
                syncIdentifier: UUID(),
                actualEnd: .deleted
            ),
        ]

        let applied = overrides.applySensitivity(over: timeline)

        let times = applied.map { $0.startDate }
        let expectedTimes: [Date] = [.t(0)]
        XCTAssertEqual(expectedTimes, times)

        let values = applied.map { $0.value }
        let expectedValues: [Double] = [50]
        XCTAssertEqual(expectedValues, values)
    }

    // Regression for an OOM crash (SIGABRT / swift_abortAllocationFailure) seen
    // during manual-bolus recommendation while an indefinite-duration override is
    // active. An indefinite override's `scheduledEndDate` must be the finite
    // `.distantFuture` sentinel that the setter already uses to mean "indefinite"
    // -- NOT `startDate + .infinity`. An infinite Date poisons any timeline math
    // that steps by date (e.g. DailyValueSchedule.between), producing an unbounded
    // array.
    func testIndefiniteOverrideScheduledEndDateIsFinite() {
        let override = TemporaryScheduleOverride(
            context: .custom,
            settings: TemporaryPresetSettings(targetRange: nil, insulinNeedsScaleFactor: 1.15),
            startDate: date(at: "12:00"),
            duration: .indefinite,
            enactTrigger: .local,
            syncIdentifier: UUID()
        )
        XCTAssertTrue(override.scheduledEndDate.timeIntervalSinceReferenceDate.isFinite,
                      "indefinite override scheduledEndDate must be finite")
        XCTAssertEqual(override.scheduledEndDate, .distantFuture)
        XCTAssertTrue(override.actualEndDate.timeIntervalSinceReferenceDate.isFinite,
                      "indefinite override actualEndDate must be finite")
    }

    // Without the non-finite guard in DailyValueSchedule.between, this call
    // recurses (24h chunks) forever and exhausts memory -- the proximate cause of
    // the bolus-recommendation crash. With the guard it returns immediately.
    func testBasalScheduleBetweenWithNonFiniteEndDoesNotExpand() {
        let infiniteEnd = Date(timeIntervalSinceReferenceDate: .infinity)
        let result = basalRateSchedule.between(start: date(at: "12:00"), end: infiniteEnd)
        XCTAssertTrue(result.isEmpty, "between() with a non-finite end must not expand")
    }

    func testTimelineSensitivityApplication() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(1) , endDate: .t(2), value: 50.0),
            AbsoluteScheduleValue(startDate: .t(2) , endDate: .t(3), value: 75.0),
            AbsoluteScheduleValue(startDate: .t(3) , endDate: .t(4), value: 25.0),
            AbsoluteScheduleValue(startDate: .t(4) , endDate: .t(5), value: 100.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(2.5), end: .t(3.5)),
            .custom(scale: 0.2, start: .t(4.5), end: .t(5))
        ]

        let applied = overrides.applySensitivity(over: timeline)

        let times = applied.map { $0.startDate }
        let expectedTimes: [Date] = [.t(1), .t(2), .t(2.5), .t(3), .t(3.5), .t(4), .t(4.5)]
        XCTAssertEqual(expectedTimes, times)

        let values = applied.map { $0.value }
        let expectedValues: [Double] = [50, 75, 150, 50, 25, 100, 500]
        XCTAssertEqual(expectedValues, values)
    }

    func testTimelineSensitivityApplicationStartingAtSameTime() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(1) , endDate: .t(2), value: 50.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(1), end: .t(1.5))
        ]

        let applied = overrides.applySensitivity(over: timeline)

        let times = applied.map { $0.startDate }
        let expectedTimes: [Date] = [.t(1), .t(1.5)]
        XCTAssertEqual(expectedTimes, times)

        let values = applied.map { $0.value }
        let expectedValues: [Double] = [100, 50]
        XCTAssertEqual(expectedValues, values)
    }

    func testTimelineSensitivityApplicationEndingAtSameTime() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(1) , endDate: .t(2), value: 50.0),
            AbsoluteScheduleValue(startDate: .t(2) , endDate: .t(3), value: 120.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(1.5), end: .t(2))
        ]

        let applied = overrides.applySensitivity(over: timeline)

        let times = applied.map { $0.startDate }
        let expectedTimes: [Date] = [.t(1), .t(1.5), .t(2)]
        XCTAssertEqual(expectedTimes, times)

        let values = applied.map { $0.value }
        let expectedValues: [Double] = [50, 100, 120]
        XCTAssertEqual(expectedValues, values)
    }

    // Regression: a preset already active at an entry's start and ending exactly at that
    // entry's end used to make no progress in the splitting loop and append forever.
    func testTimelineSensitivityApplicationActivePresetEndingAtEntryEnd() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(1) , endDate: .t(2), value: 50.0),
            AbsoluteScheduleValue(startDate: .t(2) , endDate: .t(3), value: 120.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(1.5), end: .t(3))
        ]

        let applied = overrides.applySensitivity(over: timeline)

        let times = applied.map { $0.startDate }
        let expectedTimes: [Date] = [.t(1), .t(1.5), .t(2)]
        XCTAssertEqual(expectedTimes, times)

        let endTimes = applied.map { $0.endDate }
        let expectedEndTimes: [Date] = [.t(1.5), .t(2), .t(3)]
        XCTAssertEqual(expectedEndTimes, endTimes)

        let values = applied.map { $0.value }
        let expectedValues: [Double] = [50, 100, 240]
        XCTAssertEqual(expectedValues, values)
    }

    // Back-to-back presets meeting exactly at an entry boundary must not produce a zero-width segment.
    func testTimelineSensitivityApplicationAdjacentPresetsAtEntryBoundary() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(1) , endDate: .t(2), value: 50.0),
            AbsoluteScheduleValue(startDate: .t(2) , endDate: .t(3), value: 120.0),
            AbsoluteScheduleValue(startDate: .t(3) , endDate: .t(4), value: 80.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(1.5), end: .t(3)),
            .custom(scale: 0.25, start: .t(3), end: .t(4)),
        ]

        let applied = overrides.applySensitivity(over: timeline)

        let times = applied.map { $0.startDate }
        let expectedTimes: [Date] = [.t(1), .t(1.5), .t(2), .t(3)]
        XCTAssertEqual(expectedTimes, times)

        let endTimes = applied.map { $0.endDate }
        let expectedEndTimes: [Date] = [.t(1.5), .t(2), .t(3), .t(4)]
        XCTAssertEqual(expectedEndTimes, endTimes)

        let values = applied.map { $0.value }
        let expectedValues: [Double] = [50, 100, 240, 320]
        XCTAssertEqual(expectedValues, values)
    }

    // Regression: same shape as the field crash — the basal timeline ends at "now" and the
    // active preset has been truncated to end at "now" as well.
    func testTimelineBasalApplicationPresetTruncatedToTimelineEnd() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(0) , endDate: .t(1), value: 1.0),
            AbsoluteScheduleValue(startDate: .t(1) , endDate: .t(2), value: 0.5),
        ]

        var override: TemporaryScheduleOverride = .custom(scale: 1.5, start: .t(0.5), end: .t(5))
        override.scheduledEndDate = .t(2)

        let applied = [override].applyBasal(over: timeline)

        let times = applied.map { $0.startDate }
        let expectedTimes: [Date] = [.t(0), .t(0.5), .t(1)]
        XCTAssertEqual(expectedTimes, times)

        let endTimes = applied.map { $0.endDate }
        let expectedEndTimes: [Date] = [.t(0.5), .t(1), .t(2)]
        XCTAssertEqual(expectedEndTimes, endTimes)

        let values = applied.map { $0.value }
        let expectedValues: [Double] = [1.0, 1.5, 0.75]
        XCTAssertEqual(expectedValues, values)
    }

    /// An override whose end lands exactly on the end of a timeline entry it is
    /// active over used to spin forever in `apply(over:transform:)`: the preset
    /// index never advanced, `start` never advanced, and the loop never broke, so
    /// it appended a zero-length entry per pass until allocation failed. Seen in
    /// the field as a crash in `swift_abortAllocationFailure` under
    /// `Array.append` while recommending a manual bolus -- that path truncates
    /// the active override to end exactly at the dose time.
    func testTimelineApplicationWithOverrideEndingExactlyAtEntryEnd() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(1), endDate: .t(2), value: 50.0),
            AbsoluteScheduleValue(startDate: .t(2), endDate: .t(3), value: 120.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(1), end: .t(2))
        ]

        let applied = overrides.applySensitivity(over: timeline)

        XCTAssertEqual([Date.t(1), .t(2)], applied.map { $0.startDate })
        XCTAssertEqual([Date.t(2), .t(3)], applied.map { $0.endDate })
        XCTAssertEqual([100.0, 120.0], applied.map { $0.value })
    }

    /// Same boundary condition on the basal path, which is where the field crash
    /// was reported (`applyBasal` -> `apply` -> `Array.append`).
    func testBasalApplicationWithOverrideEndingExactlyAtEntryEnd() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(1), endDate: .t(2), value: 1.0),
            AbsoluteScheduleValue(startDate: .t(2), endDate: .t(3), value: 2.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(1), end: .t(2))
        ]

        let applied = overrides.applyBasal(over: timeline)

        XCTAssertEqual([Date.t(1), .t(2)], applied.map { $0.startDate })
        XCTAssertEqual([Date.t(2), .t(3)], applied.map { $0.endDate })
        XCTAssertEqual([0.5, 2.0], applied.map { $0.value })
    }

    /// The override covers the entry exactly AND is the only entry, so the loop
    /// reaches `start == entry.endDate == preset.actualEndDate` with nothing
    /// after it to advance into.
    func testTimelineApplicationWithOverrideExactlyCoveringSoleEntry() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(1), endDate: .t(2), value: 50.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(1), end: .t(2))
        ]

        let applied = overrides.applySensitivity(over: timeline)

        XCTAssertEqual([Date.t(1)], applied.map { $0.startDate })
        XCTAssertEqual([Date.t(2)], applied.map { $0.endDate })
        XCTAssertEqual([100.0], applied.map { $0.value })
    }

    func testTimelineSensitivityApplicationInMiddleOfTimeRange() {
        let timeline = [
            AbsoluteScheduleValue(startDate: .t(1) , endDate: .t(3), value: 50.0),
        ]

        let overrides: [TemporaryScheduleOverride] = [
            .custom(scale: 0.5, start: .t(1.5), end: .t(2))
        ]

        let applied = overrides.applySensitivity(over: timeline)

        let times = applied.map { $0.startDate }
        let expectedTimes: [Date] = [.t(1), .t(1.5), .t(2)]
        XCTAssertEqual(expectedTimes, times)

        let values = applied.map { $0.value }
        let expectedValues: [Double] = [50, 100, 50]
        XCTAssertEqual(expectedValues, values)
    }

    func testTargetOverride() {
        let scheduledRange = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 100)...LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 110)
        let overrideRange = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 80)...LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 90)

        let timeline = [
            AbsoluteScheduleValue(
                startDate: .t(0),
                endDate: .t(4),
                value: scheduledRange
            ),
        ]

        var overrides: [TemporaryScheduleOverride] = [
            .init(
                context: .preMeal,
                settings: .init(targetRange: overrideRange),
                startDate: .t(2),
                duration: .finite(.hours(1)),
                enactTrigger: .local,
                syncIdentifier: UUID()
            )
        ]

        // Test override in future
        var applied = overrides.applyTarget(over: timeline, at: .t(0))

        var times = applied.map { $0.startDate }
        var expectedTimes: [Date] = [.t(0), .t(2)]
        XCTAssertEqual(expectedTimes, times)
        XCTAssertEqual(.t(4), applied.last!.endDate)

        var values = applied.map { $0.value }
        var expectedValues: [ClosedRange<LoopQuantity>] = [
            scheduledRange,
            overrideRange
        ]
        XCTAssertEqual(expectedValues, values)

        // Test override currently running
        applied = overrides.applyTarget(over: timeline, at: .t(2.5))

        times = applied.map { $0.startDate }
        expectedTimes = [.t(0), .t(2)]
        XCTAssertEqual(expectedTimes, times)
        XCTAssertEqual(.t(4), applied.last!.endDate)

        values = applied.map { $0.value }
        expectedValues = [
            scheduledRange,
            overrideRange
        ]
        XCTAssertEqual(expectedValues, values)

        // Test override expired
        applied = overrides.applyTarget(over: timeline, at: .t(3.5))

        times = applied.map { $0.startDate }
        expectedTimes = [.t(0)]
        XCTAssertEqual(expectedTimes, times)
        XCTAssertEqual(.t(4), applied.last!.endDate)

        values = applied.map { $0.value }
        expectedValues = [
            scheduledRange
        ]
        XCTAssertEqual(expectedValues, values)

        // Test override canceled 30 minutes after start (at 2.5 hours)
        overrides[0].actualEnd = .early(.t(2.5))
        applied = overrides.applyTarget(over: timeline, at: .t(2.8))

        times = applied.map { $0.startDate }
        XCTAssertEqual([.t(0)], times)
        XCTAssertEqual(.t(4), applied.last!.endDate)

        values = applied.map { $0.value }
        XCTAssertEqual([scheduledRange], values)
    }

}

extension Date {
    static func t(_ hours: Double) -> Date {
        return .init(timeIntervalSince1970: .hours(hours))
    }
}

extension TemporaryScheduleOverride {
    static func custom(scale: Double? = nil, target: ClosedRange<Double>? = nil, start: Date, end: Date?) -> TemporaryScheduleOverride {
        let targetRange = target.map {
            ClosedRange(uncheckedBounds: (
                lower: LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: $0.lowerBound),
                upper: LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: $0.upperBound)))
        }
        let settings = TemporaryPresetSettings(targetRange: targetRange, insulinNeedsScaleFactor: scale)
        let duration: TimeInterval? = end.map { $0.timeIntervalSince(start) }
        return TemporaryScheduleOverride(
            context: .custom,
            settings: settings,
            startDate: start,
            duration: duration != nil ? .finite(duration!) : .indefinite,
            enactTrigger: .local,
            syncIdentifier: UUID()
        )
    }
}

class TemporaryScheduleOverrideContextCodableTests: XCTestCase {
    func testCodablePreMeal() throws {
        try assertTemporaryScheduleOverrideContextCodable(.preMeal, encodesJSON: """
{
  "context" : "preMeal"
}
"""
        )
    }

    func testCodablePreset() throws {
        let preset = TemporaryPreset(id: "238E41EA-9576-4981-A1A4-51E10228584F",
                                                     symbol: "🚀",
                                                     name: "Rocket",
                                                     settings: TemporaryPresetSettings(unit: .milligramsPerDeciliter,
                                                                                                 targetRange: DoubleRange(minValue: 90, maxValue: 100)),
                                                     duration: .indefinite)
        try assertTemporaryScheduleOverrideContextCodable(.preset(preset), encodesJSON: """
{
  "context" : {
    "preset" : {
      "preset" : {
        "duration" : "indefinite",
        "id" : "238E41EA-9576-4981-A1A4-51E10228584F",
        "name" : "Rocket",
        "repeatOptions" : 0,
        "settings" : {
          "targetRangeInMgdl" : {
            "maxValue" : 100,
            "minValue" : 90
          }
        },
        "symbol" : {
          "symbolType" : "emoji",
          "tint" : null,
          "value" : "🚀"
        }
      }
    }
  }
}
"""
        )
    }

    func testCodableCustom() throws {
        try assertTemporaryScheduleOverrideContextCodable(.custom, encodesJSON: """
{
  "context" : "custom"
}
"""
        )
    }

    private func assertTemporaryScheduleOverrideContextCodable(_ original: TemporaryScheduleOverride.Context, encodesJSON string: String) throws {
        let data = try encoder.encode(TestContainer(context: original))
        XCTAssertEqual(String(data: data, encoding: .utf8), string)
        let decoded = try decoder.decode(TestContainer.self, from: data)
        XCTAssertEqual(decoded.context, original)
    }

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private let decoder = JSONDecoder()

    private struct TestContainer: Codable, Equatable {
        let context: TemporaryScheduleOverride.Context
    }
}

class TemporaryScheduleOverrideEnactTriggerCodableTests: XCTestCase {
    func testCodableLocal() throws {
        try assertTemporaryScheduleOverrideEnactTriggerCodable(.local, encodesJSON: """
{
  "enactTrigger" : "local"
}
"""
        )
    }

    func testCodableRemote() throws {
        try assertTemporaryScheduleOverrideEnactTriggerCodable(.remote("address"), encodesJSON: """
{
  "enactTrigger" : {
    "remote" : {
      "address" : "address"
    }
  }
}
"""
        )
    }

    private func assertTemporaryScheduleOverrideEnactTriggerCodable(_ original: TemporaryScheduleOverride.EnactTrigger, encodesJSON string: String) throws {
        let data = try encoder.encode(TestContainer(enactTrigger: original))
        XCTAssertEqual(String(data: data, encoding: .utf8), string)
        let decoded = try decoder.decode(TestContainer.self, from: data)
        XCTAssertEqual(decoded.enactTrigger, original)
    }

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private let decoder = JSONDecoder()

    private struct TestContainer: Codable, Equatable {
        let enactTrigger: TemporaryScheduleOverride.EnactTrigger
    }
}

class TemporaryScheduleOverrideDurationCodableTests: XCTestCase {
    func testCodableFinite() throws {
        try assertTemporaryScheduleOverrideDurationCodable(.finite(.hours(2.5)), encodesJSON: """
{
  "duration" : {
    "finite" : {
      "duration" : 9000
    }
  }
}
"""
        )
    }

    func testCodableIndefinite() throws {
        try assertTemporaryScheduleOverrideDurationCodable(.indefinite, encodesJSON: """
{
  "duration" : "indefinite"
}
"""
        )
    }

    private func assertTemporaryScheduleOverrideDurationCodable(_ original: TemporaryScheduleOverride.Duration, encodesJSON string: String) throws {
        let data = try encoder.encode(TestContainer(duration: original))
        XCTAssertEqual(String(data: data, encoding: .utf8), string)
        let decoded = try decoder.decode(TestContainer.self, from: data)
        XCTAssertEqual(decoded.duration, original)
    }

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private let decoder = JSONDecoder()

    private struct TestContainer: Codable, Equatable {
        let duration: TemporaryScheduleOverride.Duration
    }
}

private extension TemporaryScheduleOverride.Duration {
    static func += (lhs: inout TemporaryScheduleOverride.Duration, rhs: TimeInterval) {
        switch lhs {
        case .finite(let interval):
            lhs = .finite(interval + rhs)
        case .indefinite:
            return
        }
    }
}

class TemporaryOverrideEndCodableTests: XCTestCase {
    var dateFormatter = ISO8601DateFormatter.fixtureFormatter()
    
    private func date(at time: String) -> Date {
        return dateFormatter.date(from: "2019-01-01T\(time):00")!
    }
    
    func testCodableOverrideEarlyEnd() throws {
        let end = End.early(date(at: "02:00"))
        try assertEndCodable(end, encodesJSON: """
{
  "end" : {
    "date" : 567975600,
    "type" : "early"
  }
}
"""
        )
    }
    
    func testCodableOverrideNaturalEnd() throws {
        let end = End.natural
        try assertEndCodable(end, encodesJSON: """
{
  "end" : {
    "type" : "natural"
  }
}
"""
        )
    }
    
    func testCodableOverrideDeleted() throws {
        let end = End.deleted
        try assertEndCodable(end, encodesJSON: """
{
  "end" : {
    "type" : "deleted"
  }
}
"""
        )
    }
    
    private func assertEndCodable(_ original: End, encodesJSON string: String) throws {
        let data = try encoder.encode(TestContainer(end: original))
        XCTAssertEqual(String(data: data, encoding: .utf8), string)
        let decoded = try decoder.decode(TestContainer.self, from: data)
        XCTAssertEqual(decoded.end, original)
    }

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private let decoder = JSONDecoder()

    private struct TestContainer: Codable, Equatable {
        let end: End
    }
}

class TemporaryScheduleOverrideCreatePresetTests: XCTestCase {
    private let targetRange = LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 80)...LoopQuantity(unit: .milligramsPerDeciliter, doubleValue: 90)

    private func makeOverride(context: TemporaryScheduleOverride.Context, targetRange: ClosedRange<LoopQuantity>?, insulinNeedsScaleFactor: Double? = nil) -> TemporaryScheduleOverride {
        TemporaryScheduleOverride(
            context: context,
            settings: TemporaryPresetSettings(targetRange: targetRange, insulinNeedsScaleFactor: insulinNeedsScaleFactor),
            startDate: Date(),
            duration: .finite(.hours(1)),
            enactTrigger: .local,
            syncIdentifier: UUID()
        )
    }

    func testPreMealOverrideCreatesPreMealPreset() {
        let preset = makeOverride(context: .preMeal, targetRange: targetRange).createPreset()

        XCTAssertEqual(preset, .preMeal(range: targetRange))
    }

    func testPreMealOverrideWithoutTargetRangeKeepsPreMealIdentity() {
        let preset = makeOverride(context: .preMeal, targetRange: nil, insulinNeedsScaleFactor: 0.8).createPreset()

        XCTAssertEqual(preset.id, "preMeal")
        XCTAssertEqual(preset.name, SelectablePreset.preMealName)
        XCTAssertEqual(preset.icon, SelectablePreset.preMealSymbol)
        XCTAssertNil(preset.correctionRange)
        XCTAssertEqual(preset.insulinNeedsScaleFactor, 0.8, accuracy: 1e-9)
    }

    func testSavedPresetOverrideUsesPresetRecordedAtActivation() {
        let recordedPreset = TemporaryPreset(
            id: "saved-preset",
            symbol: .emoji("🏃"),
            name: "Old Name",
            settings: TemporaryPresetSettings(targetRange: targetRange),
            duration: .finite(.hours(1))
        )

        let preset = makeOverride(context: .preset(recordedPreset), targetRange: targetRange).createPreset()

        XCTAssertEqual(preset, .custom(recordedPreset))
        XCTAssertEqual(preset.name, "Old Name")
    }

    func testSingleUseOverrideCreatesSingleUsePreset() {
        let override = makeOverride(context: .custom, targetRange: targetRange)

        let preset = override.createPreset()

        XCTAssertEqual(preset.id, override.syncIdentifier.uuidString)
        XCTAssertEqual(preset.name, SelectablePreset.singleUsePresetName)
        XCTAssertNil(preset.icon)
        XCTAssertEqual(preset.correctionRange, targetRange)
    }
}

extension LoopQuantity {
    static func glucose(value: Double) -> LoopQuantity {
        return .init(unit: .milligramsPerDeciliter, doubleValue: value)
    }

    static func carbs(value: Double) -> LoopQuantity {
        return .init(unit: .gram, doubleValue: value)
    }

}

