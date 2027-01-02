//
//  ReservoirAccounting.swift
//  LoopKit
//

import Foundation

/// Two consecutive reservoir readings, compared with what the recorded doses say was delivered between them.
public struct ReservoirAccountingInterval: Equatable {
    public let startDate: Date
    public let endDate: Date
    public let startVolume: Double
    public let endVolume: Double
    /// Units delivered between the readings according to pump events and the basal schedule
    public let expectedUnits: Double
    /// Units delivered between the readings according to the saved doses that dosing reads, with nothing added
    /// for time they leave uncovered. Nil for readings after the last reconciliation, which aren't saved yet.
    public let savedUnits: Double?

    /// The drop in the reservoir
    public var measuredUnits: Double {
        startVolume - endVolume
    }

    /// Positive when the reservoir dropped by more than the doses account for
    public var difference: Double {
        measuredUnits - expectedUnits
    }
}

extension Collection where Element == DoseEntry {
    /// Units delivered in a span of time, including scheduled basal wherever no temp basal, basal or suspend covers it.
    ///
    /// - Parameters:
    ///   - start: The start of the span
    ///   - end: The end of the span
    ///   - basalHistory: Scheduled basal rates in U/h, chronological. The first should start at or before `start`.
    /// - Returns: The units delivered. Doses are expected to be reconciled and chronological.
    func unitsDelivered(from start: Date, to end: Date, basalHistory: [AbsoluteScheduleValue<Double>]) -> Double {
        var units: Double = 0
        var basalCoveredUntil = start

        func addScheduledBasal(until date: Date) {
            guard date > basalCoveredUntil else {
                return
            }
            for scheduled in basalHistory {
                let overlap = Swift.min(scheduled.endDate, date).timeIntervalSince(Swift.max(scheduled.startDate, basalCoveredUntil))
                if overlap > 0 {
                    units += scheduled.value * overlap.hours
                }
            }
            basalCoveredUntil = date
        }

        for dose in self {
            var dose = dose
            // reconciled() leaves a suspend with no resume yet at zero length
            if dose.type == .suspend && dose.endDate <= dose.startDate {
                dose.endDate = .distantFuture
            }

            switch dose.type {
            case .bolus:
                units += dose.trimmed(from: start, to: end)?.unitsInDeliverableIncrements ?? 0
            case .basal, .tempBasal, .suspend:
                let doseStart = Swift.max(dose.startDate, basalCoveredUntil)
                let doseEnd = Swift.min(dose.endDate, end)
                guard doseEnd > doseStart else {
                    continue
                }
                addScheduledBasal(until: doseStart)
                if dose.type == .basal {
                    units += dose.unitsPerHour * doseEnd.timeIntervalSince(doseStart).hours
                } else if dose.type == .tempBasal {
                    units += dose.trimmed(from: doseStart, to: doseEnd)?.unitsInDeliverableIncrements ?? 0
                }
                basalCoveredUntil = doseEnd
            case .resume:
                break
            }
        }

        addScheduledBasal(until: end)
        return units
    }
}
