//
//  SettingsStore.swift
//  LoopKit
//
//  Created by Darin Krauss on 10/14/19.
//  Copyright © 2019 LoopKit Authors. All rights reserved.
//

import os.log
import Foundation
import CoreData
import HealthKit

public protocol SettingsStoreDelegate: AnyObject {
    /**
     Informs the delegate that the settings store has updated settings data.
     
     - Parameter settingsStore: The settings store that has updated settings data.
     */
    func settingsStoreHasUpdatedSettingsData(_ settingsStore: SettingsStore)

}

public class SettingsStore {
    public weak var delegate: SettingsStoreDelegate?
    
    public private(set) var latestSettings: StoredSettings? {
        get {
            return lockedLatestSettings.value
        }
        set {
            lockedLatestSettings.value = newValue
        }
    }
    private let lockedLatestSettings: Locked<StoredSettings?>

    private struct HistoryCache {
        var generation = 0
        var settings: [StoredSettings]?
    }
    private let historyCache = Locked(HistoryCache())

    private let store: PersistenceController
    private let expireAfter: TimeInterval
    private let dataAccessQueue = DispatchQueue(label: "com.loopkit.SettingsStore.dataAccessQueue", qos: .utility)
    private let log = OSLog(category: "SettingsStore")

    public init(store: PersistenceController, expireAfter: TimeInterval) {
        self.store = store
        self.expireAfter = expireAfter
        self.lockedLatestSettings = Locked(nil)

        dataAccessQueue.sync {
            self.store.managedObjectContext.performAndWait {
                let storedRequest: NSFetchRequest<SettingsObject> = SettingsObject.fetchRequest()

                storedRequest.sortDescriptors = [NSSortDescriptor(key: "modificationCounter", ascending: false)]
                storedRequest.fetchLimit = 1

                do {
                    let stored = try self.store.managedObjectContext.fetch(storedRequest)
                    self.latestSettings = stored.first.flatMap { self.decodeSettings(fromData: $0.data) }
                } catch let error {
                    self.log.error("Error fetching latest settings: %@", String(describing: error))
                    return
                }
            }
        }
    }

    func storeSettings(_ settings: StoredSettings) async {
        await withCheckedContinuation { continuation in
            storeSettings(settings) { (_) in
                continuation.resume()
            }
        }
    }
    
    public func storeSettings(_ settings: StoredSettings, completion: @escaping (Error?) -> Void) {
        // Never insert into a stack that failed to load. Its coordinator has no persistent store,
        // so SettingsObject.awakeFromInsert -> updateModificationCounter finds a nil
        // modificationCounter and traps on the force-unwrap. Report the failure instead. Every
        // other store that writes this stack already gates on onReady.
        store.onReady { readyError in
            if let readyError = readyError {
                self.log.error("Not storing settings, persistent store unavailable: %{public}@", String(describing: readyError))
                completion(readyError)
                return
            }
            self.storeSettingsWhenReady(settings, completion: completion)
        }
    }

    private func storeSettingsWhenReady(_ settings: StoredSettings, completion: @escaping (Error?) -> Void) {
        dataAccessQueue.async {
            var error: Error?

            if let data = self.encodeSettings(settings) {
                self.store.managedObjectContext.performAndWait {
                    let object = SettingsObject(context: self.store.managedObjectContext)
                    object.data = data
                    object.date = settings.date
                    error = self.store.save()
                }
            }

            self.invalidateHistoryCache()
            self.latestSettings = settings
            self.purgeExpiredSettings()
            completion(error)
        }
    }

    public var expireDate: Date {
        return Date(timeIntervalSinceNow: -expireAfter)
    }

    private func purgeExpiredSettings() {
        guard let latestSettings = latestSettings else {
            return
        }

        guard expireDate < latestSettings.date else {
            return
        }

        purgeSettingsObjects(before: expireDate)
    }

    public func purgeSettings(before date: Date, completion: @escaping (Error?) -> Void) {
        dataAccessQueue.async {
            self.purgeSettingsObjects(before: date, completion: completion)
        }
    }

    private func purgeSettingsObjects(before date: Date, completion: ((Error?) -> Void)? = nil) {
        dispatchPrecondition(condition: .onQueue(dataAccessQueue))

        var purgeError: Error?

        defer { invalidateHistoryCache() }
        store.managedObjectContext.performAndWait {
            do {
                let count = try self.store.managedObjectContext.purgeObjects(of: SettingsObject.self, matching: NSPredicate(format: "date < %@", date as NSDate))
                if count > 0 {
                    self.log.default("Purged %d SettingsObjects", count)
                }
            } catch let error {
                self.log.error("Unable to purge SettingsObjects: %{public}@", String(describing: error))
                purgeError = error
            }
        }

        if let purgeError = purgeError {
            completion?(purgeError)
            return
        }

        delegate?.settingsStoreHasUpdatedSettingsData(self)
        completion?(nil)
    }

    private static var encoder: PropertyListEncoder = {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return encoder
    }()

    private func encodeSettings(_ settings: StoredSettings) -> Data? {
        do {
            return try Self.encoder.encode(settings)
        } catch let error {
            self.log.error("Error encoding StoredSettings: %@", String(describing: error))
            return nil
        }
    }

    private static var decoder = PropertyListDecoder()

    private func decodeSettings(fromData data: Data) -> StoredSettings? {
        do {
            return try Self.decoder.decode(StoredSettings.self, from: data)
        } catch let error {
            self.log.error("Error decoding StoredSettings: %@", String(describing: error))
            return nil
        }
    }
}

extension SettingsStore {
    public struct QueryAnchor: Equatable, RawRepresentable {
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
    
    public enum SettingsQueryResult {
        case success(QueryAnchor, [StoredSettings])
        case failure(Error)
    }

    /// Retrieves stored settings
    ///
    /// - Parameters:
    ///   - start:If non-nil, select stored settings with a date after or equal to start.
    ///   - end: If non-nil, select stored settings with a date before or equal to end.
    ///   - limit: If non-nill, specify the max number of stored settings to return.
    ///   - returns: A list of `StoredSettings` objects.
    public func getStoredSettings(start: Date? = nil, end: Date? = nil, limit: Int? = nil) async throws -> [StoredSettings] {
        var matching = try settingsHistory().reversed().filter { settings in
            (start.map { settings.date >= $0 } ?? true) && (end.map { settings.date <= $0 } ?? true)
        }
        if let limit, matching.count > limit {
            matching.removeLast(matching.count - limit)
        }
        return matching
    }

    /// All stored settings, oldest first, decoded once and kept until the next write or purge.
    private func settingsHistory() throws -> [StoredSettings] {
        let cache = historyCache.value
        if let settings = cache.settings {
            return settings
        }

        var result: Result<[StoredSettings], Error> = .success([])
        store.managedObjectContext.performAndWait {
            let request: NSFetchRequest<SettingsObject> = SettingsObject.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
            result = Result { try self.store.managedObjectContext.fetch(request).compactMap { self.decodeSettings(fromData: $0.data) } }
        }
        let settings = try result.get()

        historyCache.mutate { current in
            if current.generation == cache.generation {
                current.settings = settings
            }
        }
        return settings
    }

    private func invalidateHistoryCache() {
        historyCache.mutate { cache in
            cache.generation += 1
            cache.settings = nil
        }
    }

    public func executeSettingsQuery(fromQueryAnchor queryAnchor: QueryAnchor?, limit: Int, completion: @escaping (SettingsQueryResult) -> Void) {
        dataAccessQueue.async {
            var queryAnchor = queryAnchor ?? QueryAnchor()
            var queryResult = [StoredSettingsData]()
            var queryError: Error?

            guard limit > 0 else {
                completion(.success(queryAnchor, []))
                return
            }

            self.store.managedObjectContext.performAndWait {
                let storedRequest: NSFetchRequest<SettingsObject> = SettingsObject.fetchRequest()

                storedRequest.predicate = NSPredicate(format: "modificationCounter > %d", queryAnchor.modificationCounter)
                storedRequest.sortDescriptors = [NSSortDescriptor(key: "modificationCounter", ascending: true)]
                storedRequest.fetchLimit = limit

                do {
                    let stored = try self.store.managedObjectContext.fetch(storedRequest)
                    if let modificationCounter = stored.max(by: { $0.modificationCounter < $1.modificationCounter })?.modificationCounter {
                        queryAnchor.modificationCounter = modificationCounter
                    }
                    queryResult.append(contentsOf: stored.compactMap { StoredSettingsData(date: $0.date, data: $0.data) })
                } catch let error {
                    queryError = error
                    return
                }
            }

            if let queryError = queryError {
                completion(.failure(queryError))
                return
            }

            // Decoding a large number of settings can be very CPU intensive and may take considerable wall clock time.
            // Do not block SettingsStore dataAccessQueue. Perform work and callback in global utility queue.
            DispatchQueue.global(qos: .utility).async {
                completion(.success(queryAnchor, queryResult.compactMap { self.decodeSettings(fromData: $0.data) }))
            }
        }
    }
}

public struct StoredSettingsData {
    public let date: Date
    public let data: Data

    public init(date: Date, data: Data) {
        self.date = date
        self.data = data
    }
}

public struct StoredSettings: Equatable {
    public var date: Date
    public var controllerTimeZone: TimeZone
    public var dosingEnabled: Bool
    public var glucoseTargetRangeSchedule: GlucoseRangeSchedule?
    public var preMealTargetRange: ClosedRange<LoopQuantity>?
    public var overridePresets: [TemporaryPreset]
    public var maximumBasalRatePerHour: Double?
    public var maximumBolus: Double?
    public var suspendThreshold: GlucoseThreshold?
    public var deviceToken: String?
    public var insulinType: InsulinType?
    public var defaultRapidActingModel: StoredInsulinModel?
    public var basalRateSchedule: BasalRateSchedule?
    public var insulinSensitivitySchedule: InsulinSensitivitySchedule?
    public var carbRatioSchedule: CarbRatioSchedule?
    public var notificationSettings: NotificationSettings?
    public var controllerDevice: ControllerDevice?
    public var cgmDevice: HKDevice?
    public var pumpDevice: HKDevice?
    // This is the user's display preference glucose unit. TODO: Rename?
    public var bloodGlucoseUnit: LoopUnit?
    public var automaticDosingStrategy: AutomaticDosingStrategy
    /// The basal rates the pump supports, or nil when no pump is configured.
    public var pumpSupportedBasalRates: [Double]?
    /// The most basal rate entries the pump can store, or nil when no pump is configured.
    public var pumpMaximumBasalScheduleEntryCount: Int?
    /// Every profile with Default first, or empty when Default, holding the live schedules, is the only one. The
    /// active profile's entry may lag the live schedules; `resolvedTherapyProfiles` has the current values.
    public var therapyProfiles: [TherapyProfile]
    /// The profile the live schedules belong to; nil means Default.
    public var activeProfileName: String?
    /// The weekly profile starts.
    public var scheduledSwitches: [ScheduledProfileSwitch]
    /// Scheduled starts up to this instant are settled: run, superseded or skipped.
    public var scheduledSwitchesSettledAt: Date?
    /// What made the active profile change last.
    public var activeProfileSwitchTrigger: TherapyProfileSwitchTrigger?
    /// The remote command that made the active profile change last; nil unless the trigger is remote.
    public var activeProfileSwitchRequest: RemoteRequest?
    public var syncIdentifier: UUID

    public init(date: Date = Date(),
                controllerTimeZone: TimeZone = TimeZone.current,
                dosingEnabled: Bool = false,
                glucoseTargetRangeSchedule: GlucoseRangeSchedule? = nil,
                preMealTargetRange: ClosedRange<LoopQuantity>? = nil,
                overridePresets: [TemporaryPreset] = [],
                maximumBasalRatePerHour: Double? = nil,
                maximumBolus: Double? = nil,
                suspendThreshold: GlucoseThreshold? = nil,
                deviceToken: String? = nil,
                insulinType: InsulinType? = nil,
                defaultRapidActingModel: StoredInsulinModel? = nil,
                basalRateSchedule: BasalRateSchedule? = nil,
                insulinSensitivitySchedule: InsulinSensitivitySchedule? = nil,
                carbRatioSchedule: CarbRatioSchedule? = nil,
                notificationSettings: NotificationSettings? = nil,
                controllerDevice: ControllerDevice? = nil,
                cgmDevice: HKDevice? = nil,
                pumpDevice: HKDevice? = nil,
                bloodGlucoseUnit: LoopUnit? = nil,
                automaticDosingStrategy: AutomaticDosingStrategy = .tempBasalOnly,
                pumpSupportedBasalRates: [Double]? = nil,
                pumpMaximumBasalScheduleEntryCount: Int? = nil,
                therapyProfiles: [TherapyProfile] = [],
                activeProfileName: String? = nil,
                scheduledSwitches: [ScheduledProfileSwitch] = [],
                scheduledSwitchesSettledAt: Date? = nil,
                activeProfileSwitchTrigger: TherapyProfileSwitchTrigger? = nil,
                activeProfileSwitchRequest: RemoteRequest? = nil,
                syncIdentifier: UUID = UUID()) {
        self.date = date
        self.controllerTimeZone = controllerTimeZone
        self.dosingEnabled = dosingEnabled
        self.glucoseTargetRangeSchedule = glucoseTargetRangeSchedule
        self.preMealTargetRange = preMealTargetRange
        self.overridePresets = overridePresets
        self.maximumBasalRatePerHour = maximumBasalRatePerHour
        self.maximumBolus = maximumBolus
        self.suspendThreshold = suspendThreshold
        self.deviceToken = deviceToken
        self.insulinType = insulinType
        self.defaultRapidActingModel = defaultRapidActingModel
        self.basalRateSchedule = basalRateSchedule
        self.insulinSensitivitySchedule = insulinSensitivitySchedule
        self.carbRatioSchedule = carbRatioSchedule
        self.notificationSettings = notificationSettings
        self.controllerDevice = controllerDevice
        self.cgmDevice = cgmDevice
        self.pumpDevice = pumpDevice
        self.bloodGlucoseUnit = bloodGlucoseUnit
        self.automaticDosingStrategy = automaticDosingStrategy
        self.pumpSupportedBasalRates = pumpSupportedBasalRates
        self.pumpMaximumBasalScheduleEntryCount = pumpMaximumBasalScheduleEntryCount
        self.therapyProfiles = therapyProfiles
        self.activeProfileName = activeProfileName
        self.scheduledSwitches = scheduledSwitches
        self.scheduledSwitchesSettledAt = scheduledSwitchesSettledAt
        self.activeProfileSwitchTrigger = activeProfileSwitchTrigger
        self.activeProfileSwitchRequest = activeProfileSwitchRequest
        self.syncIdentifier = syncIdentifier
    }
}

extension StoredSettings {
    /// The live schedules as a profile named after the active profile, or nil when any schedule is missing.
    public var liveTherapyProfile: TherapyProfile? {
        TherapyProfile(name: TherapyProfiles.activeName(activeProfileName),
                       glucoseTargetRangeSchedule: glucoseTargetRangeSchedule,
                       carbRatioSchedule: carbRatioSchedule,
                       basalRateSchedule: basalRateSchedule,
                       insulinSensitivitySchedule: insulinSensitivitySchedule)
    }

    /// Every profile with Default first, the active one holding the live schedules. Before any other profile exists
    /// this is Default alone.
    public var resolvedTherapyProfiles: [TherapyProfile] {
        TherapyProfiles.resolved(therapyProfiles, activeProfileName: activeProfileName, live: liveTherapyProfile)
    }

    /// The rules profiles were checked against with these settings, or nil when no pump was configured.
    public var therapyProfileValidator: TherapyProfileValidator? {
        guard let pumpSupportedBasalRates else {
            return nil
        }
        return TherapyProfileValidator(supportedBasalRates: pumpSupportedBasalRates,
                                       maximumBasalRatePerHour: maximumBasalRatePerHour,
                                       maximumBasalScheduleEntryCount: pumpMaximumBasalScheduleEntryCount,
                                       suspendThreshold: suspendThreshold)
    }
}

/// An element that decodes as nil when it can not be read, so one unreadable element does not lose the settings
/// stored with it.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

extension StoredSettings: Codable {
    fileprivate static let codingGlucoseUnit = LoopUnit.milligramsPerDeciliter

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let bloodGlucoseUnit = LoopUnit(from: try container.decode(String.self, forKey: .bloodGlucoseUnit))

        self.init(date: try container.decode(Date.self, forKey: .date),
                  controllerTimeZone: try container.decode(TimeZone.self, forKey: .controllerTimeZone),
                  dosingEnabled: try container.decode(Bool.self, forKey: .dosingEnabled),
                  glucoseTargetRangeSchedule: try container.decodeIfPresent(GlucoseRangeSchedule.self, forKey: .glucoseTargetRangeSchedule),
                  preMealTargetRange: try container.decodeIfPresent(DoubleRange.self, forKey: .preMealTargetRange)?.quantityRange(for: bloodGlucoseUnit),
                  overridePresets: try container.decodeIfPresent([TemporaryPreset].self, forKey: .overridePresets) ?? [],
                  maximumBasalRatePerHour: try container.decodeIfPresent(Double.self, forKey: .maximumBasalRatePerHour),
                  maximumBolus: try container.decodeIfPresent(Double.self, forKey: .maximumBolus),
                  suspendThreshold: try container.decodeIfPresent(GlucoseThreshold.self, forKey: .suspendThreshold),
                  deviceToken: try container.decodeIfPresent(String.self, forKey: .deviceToken),
                  insulinType: try container.decodeIfPresent(InsulinType.self, forKey: .insulinType),
                  defaultRapidActingModel: try container.decodeIfPresent(StoredInsulinModel.self, forKey: .defaultRapidActingModel),
                  basalRateSchedule: try container.decodeIfPresent(BasalRateSchedule.self, forKey: .basalRateSchedule),
                  insulinSensitivitySchedule: try container.decodeIfPresent(InsulinSensitivitySchedule.self, forKey: .insulinSensitivitySchedule),
                  carbRatioSchedule: try container.decodeIfPresent(CarbRatioSchedule.self, forKey: .carbRatioSchedule),
                  notificationSettings: try container.decodeIfPresent(NotificationSettings.self, forKey: .notificationSettings),
                  controllerDevice: try container.decodeIfPresent(ControllerDevice.self, forKey: .controllerDevice),
                  cgmDevice: try container.decodeIfPresent(CodableDevice.self, forKey: .cgmDevice)?.device,
                  pumpDevice: try container.decodeIfPresent(CodableDevice.self, forKey: .pumpDevice)?.device,
                  bloodGlucoseUnit: bloodGlucoseUnit,
                  automaticDosingStrategy: try container.decodeIfPresent(AutomaticDosingStrategy.self, forKey: .automaticDosingStrategy) ?? .tempBasalOnly,
                  pumpSupportedBasalRates: try container.decodeIfPresent([Double].self, forKey: .pumpSupportedBasalRates),
                  pumpMaximumBasalScheduleEntryCount: try container.decodeIfPresent(Int.self, forKey: .pumpMaximumBasalScheduleEntryCount),
                  therapyProfiles: (try? container.decodeIfPresent([Lossy<TherapyProfile>].self, forKey: .therapyProfiles))??.compactMap(\.value) ?? [],
                  activeProfileName: try container.decodeIfPresent(String.self, forKey: .activeProfileName),
                  scheduledSwitches: (try? container.decodeIfPresent([Lossy<ScheduledProfileSwitch>].self, forKey: .scheduledSwitches))??.compactMap(\.value) ?? [],
                  scheduledSwitchesSettledAt: try container.decodeIfPresent(Date.self, forKey: .scheduledSwitchesSettledAt),
                  activeProfileSwitchTrigger: try container.decodeIfPresent(TherapyProfileSwitchTrigger.self, forKey: .activeProfileSwitchTrigger),
                  activeProfileSwitchRequest: try? container.decodeIfPresent(RemoteRequest.self, forKey: .activeProfileSwitchRequest),
                  syncIdentifier: try container.decode(UUID.self, forKey: .syncIdentifier))
    }

    public func encode(to encoder: Encoder) throws {
        let bloodGlucoseUnit = self.bloodGlucoseUnit ?? StoredSettings.codingGlucoseUnit
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(date, forKey: .date)
        try container.encode(controllerTimeZone, forKey: .controllerTimeZone)
        try container.encode(dosingEnabled, forKey: .dosingEnabled)
        try container.encodeIfPresent(glucoseTargetRangeSchedule, forKey: .glucoseTargetRangeSchedule)
        try container.encodeIfPresent(preMealTargetRange?.doubleRange(for: bloodGlucoseUnit), forKey: .preMealTargetRange)
        try container.encodeIfPresent(overridePresets, forKey: .overridePresets)
        try container.encodeIfPresent(maximumBasalRatePerHour, forKey: .maximumBasalRatePerHour)
        try container.encodeIfPresent(maximumBolus, forKey: .maximumBolus)
        try container.encodeIfPresent(suspendThreshold, forKey: .suspendThreshold)
        try container.encodeIfPresent(insulinType, forKey: .insulinType)
        try container.encodeIfPresent(deviceToken, forKey: .deviceToken)
        try container.encodeIfPresent(defaultRapidActingModel, forKey: .defaultRapidActingModel)
        try container.encodeIfPresent(basalRateSchedule, forKey: .basalRateSchedule)
        try container.encodeIfPresent(insulinSensitivitySchedule, forKey: .insulinSensitivitySchedule)
        try container.encodeIfPresent(carbRatioSchedule, forKey: .carbRatioSchedule)
        try container.encodeIfPresent(notificationSettings, forKey: .notificationSettings)
        try container.encodeIfPresent(controllerDevice, forKey: .controllerDevice)
        try container.encodeIfPresent(cgmDevice.map { CodableDevice($0) }, forKey: .cgmDevice)
        try container.encodeIfPresent(pumpDevice.map { CodableDevice($0) }, forKey: .pumpDevice)
        try container.encode(bloodGlucoseUnit.unitString, forKey: .bloodGlucoseUnit)
        try container.encode(automaticDosingStrategy, forKey: .automaticDosingStrategy)
        try container.encodeIfPresent(pumpSupportedBasalRates, forKey: .pumpSupportedBasalRates)
        try container.encodeIfPresent(pumpMaximumBasalScheduleEntryCount, forKey: .pumpMaximumBasalScheduleEntryCount)
        if !therapyProfiles.isEmpty {
            try container.encode(therapyProfiles, forKey: .therapyProfiles)
        }
        try container.encodeIfPresent(activeProfileName, forKey: .activeProfileName)
        if !scheduledSwitches.isEmpty {
            try container.encode(scheduledSwitches, forKey: .scheduledSwitches)
        }
        try container.encodeIfPresent(scheduledSwitchesSettledAt, forKey: .scheduledSwitchesSettledAt)
        try container.encodeIfPresent(activeProfileSwitchTrigger, forKey: .activeProfileSwitchTrigger)
        try container.encodeIfPresent(activeProfileSwitchRequest, forKey: .activeProfileSwitchRequest)
        try container.encode(syncIdentifier, forKey: .syncIdentifier)
    }

    public struct ControllerDevice: Codable, Equatable {
        public let name: String
        public let systemName: String
        public let systemVersion: String
        public let model: String
        public let modelIdentifier: String

        public init(name: String, systemName: String, systemVersion: String, model: String, modelIdentifier: String) {
            self.name = name
            self.systemName = systemName
            self.systemVersion = systemVersion
            self.model = model
            self.modelIdentifier = modelIdentifier
        }
    }

    private enum CodingKeys: String, CodingKey {
        case date
        case controllerTimeZone
        case dosingEnabled
        case glucoseTargetRangeSchedule
        case preMealTargetRange
        case overridePresets
        case scheduleOverride
        case preMealOverride
        case maximumBasalRatePerHour
        case maximumBolus
        case suspendThreshold
        case deviceToken
        case insulinType
        case defaultRapidActingModel
        case basalRateSchedule
        case insulinSensitivitySchedule
        case carbRatioSchedule
        case notificationSettings
        case controllerDevice
        case cgmDevice
        case pumpDevice
        case bloodGlucoseUnit
        case automaticDosingStrategy
        case pumpSupportedBasalRates
        case pumpMaximumBasalScheduleEntryCount
        case therapyProfiles
        case activeProfileName
        case scheduledSwitches
        case scheduledSwitchesSettledAt
        case activeProfileSwitchTrigger
        case activeProfileSwitchRequest
        case syncIdentifier
    }
}

// MARK: - Critical Event Log Export

extension SettingsStore: CriticalEventLog {
    private var exportProgressUnitCountPerObject: Int64 { 11 }
    private var exportFetchLimit: Int { Int(criticalEventLogExportProgressUnitCountPerFetch / exportProgressUnitCountPerObject) }

    public var exportName: String { "Settings.json" }

    public func exportProgressTotalUnitCount(startDate: Date, endDate: Date? = nil) -> Result<Int64, Error> {
        var result: Result<Int64, Error>?

        self.store.managedObjectContext.performAndWait {
            do {
                let request: NSFetchRequest<SettingsObject> = SettingsObject.fetchRequest()
                request.predicate = self.exportDatePredicate(startDate: startDate, endDate: endDate)

                let objectCount = try self.store.managedObjectContext.count(for: request)
                result = .success(Int64(objectCount) * exportProgressUnitCountPerObject)
            } catch let error {
                result = .failure(error)
            }
        }

        return result!
    }

    public func export(startDate: Date, endDate: Date, to stream: DataOutputStream, progress: Progress) -> Error? {
        let encoder = JSONStreamEncoder(stream: stream)
        var modificationCounter: Int64 = 0
        var fetching = true
        var error: Error?

        while fetching && error == nil {
            self.store.managedObjectContext.performAndWait {
                do {
                    guard !progress.isCancelled else {
                        throw CriticalEventLogError.cancelled
                    }

                    let request: NSFetchRequest<SettingsObject> = SettingsObject.fetchRequest()
                    request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [NSPredicate(format: "modificationCounter > %d", modificationCounter),
                                                                                            self.exportDatePredicate(startDate: startDate, endDate: endDate)])
                    request.sortDescriptors = [NSSortDescriptor(key: "modificationCounter", ascending: true)]
                    request.fetchLimit = self.exportFetchLimit

                    let objects = try self.store.managedObjectContext.fetch(request)
                    if objects.isEmpty {
                        fetching = false
                        return
                    }

                    try encoder.encode(objects)

                    modificationCounter = objects.last!.modificationCounter

                    progress.completedUnitCount += Int64(objects.count) * exportProgressUnitCountPerObject
                } catch let fetchError {
                    error = fetchError
                }
            }
        }

        if let closeError = encoder.close(), error == nil {
            error = closeError
        }

        return error
    }

    private func exportDatePredicate(startDate: Date, endDate: Date? = nil) -> NSPredicate {
        var predicate = NSPredicate(format: "date >= %@", startDate as NSDate)
        if let endDate = endDate {
            predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, NSPredicate(format: "date < %@", endDate as NSDate)])
        }
        return predicate
    }
}

// MARK: - Core Data (Bulk) - TEST ONLY

extension SettingsStore {
    public func addStoredSettings(settings: [StoredSettings], completion: @escaping (Error?) -> Void) {
        guard !settings.isEmpty else {
            completion(nil)
            return
        }

        dataAccessQueue.async {
            var error: Error?

            self.store.managedObjectContext.performAndWait {
                for setting in settings {
                    guard let data = self.encodeSettings(setting) else {
                        continue
                    }
                    let object = SettingsObject(context: self.store.managedObjectContext)
                    object.data = data
                    object.date = setting.date
                }
                error = self.store.save()
            }
            self.invalidateHistoryCache()

            guard error == nil else {
                completion(error)
                return
            }

            self.log.info("Added %d SettingsObjects", settings.count)
            self.delegate?.settingsStoreHasUpdatedSettingsData(self)
            completion(nil)
        }
    }

    public func addStoredSettings(settings: [StoredSettings]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) -> Void in
            addStoredSettings(settings: settings) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

// MARK: Historical queries

extension SettingsStore {
    public func getTargetRangeHistory(startDate: Date, endDate: Date) async throws -> [AbsoluteScheduleValue<ClosedRange<LoopQuantity>>] {
        // Get any changes during the period
        var settingsHistory = try await getStoredSettings(start: startDate, end: endDate)

        // Also need to get the one in effect before the start of the period
        if let firstSettings = try await getStoredSettings(end: startDate, limit: 1).first {
            settingsHistory.append(firstSettings)
        }

        guard !settingsHistory.isEmpty else {
            return []
        }

        // Order from oldest to newest
        settingsHistory.reverse()

        // Find all valid, non-repeat target schedules in settings
        var lastSchedule: GlucoseRangeSchedule? = nil
        let schedules: [(date: Date, schedule: GlucoseRangeSchedule)] = settingsHistory.compactMap { settings in
            if let schedule = settings.glucoseTargetRangeSchedule, schedule != lastSchedule {
                lastSchedule = schedule
                return (date: settings.date, schedule: schedule)
            } else {
                return nil
            }
        }

        var idx = schedules.startIndex
        var date = startDate
        var items = [AbsoluteScheduleValue<ClosedRange<LoopQuantity>>]()
        while date < endDate {
            let scheduleActiveEnd: Date
            if idx+1 < schedules.endIndex {
                scheduleActiveEnd = schedules[idx+1].date
            } else {
                scheduleActiveEnd = endDate
            }

            let schedule = schedules[idx].schedule

            let absoluteScheduleValues = schedule.truncatingBetween(start: date, end: scheduleActiveEnd)

            items.append(contentsOf: absoluteScheduleValues.map { entry in
                let quantityRange = entry.value.quantityRange(for: schedule.unit)
                return AbsoluteScheduleValue(startDate: entry.startDate, endDate: entry.endDate, value: quantityRange)
            })
            date = scheduleActiveEnd
            idx += 1
        }
        return items
    }

    public func getBasalHistory(startDate: Date, endDate: Date) async throws -> [AbsoluteScheduleValue<Double>] {
        // Get any settings changes during the period
        var settingsHistory = try await getStoredSettings(start: startDate, end: endDate)

        // Also need to get the one in effect before the start of the period
        if let firstSettings = try await getStoredSettings(end: startDate, limit: 1).first {
            settingsHistory.append(firstSettings)
        }

        guard !settingsHistory.isEmpty else {
            return []
        }

        // Order from oldest to newest
        settingsHistory.reverse()

        // Find all valid, non-repeat basal rate schedules in settings
        var lastSchedule: BasalRateSchedule? = nil
        let schedules: [(date: Date, schedule: BasalRateSchedule)] = settingsHistory.compactMap { settings in
            if let schedule = settings.basalRateSchedule, schedule != lastSchedule {
                lastSchedule = schedule
                return (date: settings.date, schedule: schedule)
            } else {
                return nil
            }
        }

        return BasalRateSchedule.generateTimeline(schedules: schedules, startDate: startDate, endDate: endDate)
    }


    public func getInsulinSensitivityHistory(startDate: Date, endDate: Date) async throws -> [AbsoluteScheduleValue<LoopQuantity>] {
        // Get any settings changes during the period
        var settingsHistory = try await getStoredSettings(start: startDate, end: endDate)

        // Also need to get the one in effect before the start of the period
        if let firstSettings = try await getStoredSettings(end: startDate, limit: 1).first {
            settingsHistory.append(firstSettings)
        }

        guard !settingsHistory.isEmpty else {
            return []
        }

        // Order from oldest to newest
        settingsHistory.reverse()

        // Find all valid, non-repeat insulin sensitivity schedules in settings
        var lastSchedule: InsulinSensitivitySchedule? = nil
        let schedules: [(date: Date, schedule: InsulinSensitivitySchedule)] = settingsHistory.compactMap { settings in
            if let schedule = settings.insulinSensitivitySchedule, schedule != lastSchedule {
                lastSchedule = schedule
                return (date: settings.date, schedule: schedule)
            } else {
                return nil
            }
        }

        var idx = schedules.startIndex
        var date = startDate
        var items = [AbsoluteScheduleValue<LoopQuantity>]()
        while date < endDate {
            let scheduleActiveEnd: Date
            if idx+1 < schedules.endIndex {
                scheduleActiveEnd = schedules[idx+1].date
            } else {
                scheduleActiveEnd = endDate
            }

            let schedule: InsulinSensitivitySchedule = schedules[idx].schedule

            let absoluteScheduleValues = schedule.truncatingBetween(start: date, end: scheduleActiveEnd).map {
                AbsoluteScheduleValue(
                    startDate: $0.startDate,
                    endDate: $0.endDate,
                    value: LoopQuantity(unit: schedule.unit, doubleValue: $0.value))
            }

            items.append(contentsOf: absoluteScheduleValues)
            date = scheduleActiveEnd
            idx += 1
        }

        return items
    }

    public func getCarbRatioHistory(startDate: Date, endDate: Date) async throws -> [AbsoluteScheduleValue<Double>] {
        // Get any settings changes during the period
        var settingsHistory = try await getStoredSettings(start: startDate, end: endDate)

        // Also need to get the one in effect before the start of the period
        if let firstSettings = try await getStoredSettings(end: startDate, limit: 1).first {
            settingsHistory.append(firstSettings)
        }

        guard !settingsHistory.isEmpty else {
            return []
        }

        // Order from oldest to newest
        settingsHistory.reverse()

        // Find all valid, non-repeat basal rate schedules in settings
        var lastSchedule: CarbRatioSchedule? = nil
        let schedules: [(date: Date, schedule: CarbRatioSchedule)] = settingsHistory.compactMap { settings in
            if let schedule = settings.carbRatioSchedule, schedule != lastSchedule {
                lastSchedule = schedule
                return (date: settings.date, schedule: schedule)
            } else {
                return nil
            }
        }

        guard !settingsHistory.isEmpty else {
            return []
        }

        var idx = schedules.startIndex
        var date = startDate
        var items = [AbsoluteScheduleValue<Double>]()
        while date < endDate {
            let scheduleActiveEnd: Date
            if idx+1 < schedules.endIndex {
                scheduleActiveEnd = schedules[idx+1].date
            } else {
                scheduleActiveEnd = endDate
            }

            let schedule = schedules[idx].schedule

            let absoluteScheduleValues = schedule.truncatingBetween(start: date, end: scheduleActiveEnd)

            items.append(contentsOf: absoluteScheduleValues)
            date = scheduleActiveEnd
            idx += 1
        }

        return items
    }

    public func getDosingLimits(at date: Date) async throws -> DosingLimits {
        // Get the one in effect before the given date. The underlying query already sorts by date descending.
        let settings = try await getStoredSettings(end: date, limit: 1).first
        return DosingLimits(
            suspendThreshold: settings?.suspendThreshold?.quantity,
            maxBolus: settings?.maximumBolus,
            maxBasalRate: settings?.maximumBasalRatePerHour)
    }
}

public struct DosingLimits {
    public var suspendThreshold: LoopQuantity?
    public var maxBolus: Double?
    public var maxBasalRate: Double?

    public init(suspendThreshold: LoopQuantity? = nil, maxBolus: Double? = nil, maxBasalRate: Double? = nil) {
        self.suspendThreshold = suspendThreshold
        self.maxBolus = maxBolus
        self.maxBasalRate = maxBasalRate
    }
}

