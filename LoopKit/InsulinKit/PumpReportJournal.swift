//
//  PumpReportJournal.swift
//  LoopKit
//

import Foundation
import os.log

/// Something a pump manager reported to the dose store, as it was received.
public struct PumpReport: Codable, Equatable {
    public enum Content: Equatable {
        case pumpEvents([NewPumpEvent], lastReconciliation: Date?, replacePendingEvents: Bool)
        case reservoir(units: Double, date: Date)
    }

    public let receivedAt: Date
    public let content: Content

    public init(receivedAt: Date, content: Content) {
        self.receivedAt = receivedAt
        self.content = content
    }

    private enum CodingKeys: String, CodingKey {
        case receivedAt
        case events
        case lastReconciliation
        case replacePendingEvents
        case reservoirUnits
        case reservoirDate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        receivedAt = try container.decode(Date.self, forKey: .receivedAt)
        if let events = try container.decodeIfPresent([NewPumpEvent].self, forKey: .events) {
            content = .pumpEvents(
                events,
                lastReconciliation: try container.decodeIfPresent(Date.self, forKey: .lastReconciliation),
                replacePendingEvents: try container.decode(Bool.self, forKey: .replacePendingEvents)
            )
        } else {
            content = .reservoir(
                units: try container.decode(Double.self, forKey: .reservoirUnits),
                date: try container.decode(Date.self, forKey: .reservoirDate)
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(receivedAt, forKey: .receivedAt)
        switch content {
        case .pumpEvents(let events, let lastReconciliation, let replacePendingEvents):
            try container.encode(events, forKey: .events)
            try container.encodeIfPresent(lastReconciliation, forKey: .lastReconciliation)
            try container.encode(replacePendingEvents, forKey: .replacePendingEvents)
        case .reservoir(let units, let date):
            try container.encode(units, forKey: .reservoirUnits)
            try container.encode(date, forKey: .reservoirDate)
        }
    }
}

extension NewPumpEvent: Codable {
    private enum CodingKeys: String, CodingKey {
        case date
        case dose
        case raw
        case type
        case title
        case alarmType
        case componentReplacement
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawString = try container.decode(String.self, forKey: .raw)
        guard let raw = Data(hexadecimalString: rawString) else {
            throw DecodingError.dataCorruptedError(forKey: .raw, in: container, debugDescription: "raw is not hexadecimal")
        }
        self.init(
            date: try container.decode(Date.self, forKey: .date),
            dose: try container.decodeIfPresent(DoseEntry.self, forKey: .dose),
            raw: raw,
            title: try container.decode(String.self, forKey: .title),
            type: try container.decodeIfPresent(String.self, forKey: .type).flatMap { PumpEventType(rawValue: $0) },
            alarmType: try container.decodeIfPresent(PumpAlarmType.self, forKey: .alarmType),
            componentReplacement: try container.decodeIfPresent(ComponentReplacement.self, forKey: .componentReplacement)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(date, forKey: .date)
        try container.encodeIfPresent(dose, forKey: .dose)
        try container.encode(raw.hexadecimalString, forKey: .raw)
        try container.encodeIfPresent(type?.rawValue, forKey: .type)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(alarmType, forKey: .alarmType)
        try container.encodeIfPresent(componentReplacement, forKey: .componentReplacement)
    }
}

/// Keeps every pump report for a number of days, one JSON object per line in one file per day.
///
/// Nothing reads it for dosing. It is there so that a real sequence of reports can be attached to an issue
/// report and replayed in a test.
public final class PumpReportJournal {
    private let directory: URL
    private let retention: TimeInterval
    private let queue = DispatchQueue(label: "com.loopkit.PumpReportJournal", qos: .utility)
    private let log = OSLog(category: "PumpReportJournal")
    private var lastPurgedDay: String?

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(dateFormatter.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            guard let date = dateFormatter.date(from: string) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(string)"))
            }
            return date
        }
        return decoder
    }()

    private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// - Parameters:
    ///   - directory: Where the files are kept. Created if needed.
    ///   - retention: Files for days that ended longer ago than this are deleted.
    public init(directory: URL, retention: TimeInterval = 7 * 24 * 60 * 60) {
        self.directory = directory
        self.retention = retention
    }

    public func append(_ report: PumpReport) {
        queue.async {
            do {
                var line = try Self.encoder.encode(report)
                line.append(0x0A)

                let day = Self.dayFormatter.string(from: report.receivedAt)
                if day != self.lastPurgedDay {
                    try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                    self.purge(before: report.receivedAt.addingTimeInterval(-self.retention))
                    self.lastPurgedDay = day
                }

                let file = self.file(forDay: day)
                if let handle = try? FileHandle(forWritingTo: file) {
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: line)
                } else {
                    // Loop writes while the phone is locked
                    try line.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
                }
            } catch {
                self.log.error("Could not append pump report: %{public}@", String(describing: error))
            }
        }
    }

    /// Reports received at or after the given date, oldest first. Lines that can't be read are skipped.
    public func reports(since start: Date) -> [PumpReport] {
        lines(since: start).compactMap { try? Self.decoder.decode(PumpReport.self, from: Data($0.utf8)) }
            .filter { $0.receivedAt >= start }
    }

    /// The stored lines from the day files covering the given date onward, oldest first.
    public func lines(since start: Date) -> [String] {
        queue.sync {
            let firstDay = Self.dayFormatter.string(from: start)
            return dayFiles().filter { $0.day >= firstDay }.flatMap { dayFile -> [String] in
                guard let contents = try? String(contentsOf: dayFile.url, encoding: .utf8) else {
                    return []
                }
                return contents.split(separator: "\n").map(String.init)
            }
        }
    }

    private func file(forDay day: String) -> URL {
        directory.appendingPathComponent(day).appendingPathExtension("jsonl")
    }

    private func dayFiles() -> [(day: String, url: URL)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "jsonl" }
            .map { (day: $0.deletingPathExtension().lastPathComponent, url: $0) }
            .sorted { $0.day < $1.day }
    }

    private func purge(before date: Date) {
        let firstDayToKeep = Self.dayFormatter.string(from: date)
        for dayFile in dayFiles() where dayFile.day < firstDayToKeep {
            try? FileManager.default.removeItem(at: dayFile.url)
        }
    }
}
