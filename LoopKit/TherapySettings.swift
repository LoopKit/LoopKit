//
//  TherapySettings.swift
//  LoopKit
//
//  Created by Anna Quinlan on 7/6/20.
//  Copyright © 2020 LoopKit Authors. All rights reserved.
//

import HealthKit

public struct TherapySettings: Equatable {

    public var glucoseTargetRangeSchedule: GlucoseRangeSchedule?

    public var correctionRangeOverrides: CorrectionRangeOverrides?

    public var overridePresets: [TemporaryPreset]?

    public var maximumBasalRatePerHour: Double?

    public var maximumBolus: Double?

    public var suspendThreshold: GlucoseThreshold?

    public var insulinSensitivitySchedule: InsulinSensitivitySchedule?

    public var carbRatioSchedule: CarbRatioSchedule?
    
    public var basalRateSchedule: BasalRateSchedule?
    
    public var defaultRapidActingModel: ExponentialInsulinModelPreset?

    /// Every profile with Default first, or nil when these settings carry no profiles.
    public var therapyProfiles: [TherapyProfile]?

    /// The profile the schedules belong to; nil means Default.
    public var activeProfileName: String?

    /// The weekly profile starts, or nil when these settings carry none.
    public var scheduledSwitches: [ScheduledProfileSwitch]?

    public var isComplete: Bool {
        return
            glucoseTargetRangeSchedule != nil &&
            /* Correction Range (Premeal and workout) targets are optional */
            // correctionRangeOverrides != nil &&
            maximumBasalRatePerHour != nil &&
            maximumBolus != nil &&
            suspendThreshold != nil &&
            insulinSensitivitySchedule != nil &&
            carbRatioSchedule != nil &&
            basalRateSchedule != nil
    }

    public var minimumConfiguredTargetLowerBound: LoopQuantity? {
        var lowerBounds = [
            glucoseTargetRangeSchedule?.minLowerBound(),
            correctionRangeOverrides?.preMeal?.lowerBound
        ]

        if let overridePresets {
            lowerBounds.append(contentsOf: overridePresets.map { $0.settings.targetRange?.lowerBound } )
        }

        return lowerBounds.compactMap { $0 }.min()
    }

    public init(
        glucoseTargetRangeSchedule: GlucoseRangeSchedule? = nil,
        correctionRangeOverrides: CorrectionRangeOverrides? = nil,
        overridePresets: [TemporaryPreset]? = nil,
        maximumBasalRatePerHour: Double? = nil,
        maximumBolus: Double? = nil,
        suspendThreshold: GlucoseThreshold? = nil,
        insulinSensitivitySchedule: InsulinSensitivitySchedule? = nil,
        carbRatioSchedule: CarbRatioSchedule? = nil,
        basalRateSchedule: BasalRateSchedule? = nil,
        defaultRapidActingModel: ExponentialInsulinModelPreset? = nil,
        therapyProfiles: [TherapyProfile]? = nil,
        activeProfileName: String? = nil,
        scheduledSwitches: [ScheduledProfileSwitch]? = nil
    ){
        self.glucoseTargetRangeSchedule = glucoseTargetRangeSchedule
        self.correctionRangeOverrides = correctionRangeOverrides
        self.overridePresets = overridePresets
        self.maximumBasalRatePerHour = maximumBasalRatePerHour
        self.maximumBolus = maximumBolus
        self.suspendThreshold = suspendThreshold
        self.insulinSensitivitySchedule = insulinSensitivitySchedule
        self.carbRatioSchedule = carbRatioSchedule
        self.basalRateSchedule = basalRateSchedule
        self.defaultRapidActingModel = defaultRapidActingModel
        self.therapyProfiles = therapyProfiles
        self.activeProfileName = activeProfileName
        self.scheduledSwitches = scheduledSwitches
    }
}

extension TherapySettings: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let glucoseTargetRangeSchedule = try container.decodeIfPresent(GlucoseRangeSchedule.self, forKey: .glucoseTargetRangeSchedule)
        let correctionRangeOverrides = try container.decodeIfPresent(CorrectionRangeOverrides.self, forKey: .correctionRangeOverrides)
        let maximumBasalRatePerHour = try container.decodeIfPresent(Double.self, forKey: .maximumBasalRatePerHour)
        let maximumBolus = try container.decodeIfPresent(Double.self, forKey: .maximumBolus)
        let suspendThreshold = try container.decodeIfPresent(GlucoseThreshold.self, forKey: .suspendThreshold)
        let insulinSensitivitySchedule = try container.decodeIfPresent(InsulinSensitivitySchedule.self, forKey: .insulinSensitivitySchedule)
        let carbRatioSchedule = try container.decodeIfPresent(CarbRatioSchedule.self, forKey: .carbRatioSchedule)
        let basalRateSchedule = try container.decodeIfPresent(BasalRateSchedule.self, forKey: .basalRateSchedule)
        let defaultRapidActingModel = try container.decodeIfPresent(ExponentialInsulinModelPreset.self, forKey: .defaultRapidActingModel)
        let therapyProfiles = try container.decodeIfPresent([Lossy<TherapyProfile>].self, forKey: .therapyProfiles)?.compactMap(\.value)
        let activeProfileName = try container.decodeIfPresent(String.self, forKey: .activeProfileName)
        let scheduledSwitches = try container.decodeIfPresent([Lossy<ScheduledProfileSwitch>].self, forKey: .scheduledSwitches)?.compactMap(\.value)

        self.init(glucoseTargetRangeSchedule: glucoseTargetRangeSchedule,
                  correctionRangeOverrides: correctionRangeOverrides,
                  maximumBasalRatePerHour: maximumBasalRatePerHour,
                  maximumBolus: maximumBolus,
                  suspendThreshold: suspendThreshold,
                  insulinSensitivitySchedule: insulinSensitivitySchedule,
                  carbRatioSchedule: carbRatioSchedule,
                  basalRateSchedule: basalRateSchedule,
                  defaultRapidActingModel: defaultRapidActingModel,
                  therapyProfiles: therapyProfiles,
                  activeProfileName: activeProfileName,
                  scheduledSwitches: scheduledSwitches)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(glucoseTargetRangeSchedule, forKey: .glucoseTargetRangeSchedule)
        try container.encodeIfPresent(correctionRangeOverrides, forKey: .correctionRangeOverrides)
        try container.encodeIfPresent(maximumBasalRatePerHour, forKey: .maximumBasalRatePerHour)
        try container.encodeIfPresent(maximumBolus, forKey: .maximumBolus)
        try container.encodeIfPresent(suspendThreshold, forKey: .suspendThreshold)
        try container.encodeIfPresent(insulinSensitivitySchedule, forKey: .insulinSensitivitySchedule)
        try container.encodeIfPresent(carbRatioSchedule, forKey: .carbRatioSchedule)
        try container.encodeIfPresent(basalRateSchedule, forKey: .basalRateSchedule)
        try container.encodeIfPresent(defaultRapidActingModel, forKey: .defaultRapidActingModel)
        try container.encodeIfPresent(therapyProfiles, forKey: .therapyProfiles)
        try container.encodeIfPresent(activeProfileName, forKey: .activeProfileName)
        try container.encodeIfPresent(scheduledSwitches, forKey: .scheduledSwitches)
    }

    private enum CodingKeys: String, CodingKey {
        case glucoseTargetRangeSchedule
        case correctionRangeOverrides
        case maximumBasalRatePerHour
        case maximumBolus
        case suspendThreshold
        case insulinSensitivitySchedule
        case carbRatioSchedule
        case basalRateSchedule
        case defaultRapidActingModel
        case therapyProfiles
        case activeProfileName
        case scheduledSwitches
    }
}

extension TherapySettings {
    public typealias InsulinMultiplierImpact = (basalRate: LoopQuantity?, carbRatio: LoopQuantity?, isf: LoopQuantity?)
    
    public func impact(for insulinMultiplier: Double) -> InsulinMultiplierImpact {
        var basalRate: LoopQuantity? {
            if let baseValue = basalRateSchedule?.value(at: Date()) {
                return LoopQuantity(unit: .internationalUnitsPerHour, doubleValue: baseValue * insulinMultiplier)
            } else {
                return nil
            }
        }
        var carbRatio: LoopQuantity? {
            if let baseValue = carbRatioSchedule?.value(at: Date()) {
                return LoopQuantity(unit: .gramsPerUnit, doubleValue: baseValue / insulinMultiplier)
            } else {
                return nil
            }
        }
        var isf: LoopQuantity? {
            if let baseQuantity = insulinSensitivitySchedule?.quantity(at: Date()) {
                let value = baseQuantity.doubleValue(for: .milligramsPerDeciliter)
                let adjustedValue = value / insulinMultiplier
                return LoopQuantity(unit: .milligramsPerDeciliterPerInternationalUnit, doubleValue: adjustedValue)
            } else {
                return nil
            }
        }

        return (basalRate, carbRatio, isf)
    }

}

extension TherapySettings {
    // Mock therapy settings for QA and mock prescriptions
    public static var mockTherapySettings: TherapySettings {
        let timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let glucoseTargetRangeSchedule =  GlucoseRangeSchedule(
            rangeSchedule: DailyQuantitySchedule(unit: .milligramsPerDeciliter,
                dailyItems: [RepeatingScheduleValue(startTime: .hours(0), value: DoubleRange(minValue: 100.0, maxValue: 110.0)),
                             RepeatingScheduleValue(startTime: .hours(8), value: DoubleRange(minValue: 105.0, maxValue: 115.0)),
                             RepeatingScheduleValue(startTime: .hours(21), value: DoubleRange(minValue: 100.0, maxValue: 110.0))],
                timeZone: timeZone)!,
            override: GlucoseRangeSchedule.Override(value: DoubleRange(minValue: 80.0, maxValue: 90.0),
                                                    start: Date().addingTimeInterval(.minutes(-30)),
                                                    end: Date().addingTimeInterval(.minutes(30)))
        )
        let correctionRangeOverrides = CorrectionRangeOverrides(preMeal: DoubleRange(minValue: 80.0, maxValue: 90.0), unit: .milligramsPerDeciliter)
        let basalRateSchedule = BasalRateSchedule(
            dailyItems: [RepeatingScheduleValue(startTime: .hours(0), value: 1),
                         RepeatingScheduleValue(startTime: .hours(15), value: 0.85)],
            timeZone: timeZone)!
        let insulinSensitivitySchedule = InsulinSensitivitySchedule(
            unit: .milligramsPerDeciliter,
            dailyItems: [RepeatingScheduleValue(startTime: .hours(0), value: 45.0),
                         RepeatingScheduleValue(startTime: .hours(9), value: 55.0)],
            timeZone: timeZone)!
        let carbRatioSchedule = CarbRatioSchedule(
            unit: .gram,
            dailyItems: [RepeatingScheduleValue(startTime: .hours(0), value: 10.0)],
            timeZone: timeZone)!
        return TherapySettings(
            glucoseTargetRangeSchedule: glucoseTargetRangeSchedule,
            correctionRangeOverrides: correctionRangeOverrides,
            maximumBasalRatePerHour: 5,
            maximumBolus: 10,
            suspendThreshold: GlucoseThreshold(unit: .milligramsPerDeciliter, value: 75),
            insulinSensitivitySchedule: insulinSensitivitySchedule,
            carbRatioSchedule: carbRatioSchedule,
            basalRateSchedule: basalRateSchedule,
            defaultRapidActingModel: .rapidActingAdult
        )
    }
}
