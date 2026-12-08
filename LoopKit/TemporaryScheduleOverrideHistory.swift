//
//  TemporaryScheduleOverrideHistory.swift
//  LoopKit
//
//  Created by Michael Pangburn on 3/25/19.
//  Copyright © 2019 LoopKit Authors. All rights reserved.
//

import Foundation
import SwiftData
import os.log

public enum End: Equatable, Hashable, Codable, Sendable {
    case natural
    case early(Date)
    case deleted // Ended before started
    
    private enum EndType: String, Decodable {
        case natural, early, deleted
    }
    
    private enum CodingKeys: String, CodingKey {
        case type
        case date
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let endType = try container.decode(EndType.self, forKey: .type)
        
        switch endType {
        case .natural:
            self = .natural
        case .early:
            let date = try container.decode(Date.self, forKey: .date)
            self = .early(date)
        case .deleted:
            self = .deleted
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .natural:
            try container.encode(EndType.natural.rawValue, forKey: .type)
        case .early(let date):
            try container.encode(EndType.early.rawValue, forKey: .type)
            try container.encode(date, forKey: .date)
        case .deleted:
            try container.encode(EndType.deleted.rawValue, forKey: .type)
        }
    }
}

public struct OverrideEvent: Equatable, Codable, Hashable {

    public var override: TemporaryScheduleOverride
    var modificationCounter: Int64

    init(override: TemporaryScheduleOverride, modificationCounter: Int64) {
        self.override = override
        self.modificationCounter = modificationCounter
    }
}


public protocol TemporaryScheduleOverrideHistoryDelegate: AnyObject {
    func temporaryScheduleOverrideHistoryDidUpdate(_ history: TemporaryScheduleOverrideHistory)
}


@Model
public final class TemporaryScheduleOverrideHistory {
    
    public static var relevantTimeWindow: TimeInterval = 1

    public struct QueryAnchor: RawRepresentable {
        public typealias RawValue = [String: Any]

        internal var modificationCounter: Int64

        public init() {
            self.modificationCounter = 0
        }

        public init?(rawValue: RawValue) {
            guard let modificationCounter = rawValue["modificationCounter"] as? Int64 else {
                return nil
            }
            self.modificationCounter = modificationCounter
        }

        public var rawValue: RawValue {
            var rawValue: RawValue = [:]
            rawValue["modificationCounter"] = modificationCounter
            return rawValue
        }
    }

    public var recentEvents: [OverrideEvent] = []
    
    /// Tracks a sequence of override events that failed validation checks.
    /// Stored to enable retrieval via issue report after a deliberate crash.
    private var taintedEventLog: [OverrideEvent] = []
    
    private var modificationCounter: Int64 = 0

    @Transient public weak var delegate: TemporaryScheduleOverrideHistoryDelegate?

    public init() {}

    // SwiftData models don't run property observers, so this can't be a didSet on recentEvents.
    private func eventsDidChange() {
        modificationCounter += 1

        if let lastTaintedEvent = taintedEventLog.last,
            Date().timeIntervalSince(lastTaintedEvent.override.startDate) > .hours(48)
        {
            taintedEventLog.removeAll()
        }
    }

    public func recordOverride(_ override: TemporaryScheduleOverride?, at enableDate: Date = Date()) {
        guard override != lastUndeletedEvent?.override else {
            return
        }
        
        if let override = override {
            record(override, at: enableDate)
        } else {
            cancelActiveOverride(at: enableDate)
        }
        delegate?.temporaryScheduleOverrideHistoryDidUpdate(self)
        try? modelContext?.save()
    }

    public func activeOverride(at date: Date) -> TemporaryScheduleOverride? {
        let active = recentEvents.filter({$0.override.actualEnd != .deleted}).first { event in
            event.override.isActive(at: date)
        }
        return active?.override
    }

    private var lastUndeletedEvent: OverrideEvent? {
        return recentEvents.reversed().first { $0.override.actualEnd != .deleted }
    }

    private func deleteEventsStartingOnOrAfter(_ date: Date) {
        recentEvents.mutateEach { (event) in
            if event.override.startDate >= date {
                event.override.actualEnd = .deleted
                event.modificationCounter = modificationCounter
            }
        }
        eventsDidChange()
        try? modelContext?.save()
    }
    
    // Deletes overrides that start after the passed in override.
    private func record(_ override: TemporaryScheduleOverride, at enableDate: Date) {
        
        // Check for modification of existing entry
        var index = recentEvents.endIndex
        while index != recentEvents.startIndex {
            recentEvents.formIndex(before: &index)
            if recentEvents[index].override.syncIdentifier == override.syncIdentifier {
                recentEvents[index].override = override
                recentEvents[index].modificationCounter = modificationCounter
                eventsDidChange()
                return
            }
        }
        
        deleteEventsStartingOnOrAfter(override.startDate)
        
        let overrideEnd = min(override.startDate.nearestPrevious, enableDate)
        
        cancelActiveOverride(at: overrideEnd)

        let enabledEvent = OverrideEvent(override: override, modificationCounter: modificationCounter)
        recentEvents.append(enabledEvent)
        eventsDidChange()
        try? modelContext?.save()
    }

    private func cancelActiveOverride(at date: Date) {
        var index = recentEvents.endIndex
        while index != recentEvents.startIndex {
            recentEvents.formIndex(before: &index)
            
            if recentEvents[index].override.actualEnd != .deleted {
                if recentEvents[index].override.actualEndDate > date {
                    if recentEvents[index].override.startDate > date {
                        recentEvents[index].override.actualEnd = .deleted
                    } else {
                        recentEvents[index].override.actualEnd = .early(date)
                    }
                    recentEvents[index].modificationCounter = modificationCounter
                    eventsDidChange()
                }
                break
            }
        }
        
        try? modelContext?.save()
    }

    public func resolvingRecentBasalSchedule(_ base: BasalRateSchedule, relativeTo referenceDate: Date = Date()) -> BasalRateSchedule {
        filterRecentEvents(relativeTo: referenceDate)
        return overridesReflectingEnabledDuration(relativeTo: referenceDate).reduce(base) { base, override in
            base.applyingBasalRateMultiplier(from: override, relativeTo: referenceDate)
        }
    }

    public func resolvingRecentInsulinSensitivitySchedule(_ base: InsulinSensitivitySchedule, relativeTo referenceDate: Date = Date()) -> InsulinSensitivitySchedule {
        filterRecentEvents(relativeTo: referenceDate)
        return overridesReflectingEnabledDuration(relativeTo: referenceDate).reduce(base) { base, override in
            base.applyingSensitivityMultiplier(from: override, relativeTo: referenceDate)
        }
    }

    public func resolvingRecentCarbRatioSchedule(_ base: CarbRatioSchedule, relativeTo referenceDate: Date = Date()) -> CarbRatioSchedule {
        filterRecentEvents(relativeTo: referenceDate)
        return overridesReflectingEnabledDuration(relativeTo: referenceDate).reduce(base) { base, override in
            base.applyingCarbRatioMultiplier(from: override, relativeTo: referenceDate)
        }
    }
    
    public func getEvents(relativeTo referenceDate: Date = Date()) -> [TemporaryScheduleOverride] {
        filterRecentEvents(relativeTo: referenceDate)
        return recentEvents.map { $0.override }
    }

    public func getOverrideHistory(startDate: Date, endDate: Date) -> [TemporaryScheduleOverride] {
        return recentEvents.compactMap { (event) -> TemporaryScheduleOverride? in
            guard 
                event.override.startDate < endDate,
                event.override.actualEndDate > startDate
            else {
                return nil
            }
            return event.override
        }
    }

    private func relevantPeriod(relativeTo referenceDate: Date) -> DateInterval {
        return DateInterval(
            start: referenceDate.addingTimeInterval(-Self.relevantTimeWindow),
            end: referenceDate.addingTimeInterval(Self.relevantTimeWindow)
        )
    }

    private func filterRecentEvents(relativeTo referenceDate: Date) {
        let period = relevantPeriod(relativeTo: referenceDate)
        var recentEvents = self.recentEvents
        recentEvents.removeAll(where: { event in
            event.override.actualEndDate < period.start || event.override.startDate > period.end
        })

        if recentEvents != self.recentEvents {
            self.recentEvents = recentEvents
            eventsDidChange()
        }
    }

    private func overridesReflectingEnabledDuration(relativeTo referenceDate: Date) -> [TemporaryScheduleOverride] {
        var overrides = recentEvents.filter({$0.override.actualEnd != .deleted}).map { event -> TemporaryScheduleOverride in
            var override = event.override
            if case .early(let endDate) = event.override.actualEnd {
                override.scheduledEndDate = endDate
            }
            return override
        }
        let period = relevantPeriod(relativeTo: referenceDate)
        overrides.mutateEach { override in
            // Save the actual (computed) end date prior to modifying the start date, which shifts the whole interval
            let end = override.scheduledEndDate
            override.startDate = max(override.startDate, period.start)
            override.scheduledEndDate = min(end, period.end)
        }
        validateOverridesReflectingEnabledDuration(overrides)
        return overrides
    }

    private func validateOverridesReflectingEnabledDuration(_ overrides: [TemporaryScheduleOverride]) {
        let overlappingOverridePairIndices: [(Int, Int)] =
            Array(overrides.enumerated())
                .allPairs()
                .compactMap {
                    let ((index1, override1), (index2, override2)) = ($0, $1)
                    if override1.activeInterval.intersects(override2.activeInterval) {
                        return (index1, index2)
                    } else {
                        return nil
                    }
                }

        let invalidOverrideIndices = overlappingOverridePairIndices.flatMap { [$0, $1] }
        guard invalidOverrideIndices.isEmpty else {
            // Save the invalid event history for debugging.
            taintedEventLog = recentEvents

            // Wipe only conflicting overrides to retain as much history as possible.
            recentEvents.removeAll(at: invalidOverrideIndices)
            eventsDidChange()

            // Store the history without the conflicting overrides
            delegate?.temporaryScheduleOverrideHistoryDidUpdate(self)

            // Crash deliberately to notify something has gone wrong.
            preconditionFailure("No overrides should overlap.")
        }
    }

    // Used in tests
    func wipeHistory() {
        recentEvents.removeAll()
        modificationCounter = 0
        try? modelContext?.save()
    }
    
    public func queryByAnchor(_ anchor: QueryAnchor?) -> (resultOverrides: [TemporaryScheduleOverride], deletedOverrides: [TemporaryScheduleOverride], newAnchor: QueryAnchor)  {
        var resultOverrides = [TemporaryScheduleOverride]()
        var deletedOverrides = [TemporaryScheduleOverride]()
        for event in recentEvents {
            if anchor == nil || event.modificationCounter >= anchor!.modificationCounter {
                var override = event.override
                if case .early(let endDate) = event.override.actualEnd {
                    override.scheduledEndDate = endDate
                }
                if event.override.actualEnd == .deleted {
                    deletedOverrides.append(override)
                } else {
                    resultOverrides.append(override)
                }
            }
        }
        var newAnchor = QueryAnchor()
        newAnchor.modificationCounter = modificationCounter
        return (resultOverrides: resultOverrides, deletedOverrides: deletedOverrides, newAnchor: newAnchor)
    }
}


extension TemporaryScheduleOverrideHistory: CustomDebugStringConvertible {
    public var debugDescription: String {
        return "TemporaryScheduleOverrideHistory(recentEvents: \(recentEvents), taintedEventLog: \(taintedEventLog))"
    }
}


extension TemporaryScheduleOverrideHistory: CriticalEventLog {
    public var exportName: String { "Overrides.json" }

    public func exportProgressTotalUnitCount(startDate: Date, endDate: Date? = nil) -> Result<Int64, Error> {
        return .success(Int64(exportOverrides(startDate: startDate, endDate: endDate).count))
    }

    public func export(startDate: Date, endDate: Date, to stream: DataOutputStream, progress: Progress) -> Error? {
        guard !progress.isCancelled else {
            return CriticalEventLogError.cancelled
        }

        let overrides = exportOverrides(startDate: startDate, endDate: endDate)
        let encoder = JSONStreamEncoder(stream: stream)
        var error: Error?
        do {
            try encoder.encode(overrides)
            progress.completedUnitCount += Int64(overrides.count)
        } catch let encodeError {
            error = encodeError
        }

        if let closeError = encoder.close(), error == nil {
            error = closeError
        }

        return error
    }

    // Exports run on background queues, but the history is read and written on the main thread
    private func exportOverrides(startDate: Date, endDate: Date?) -> [TemporaryScheduleOverride] {
        let read = {
            self.recentEvents
                .map(\.override)
                .filter { override in override.startDate >= startDate && endDate.map { override.startDate < $0 } ?? true }
                .sorted { $0.startDate < $1.startDate }
        }
        return Thread.isMainThread ? read() : DispatchQueue.main.sync(execute: read)
    }
}

private extension Date {
    var nearestPrevious: Date {
        return Date(timeIntervalSince1970: timeIntervalSince1970.nextDown)
    }
}

@MainActor
public class TemporaryScheduleOverrideHistoryContainer {
    public static let shared = TemporaryScheduleOverrideHistoryContainer()
    public let context: ModelContext

    private static let log = OSLog(subsystem: "com.loopkit.LoopKit", category: "TemporaryScheduleOverrideHistoryContainer")

    private init() {
        let schema = Schema([TemporaryScheduleOverrideHistory.self])
        do {
            let container = try ModelContainer(for: schema)
            context = ModelContext(container)
        } catch {
            // The override history is rebuilt from settings, so it is not worth
            // crashing the app (a loop, since launch retries) when the on-disk
            // store cannot be opened. Fall back to an in-memory store so the
            // app can start; the persisted history is abandoned.
            os_log("Unable to open override history store, falling back to in-memory: %{public}@", log: Self.log, type: .error, String(describing: error))
            let container = try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            context = ModelContext(container)
        }
    }

    public func fetch(descriptor: FetchDescriptor<TemporaryScheduleOverrideHistory>? = nil) -> TemporaryScheduleOverrideHistory {
        // Breadcrumb: this fetch materializes the persisted override events
        // (decoding each event's context/preset/symbol). A launch crash here
        // leaves this as the last line before the trap in a sysdiagnose, which
        // is how we can locate it in reports from users who can reproduce it.
        os_log("Loading override history…", log: Self.log, type: .default)
        do {
            let fetched = try context.fetch(descriptor ?? FetchDescriptor<TemporaryScheduleOverrideHistory>())
            // There should only ever be one, but a duplicate must not crash the
            // app at launch: use the first and move on.
            if fetched.count > 1 {
                os_log("Found %d override history records; expected 1. Using the first.", log: Self.log, type: .error, fetched.count)
            }
            if let persisted = fetched.first {
                logSummary(of: persisted)
                return persisted
            }
            os_log("No persisted override history; starting empty.", log: Self.log, type: .default)
        } catch {
            // A fetch/decode failure here would otherwise take down the app at
            // launch. Log and start from an empty history instead.
            os_log("Unable to fetch override history, starting empty: %{public}@", log: Self.log, type: .error, String(describing: error))
        }

        let history = TemporaryScheduleOverrideHistory()
        context.insert(history)
        return history
    }

    /// Logs a compact, structural summary of the loaded events so reports from
    /// users who hit odd override/preset data (crash or not) show what was
    /// stored, without dumping user content.
    private func logSummary(of history: TemporaryScheduleOverrideHistory) {
        let events = history.recentEvents
        os_log("Loaded override history: %d event(s)", log: Self.log, type: .default, events.count)
        for event in events {
            let o = event.override
            let contextKind: String
            switch o.context {
            case .preMeal: contextKind = "preMeal"
            case .preset: contextKind = "preset"
            case .activity: contextKind = "activity"
            case .custom: contextKind = "custom"
            }
            os_log("  override context=%{public}@ duration=%{public}@ start=%{public}@ actualEnd=%{public}@ sync=%{public}@",
                   log: Self.log, type: .default,
                   contextKind,
                   String(describing: o.duration),
                   String(describing: o.startDate),
                   String(describing: o.actualEnd),
                   o.syncIdentifier.uuidString)
        }
    }
}
