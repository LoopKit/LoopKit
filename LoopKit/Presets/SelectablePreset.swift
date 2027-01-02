//
//  SelectablePreset.swift
//  Loop
//
//  Created by Pete Schwamb on 3/19/25.
//  Copyright © 2025 LoopKit Authors. All rights reserved.
//

import SwiftUI

public enum PresetDuration: Equatable {
    case untilCarbsEntered
    case duration(TimeInterval)
    case indefinite

    public var presetDuration: TemporaryScheduleOverride.Duration {
        switch self {
        case .indefinite: return .indefinite
        case .duration(let duration): return .finite(duration)
        case .untilCarbsEntered: return .indefinite
        }
    }
}

public enum PresetExpectedEndTime {
    case untilCarbsEntered
    case scheduled(Date)
    case indefinite
}

extension TemporaryScheduleOverride.Duration {
    public var presetDurationType: PresetDuration {
        switch self {
        case .finite(let interval):
            return .duration(interval)
        case .indefinite:
            return .indefinite
        }
    }
}

extension TemporaryScheduleOverride {
    public var expectedEndTime: PresetExpectedEndTime? {
        switch context {
        case .preMeal: return .untilCarbsEntered
        case .activity, .custom, .preset:
            switch duration {
            case .indefinite: return .indefinite
            case .finite: return .scheduled(scheduledEndDate)
            }
        }
    }

    public var presetId: String {
        switch context {
        case .preMeal: return "preMeal"
        case .activity(let activity): return activity.presetId
        case .custom: return self.syncIdentifier.uuidString
        case .preset(let preset): return preset.id
        }
    }

    public func createPreset() -> SelectablePreset {
        let range = settings.targetRange

        switch context {
        case .preMeal:
            guard let range else {
                // Display-only fallback for a malformed record: it renders as pre-meal but behaves as a custom preset.
                let preset = TemporaryPreset(
                    id: presetId,
                    symbol: SelectablePreset.preMealSymbol,
                    name: SelectablePreset.preMealName,
                    settings: settings,
                    duration: duration
                )
                return .custom(preset)
            }
            return .preMeal(range: range)
        case .activity(let activity):
            return .activity(activity)
        case .custom:
            let preset = TemporaryPreset(
                id: syncIdentifier.uuidString,
                symbol: nil,
                name: SelectablePreset.singleUsePresetName,
                settings: settings,
                duration: duration
            )
            return .custom(preset)
        case .preset(let preset):
            return .custom(preset)
        }
    }
}

extension ActivityPreset {
    var presetId: String {
        "activity-\(id)"
    }
}

extension PresetDuration: Hashable {
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .indefinite:
            hasher.combine("indefinite")
        case .untilCarbsEntered:
            hasher.combine("untilCarbsEntered")
        case .duration(let interval):
            hasher.combine("duration")
            hasher.combine(interval)
        }
    }
}

public enum SelectablePreset: Hashable, Identifiable {

    case custom(TemporaryPreset)
    case preMeal(range: ClosedRange<LoopQuantity>)
    case activity(ActivityPreset)

    static let preMealSymbol: PresetSymbol = .image("Pre-Meal-symbol", tint: .preMeal)

    static var preMealName: String {
        LocalizedString("Pre-Meal", comment: "The title of pre-meal preset")
    }

    static var singleUsePresetName: String {
        LocalizedString("Single Use Preset", comment: "The title shown for a single use preset")
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case .custom(let preset):
            hasher.combine(preset)
        case .activity(let activity):
            hasher.combine(activity)
        case .preMeal(let range):
            hasher.combine("preMeal")
            hasher.combine(range)
        }
    }

    public static func == (lhs: SelectablePreset, rhs: SelectablePreset) -> Bool {
        switch (lhs, rhs) {
        case (.custom(let lhsPreset), .custom(let rhsPreset)):
            return lhsPreset == rhsPreset
        case (.activity(let lhsActivity), .activity(let rhsActivity)):
            return lhsActivity == rhsActivity
        case (.preMeal(let lhsRange), .preMeal(let rhsRange)):
            return lhsRange == rhsRange
        default:
            return false
        }
    }

    public var id: String {
        switch self {
        case .custom(let preset): return preset.id
        case .activity(let activity): return activity.presetId
        case .preMeal: return "preMeal"
        }
    }

    public var icon: PresetSymbol? {
        switch self {
        case .custom(let preset): return preset.symbol
        case .preMeal: return SelectablePreset.preMealSymbol
        case .activity(let activity): return activity.activityType.symbol
        }
    }

    public var duration: PresetDuration {
        get {
            switch self {
            case .custom(let preset):
                switch preset.duration {
                case .indefinite:
                    return .indefinite
                case .finite(let duration):
                    return .duration(duration)
                }
            case .activity(let activity):
                switch activity.preset.duration {
                case .indefinite:
                    return .indefinite
                case .finite(let duration):
                    return .duration(duration)
                }
            case .preMeal: return .untilCarbsEntered
            }
        }
        set {
            switch self {
            case .preMeal(let range):
                self = .preMeal(range: range)
            case .activity(var activity):
                activity.preset.settings = TemporaryPresetSettings(targetRange: activity.preset.settings.targetRange, insulinNeedsScaleFactor: activity.preset.settings.insulinNeedsScaleFactor)
                switch newValue {
                case .indefinite:
                    activity.preset.duration = .indefinite
                case .duration(let duration):
                    activity.preset.duration = .finite(duration)
                default:
                    break
                }
                self = .activity(activity)
            case .custom(var preset):
                preset.settings = TemporaryPresetSettings(targetRange: preset.settings.targetRange, insulinNeedsScaleFactor: preset.settings.insulinNeedsScaleFactor)
                switch newValue {
                case .indefinite:
                    preset.duration = .indefinite
                case .duration(let duration):
                    preset.duration = .finite(duration)
                default:
                    break
                }
                self = .custom(preset)
            }
        }
    }

    public var isScheduled: Bool {
        return nextScheduledStartAfter(Date()) != nil
    }

    public func nextScheduledStartAfter(_ date: Date) -> Date? {
        switch self {
        case .custom(let preset):
            return preset.nextScheduledStartAfter(date)
        case  .activity(let activity):
            return activity.preset.nextScheduledStartAfter(date)
        case .preMeal:
            return nil
        }
    }

    public var scheduleStartDate: Date? {
        get {
            switch self {
            case .custom(let preset):
                return preset.scheduleStartDate
            case .activity(let activity):
                return activity.preset.scheduleStartDate
            case .preMeal:
                return nil
            }
        }
        set {
            switch self {
            case .custom(var preset):
                preset.scheduleStartDate = newValue
                self = .custom(preset)
            case .activity(var activity):
                activity.preset.scheduleStartDate = newValue
                self = .activity(activity)
            case .preMeal:
                break
            }
        }
    }

    public var repeatOptions: PresetScheduleRepeatOptions {
        get {
            switch self {
            case .custom(let preset):
                return preset.repeatOptions ?? .none
            case .activity(let activity):
                return activity.preset.repeatOptions ?? .none
            case .preMeal:
                return .none
            }
        }
        set {
            switch self {
            case .custom(var preset):
                preset.repeatOptions = newValue
                self = .custom(preset)
            case .activity(var activity):
                activity.preset.repeatOptions = newValue
                self = .activity(activity)
            case .preMeal:
                break
            }
        }
    }


    public var name: String {
        get {
            switch self {
            case .custom(let preset): return preset.name
            case .preMeal: return SelectablePreset.preMealName
            case .activity(let activity): return activity.activityType.name
            }
        }
        set {
            switch self {
            case .custom(var preset): preset.name = newValue; self = .custom(preset)
            default: break
            }
        }
    }

    public var editableName: String {
        get {
            guard case .custom(let preset) = self,
                  let emoji = preset.symbol?.textualRepresentation,
                  !emoji.isEmpty
            else {
                return name
            }
            return preset.name.isEmpty ? emoji : "\(emoji) \(preset.name)"
        }
        set {
            guard case .custom(var preset) = self else { return }
            let split = newValue.splitSymbolAndTitle()
            if let emoji = split.emoji {
                preset.symbol = .emoji(emoji)
            } else if preset.symbol?.symbolType == .emoji {
                preset.symbol = nil
            }
            preset.name = split.name
            self = .custom(preset)
        }
    }

    public var correctionRange: ClosedRange<LoopQuantity>? {
        get {
            switch self {
            case .custom(let preset): return preset.settings.targetRange
            case .preMeal(let range): return range
            case .activity(let activity): return activity.preset.settings.targetRange
            }
        }

        set {
            switch self {
            case .preMeal:
                self = .preMeal(range: newValue!)
            case .activity(var activity):
                activity.preset.settings = TemporaryPresetSettings(targetRange: newValue, insulinNeedsScaleFactor: activity.preset.settings.insulinNeedsScaleFactor)
                self = .activity(activity)
            case .custom(var preset):
                preset.settings = TemporaryPresetSettings(targetRange: newValue, insulinNeedsScaleFactor: preset.settings.insulinNeedsScaleFactor)
                self = .custom(preset)
            }
        }
    }

    public var insulinSensitivityMultiplier: Double? {
        if case .custom(let preset) = self {
            return preset.settings.insulinSensitivityMultiplier
        } else if case .activity(let activity) = self {
            return activity.preset.settings.insulinSensitivityMultiplier
        } else {
            return nil
        }
    }
    
    public var insulinNeedsScaleFactor: Double {
        get {
            if case .custom(let preset) = self {
                return 1.0 / (preset.settings.insulinSensitivityMultiplier ?? 1)
            } else if case .activity(let activity) = self {
                return 1.0 / (activity.preset.settings.insulinSensitivityMultiplier ?? 1)
            } else {
                return 1.0
            }
        }
        set {
            if case .activity(var activity) = self {
                activity.preset.settings = TemporaryPresetSettings(targetRange: activity.preset.settings.targetRange, insulinNeedsScaleFactor: newValue)
                self = .activity(activity)
            } else if case .custom(var preset) = self {
                preset.settings = TemporaryPresetSettings(targetRange: preset.settings.targetRange, insulinNeedsScaleFactor: newValue)
                self = .custom(preset)
            }
        }
    }

    public var canAdjustSensitivity: Bool {
        switch self {
        case .custom, .activity:
            return true
        case .preMeal:
            return false
        }
    }

    public var allowsIndefiniteDuration: Bool {
        switch self {
        case .custom:
            return true
        case .preMeal, .activity:
            return false
        }
    }
    
    public var canAdjustDuration: Bool {
        switch self {
        case .custom, .activity:
            return true
        case .preMeal:
            return false
        }
    }

    public var canChangeName: Bool {
        switch self {
        case .custom:
            return true
        case .preMeal, .activity:
            return false
        }
    }

    public var allowsScheduling: Bool {
        switch self {
        case .custom, .activity:
            return true
        case .preMeal:
            return false
        }
    }

    public var canBeDeleted: Bool {
        switch self {
        case .custom:
            return true
        case .preMeal, .activity:
            return false
        }
    }

    public var isPreMeal: Bool {
        if case .preMeal = self {
            return true
        }
        return false
    }

    public var dateCreated: Date {
        switch self {
        case .custom:
            return .distantPast // TODO
        case .preMeal:
            return .distantPast.addingTimeInterval(1)
        case .activity:
            return .distantPast
        }
    }

    public var veryHighInsulinNeeds: Bool {
        return TemporaryScheduleOverride.isInMitigationRange(insulinNeedsScaleFactor: insulinNeedsScaleFactor)
    }

}

extension SelectablePreset {
    public func createOverride(beginningAt: Date = Date()) -> TemporaryScheduleOverride {
        switch self {
        case .custom(let temporaryScheduleOverridePreset):
            return temporaryScheduleOverridePreset.createOverride(enactTrigger: .local, beginningAt: beginningAt)
        case .activity(let activity):
            return activity.preset.createOverride(enactTrigger: .local, beginningAt: beginningAt)
        case .preMeal(let targetRange):
            return TemporaryScheduleOverride(
                context: .preMeal,
                settings: TemporaryPresetSettings(targetRange: targetRange),
                startDate: beginningAt,
                duration: .finite(.hours(1)),
                enactTrigger: .local,
                syncIdentifier: UUID()
            )
        }

    }
}

extension PresetExpectedEndTime {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    public var localizedTitle: String {
        switch self {
        case .untilCarbsEntered:
            return LocalizedString("on until carbs added", comment: "Preset card pre-meal expected end time")
        case .indefinite:
            return LocalizedString("on until turned off", comment: "Preset card indefinite scheduled end time")
        case .scheduled(let date):
            return String(format: LocalizedString("on until %@", comment: "Presets card time duration"), Self.timeFormatter.string(from: date))
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .untilCarbsEntered:
            return LocalizedString("on until carbs added", comment: "Presets card pre-meal expected end time accessibility label")
        case .indefinite:
            return LocalizedString("on until turned off", comment: "Presets card indefinite duration accessibility label")
        case .scheduled(let date):
            let formatter = DateComponentsFormatter()
            formatter.allowedUnits = [.hour, .minute]
            formatter.unitsStyle = .spellOut
            return String(format: LocalizedString("on until %@", comment: "Presets card time duration accessibility label"), Self.timeFormatter.string(from: date))
        }
    }
}

extension PresetDuration {
    public var localizedTitle: String {
        switch self {
        case .untilCarbsEntered:
            return LocalizedString("until carbs added", comment: "Preset card pre-meal duration")
        case .indefinite:
            return LocalizedString("until turned off", comment: "Preset card indefinite duration")
        case .duration(let duration):
            let formatter = DateComponentsFormatter()
            formatter.allowedUnits = [.hour, .minute]
            formatter.unitsStyle = .short
            return formatter.string(from: duration) ?? ""

        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .untilCarbsEntered:
            return LocalizedString("Active until carbs are added", comment: "Presets card pre-meal duration accessibility label")
        case .indefinite:
            return LocalizedString("Active until turned off", comment: "Presets card indefinite duration accessibility label")
        case .duration(let duration):
            let formatter = DateComponentsFormatter()
            formatter.allowedUnits = [.hour, .minute]
            formatter.unitsStyle = .spellOut
            return String(format: LocalizedString("Active for %@", comment: "Presets card time duration accessibility label"), formatter.string(from: duration) ?? "")
        }
    }
}

extension String {
    func splitSymbolAndTitle() -> (emoji: String?, name: String) {
        let trimmed = trimmingCharacters(in: .whitespaces)
        if let first = trimmed.first, first.isEmoji {
            let name = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            return (emoji: String(first), name: name)
        } else {
            return (emoji: nil, name: trimmed)
        }
    }
}
