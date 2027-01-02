//
//  PumpReportJournalTests.swift
//  LoopKitTests
//

import XCTest
@testable import LoopKit

final class PumpReportJournalTests: XCTestCase {
    private var directory: URL!
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func eventsReport(at date: Date) -> PumpReport {
        let bolus = DoseEntry(type: .bolus, startDate: date, endDate: date.addingTimeInterval(.minutes(1)), value: 1.5, unit: .units, deliveredUnits: 1.5, insulinType: .novolog, automatic: true, isMutable: true)
        let events = [
            NewPumpEvent(date: date, dose: bolus, raw: Data([0x01, 0xAB]), title: "Bolus"),
            NewPumpEvent(date: date, dose: nil, raw: Data([0x02]), title: "Pod change", type: .replaceComponent(componentType: .pump)),
            NewPumpEvent(date: date, dose: nil, raw: Data([0x03]), title: "Alarm", type: .alarm, alarmType: .occlusion),
        ]
        return PumpReport(receivedAt: date, content: .pumpEvents(events, lastReconciliation: date.addingTimeInterval(-30), replacePendingEvents: false))
    }

    func testReportsComeBackAsWritten() {
        let journal = PumpReportJournal(directory: directory)
        let reports = [
            eventsReport(at: start),
            PumpReport(receivedAt: start.addingTimeInterval(60), content: .reservoir(units: 112.35, date: start.addingTimeInterval(55))),
            PumpReport(receivedAt: start.addingTimeInterval(120), content: .pumpEvents([], lastReconciliation: nil, replacePendingEvents: true)),
        ]
        reports.forEach(journal.append)

        XCTAssertEqual(journal.reports(since: start), reports)
        XCTAssertEqual(journal.reports(since: start.addingTimeInterval(90)), [reports[2]])
        XCTAssertEqual(journal.lines(since: start).count, 3)
    }

    func testANewJournalReadsWhatAnEarlierOneWrote() {
        let first = PumpReportJournal(directory: directory)
        first.append(eventsReport(at: start))
        XCTAssertEqual(first.reports(since: start).count, 1)

        let second = PumpReportJournal(directory: directory)
        second.append(eventsReport(at: start.addingTimeInterval(60)))
        XCTAssertEqual(second.reports(since: start).count, 2)
    }

    func testOldDaysAreDeleted() {
        let journal = PumpReportJournal(directory: directory, retention: .hours(48))
        journal.append(eventsReport(at: start))
        journal.append(eventsReport(at: start.addingTimeInterval(.hours(24))))
        XCTAssertEqual(journal.reports(since: .distantPast).count, 2)

        journal.append(eventsReport(at: start.addingTimeInterval(.hours(24 * 4))))
        XCTAssertEqual(journal.reports(since: .distantPast).map(\.receivedAt), [start.addingTimeInterval(.hours(24 * 4))])
    }

    func testAnUnreadableLineIsSkipped() throws {
        let journal = PumpReportJournal(directory: directory)
        journal.append(eventsReport(at: start))
        XCTAssertEqual(journal.lines(since: start).count, 1)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"receivedAt\": \n".utf8))
        try handle.close()
        journal.append(eventsReport(at: start.addingTimeInterval(60)))

        XCTAssertEqual(journal.reports(since: start).count, 2)
    }
}
