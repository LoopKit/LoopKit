//
//  ReservoirAccountingTests.swift
//  LoopKitTests
//

import XCTest
@testable import LoopKit

final class ReservoirAccountingTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func at(_ minutes: Double) -> Date {
        start.addingTimeInterval(.minutes(minutes))
    }

    /// 1 U/h for the first hour, then 2 U/h
    private var basalHistory: [AbsoluteScheduleValue<Double>] {
        [
            AbsoluteScheduleValue(startDate: at(-60), endDate: at(60), value: 1),
            AbsoluteScheduleValue(startDate: at(60), endDate: at(240), value: 2),
        ]
    }

    private func units(_ doses: [DoseEntry], from: Double, to: Double) -> Double {
        doses.unitsDelivered(from: at(from), to: at(to), basalHistory: basalHistory)
    }

    func testScheduledBasalOnly() {
        XCTAssertEqual(units([], from: 0, to: 30), 0.5, accuracy: 0.0001)
        XCTAssertEqual(units([], from: 30, to: 90), 0.5 + 1, accuracy: 0.0001)
    }

    func testBolusInsideAndAcrossTheSpan() {
        let inside = DoseEntry(type: .bolus, startDate: at(5), endDate: at(7), value: 2, unit: .units, deliveredUnits: 2)
        XCTAssertEqual(units([inside], from: 0, to: 30), 0.5 + 2, accuracy: 0.0001)

        // Half of a four-minute bolus falls after the span
        let across = DoseEntry(type: .bolus, startDate: at(28), endDate: at(32), value: 2, unit: .units, deliveredUnits: 2)
        XCTAssertEqual(units([across], from: 0, to: 30), 0.5 + 1, accuracy: 0.0001)
    }

    func testTempBasalReplacesScheduledBasal() {
        let temp = DoseEntry(type: .tempBasal, startDate: at(10), endDate: at(40), value: 3, unit: .unitsPerHour)
        // 10 min scheduled, 20 min at 3 U/h
        XCTAssertEqual(units([temp], from: 0, to: 30), 10.0 / 60 + 1, accuracy: 0.0001)
        // The temp basal started before the span, and scheduled basal follows it
        XCTAssertEqual(units([temp], from: 20, to: 60), 1 + 20.0 / 60, accuracy: 0.0001)
    }

    func testSuspendDeliversNothing() {
        let suspend = DoseEntry(type: .suspend, startDate: at(10), endDate: at(20), value: 0, unit: .units)
        XCTAssertEqual(units([suspend], from: 0, to: 30), 20.0 / 60, accuracy: 0.0001)
    }

    func testUnfinishedSuspendRunsToTheEnd() {
        let suspend = DoseEntry(type: .suspend, startDate: at(10), endDate: at(10), value: 0, unit: .units, isMutable: true)
        XCTAssertEqual(units([suspend], from: 0, to: 30), 10.0 / 60, accuracy: 0.0001)
        XCTAssertEqual(units([suspend], from: 20, to: 30), 0, accuracy: 0.0001)
    }

    func testTempBasalContinuesAfterSuspend() {
        let doses = [
            DoseEntry(type: .tempBasal, startDate: at(0), endDate: at(30), value: 3, unit: .unitsPerHour),
            DoseEntry(suspendDate: at(10)),
            DoseEntry(resumeDate: at(20)),
        ].reconciled()
        // 10 min at 3 U/h on each side of the suspend, then 10 min scheduled
        XCTAssertEqual(units(doses, from: 0, to: 40), 0.5 + 0.5 + 10.0 / 60, accuracy: 0.0001)
    }

    func testDosesOutsideTheSpanAreIgnored() {
        let doses = [
            DoseEntry(type: .tempBasal, startDate: at(-40), endDate: at(-10), value: 5, unit: .unitsPerHour),
            DoseEntry(type: .bolus, startDate: at(-5), endDate: at(-3), value: 2, unit: .units),
            DoseEntry(type: .bolus, startDate: at(31), endDate: at(33), value: 2, unit: .units),
            DoseEntry(type: .tempBasal, startDate: at(30), endDate: at(60), value: 5, unit: .unitsPerHour),
        ]
        XCTAssertEqual(units(doses, from: 0, to: 30), 0.5, accuracy: 0.0001)
    }
}
