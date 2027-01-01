//
//  PumpEventType.swift
//  LoopKit
//
//  Created by Nathan Racklyeft on 3/28/16.
//  Copyright © 2016 Nathan Racklyeft. All rights reserved.
//

import Foundation


/// A subset of pump event types
public enum PumpEventType: CaseIterable, Hashable {
   typealias RawValue = String
    
    case alarm
    case alarmClear
    case basal
    case bolus
    case prime
    case resume
    case rewind
    case suspend
    case tempBasal
    /// The pump, pod or patch was removed, so nothing is delivering until another one reports.
    case pumpRemoved
    /// A pump, pod or patch started delivering scheduled basal, ending any suspend left by an earlier one.
    case pumpAdded
    case timeZoneSync(fromSecondsFromGMT: Int, toSecondsFromGMT: Int)
    case replaceComponent(componentType: ReplaceableComponent)
    
    init?(rawValue: String) {
        switch rawValue {
        case "AlarmPump":
            self = .alarm
        case "ClearAlarm":
            self = .alarmClear
        case "BasalProfileStart":
            self = .basal
        case "Bolus":
            self = .bolus
        case "Prime":
            self = .prime
        case "PumpResume":
            self = .resume
        case "Rewind":
            self = .rewind
        case "PumpSuspend":
            self = .suspend
        case "TempBasal":
            self = .tempBasal
        case "PumpRemoved":
            self = .pumpRemoved
        case "PumpAdded":
            self = .pumpAdded
        default:
            if rawValue.starts(with: "Replace"), 
                let value = ReplaceableComponent(rawValue: String(rawValue.dropFirst(7)))
            {
                self = .replaceComponent(componentType: value)
            } else if rawValue.starts(with: "TimeZoneSync") {
                let parts = rawValue.split(separator: "|")
                guard parts.count == 3,
                      let fromSecondsToGMT = Int(String(parts[1])),
                      let toSecondsToGMT = Int(String(parts[2]))
                else { return nil }
                self = .timeZoneSync(fromSecondsFromGMT: fromSecondsToGMT, toSecondsFromGMT: toSecondsToGMT)
            } else {
                return nil
            }
        }
    }
    
    public var rawValue: String {
        switch self {
        case .alarm:
            return "AlarmPump"
        case .alarmClear:
            return "ClearAlarm"
        case .basal:
            return "BasalProfileStart"
        case .bolus:
            return "Bolus"
        case .prime:
            return "Prime"
        case .resume:
            return "PumpResume"
        case .rewind:
            return "Rewind"
        case .suspend:
            return "PumpSuspend"
        case .tempBasal:
            return "TempBasal"
        case .pumpRemoved:
            return "PumpRemoved"
        case .pumpAdded:
            return "PumpAdded"
        case let .timeZoneSync(fromSecondsToGMT, toSecondsToGMT):
            return "TimeZoneSync|\(fromSecondsToGMT)|\(toSecondsToGMT)"
        case let .replaceComponent(componentType):
            return "Replace\(componentType.rawValue)"
        }
    }
    
    public static var allCases: [PumpEventType] {
        return [.alarm, .alarmClear, .basal, .bolus, .prime, .resume, .rewind, .suspend, .tempBasal, .pumpRemoved, .pumpAdded, .replaceComponent(componentType: .reservoir), .replaceComponent(componentType: .pump), .replaceComponent(componentType: .infusionSet)]
    }
}

/// A subset of replaceable component types
public enum ReplaceableComponent: String {
    case reservoir
    case pump // Base, pod or patch full replacement
    case infusionSet
}

extension PumpEventType {
    /// Provides an ordering between types used for stable, chronological sorting for doses that share the same date.
    var sortOrder: Int {
        switch self {
        // A new pump starts before anything it reports at the same time, like a suspend
        case .pumpAdded:
            return 0
        case .bolus:
            return 1
        // An alarm should happen before a clear
        case .alarm:
            return 2
        case .alarmClear:
            return 3
        // A rewind should happen before a prime
        case .rewind:
            return 4
        case .prime:
            return 5
        // A suspend should always happen before a resume
        case .suspend:
            return 6
        // A resume should happen before basal delivery begins
        case .resume:
            return 7
        // A 0-second temporary basal cancelation should happen before schedule basal delivery
        case .tempBasal:
            return 8
        case .basal:
            return 9
        case .replaceComponent(componentType: .reservoir):
            return 10
        case .replaceComponent(componentType: .pump):
            return 11
        case .replaceComponent(componentType: .infusionSet):
            return 12
        case .timeZoneSync:
            return 13
        case .pumpRemoved:
            return 14
        }
    }
}

extension PumpEventType {
    /// A pump removal or addition, recorded outside the pump's own history.
    var marksPumpChange: Bool {
        self == .pumpRemoved || self == .pumpAdded
    }
}
