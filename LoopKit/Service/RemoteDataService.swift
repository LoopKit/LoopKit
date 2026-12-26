//
//  RemoteDataService.swift
//  LoopKit
//
//  Created by Darin Krauss on 5/21/19.
//  Copyright © 2019 LoopKit Authors. All rights reserved.
//

/**
 Protocol for a remote data service.
*/

import Foundation

public protocol RemoteDataServiceDelegate: AnyObject {
    func fetchDeviceLogs(startDate: Date, endDate: Date) async throws -> [StoredDeviceLogEntry]
    func getBasalHistory(startDate: Date, endDate: Date) async throws -> [AbsoluteScheduleValue<Double>]
    func automationHistory(from start: Date, to end: Date) async throws -> [AbsoluteScheduleValue<Bool>]

    // A service uses these to judge a remote command against the treatments recorded on this device.

    /// Boluses that ended at or after `start`
    func getBoluses(start: Date) async throws -> [DoseEntry]
    /// Carb entries dated at or after `start`
    func getCarbEntries(start: Date) async throws -> [StoredCarbEntry]
    /// The bolus the pump reports as in progress, if any
    func bolusInProgress() async throws -> DoseEntry?
}

extension RemoteDataServiceDelegate {
    public func getBoluses(start: Date) async throws -> [DoseEntry] {
        throw RemoteActionUnsupportedError()
    }

    public func getCarbEntries(start: Date) async throws -> [StoredCarbEntry] {
        throw RemoteActionUnsupportedError()
    }

    public func bolusInProgress() async throws -> DoseEntry? {
        throw RemoteActionUnsupportedError()
    }
}

public protocol RemoteDataService: Service {

    var remoteDataServiceDelegate: RemoteDataServiceDelegate? { get set }


    /// The maximum number of alert data to upload to the remote data service at one time.
    var alertDataLimit: Int? { get }

    /**
     Upload alert data to the remote data service.

     - Parameter stored: The stored alert data to upload.
     - Parameter completion: The completion function to call with any success or failure.
     */
    func uploadAlertData(_ stored: [SyncAlertObject]) async throws

    /// The maximum number of carb data to upload to the remote data service at one time.
    var carbDataLimit: Int? { get }

    /**
     Upload carb data to the remote data service.

     - Parameter created: The created carb data to upload.
     - Parameter updated: The updated carb data to upload.
     - Parameter deleted: The deleted carb data to upload.
     - Parameter completion: The completion function to call with any success or failure.
     */
    func uploadCarbData(created: [SyncCarbObject], updated: [SyncCarbObject], deleted: [SyncCarbObject]) async throws

    /**
     Upload overrides to the remote data service.

     - Parameter updated: The updated or new overrides to upload.
     - Parameter deleted: The deleted overrides to upload.
     - Parameter completion: The completion function to call with any success or failure.
     */
    func uploadTemporaryOverrideData(updated: [TemporaryScheduleOverride], deleted: [TemporaryScheduleOverride]) async throws

    /// The maximum number of dose data to upload to the remote data service at one time.
    var doseDataLimit: Int? { get }

    /**
     Upload dose data to the remote data service.

     - Parameter created: The created dose data to upload.
     - Parameter deleted: The deleted dose data to upload.
     - Parameter completion: The completion function to call with any success or failure.
     */
    func uploadDoseData(created: [DoseEntry], deleted: [DoseEntry]) async throws

    /// The maximum number of dosing decision data to upload to the remote data service at one time.
    var dosingDecisionDataLimit: Int? { get }

    /**
     Upload dosing decision data to the remote data service.

     - Parameter stored: The stored dosing decision data to upload.
     - Parameter completion: The completion function to call with any success or failure.
     */
    func uploadDosingDecisionData(_ stored: [StoredDosingDecision]) async throws

    /// The maximum number of glucose data to upload to the remote data service at one time.
    var glucoseDataLimit: Int? { get }

    /**
     Upload glucose data to the remote data service.

     - Parameter stored: The stored glucose data to upload.
     - Parameter completion: The completion function to call with any success or failure.
     */
    func uploadGlucoseData(_ stored: [StoredGlucoseSample]) async throws

    /// The maximum number of pump event data to upload to the remote data service at one time.
    var pumpEventDataLimit: Int? { get }

    /**
     Upload pump event data to the remote data service.

     - Parameter stored: The stored pump event data to upload.
     - Parameter completion: The completion function to call with any success or failure.
     */
    func uploadPumpEventData(_ stored: [PersistedPumpEvent]) async throws

    /// The maximum number of settings data to upload to the remote data service at one time.
    var settingsDataLimit: Int? { get }

    /**
     Upload settings data to the remote data service.

     - Parameter stored: The stored settings data to upload.
     - Parameter completion: The completion function to call with any success or failure.
     */
    func uploadSettingsData(_ stored: [StoredSettings]) async throws

    /**
     Upload cgm event data to the remote data service.

     - Parameter stored: The stored alert data to upload.
     - Parameter completion: The completion function to call with any success or failure.
     */
    func uploadCgmEventData(_ stored: [PersistedCgmEvent]) async throws

    var exerciseDataLimit: Int? { get }

    /// Called only when the user has turned on exercise data sharing. Deleted workouts are identified by their HealthKit UUID.
    func uploadExerciseData(added: [StoredWorkout], deleted: [UUID]) async throws

    /// Nil if the service doesn't upload health samples; Loop then doesn't query them for it.
    var healthSampleDataLimit: Int? { get }

    /// Called only when the user has turned on exercise data sharing and healthSampleDataLimit is set, once per kind with changes.
    func uploadHealthSamples(kind: StoredHealthSample.Kind, added: [StoredHealthSample], deleted: [UUID]) async throws

    /// What this service does with exercise data, shown with the exercise data setting. Nil if it doesn't use it.
    var exerciseDataDescription: String? { get }

    /**
     Handle a push notification
     - Parameter notification: The push notification dictionary
     */
    func remoteNotificationWasReceived(_ notification: [String: AnyObject]) async throws
}

public extension RemoteDataService {
    var alertDataLimit: Int? { return nil }
    var carbDataLimit: Int? { return nil }
    var doseDataLimit: Int? { return nil }
    var dosingDecisionDataLimit: Int? { return nil }
    var glucoseDataLimit: Int? { return nil }
    var pumpEventDataLimit: Int? { return nil }
    var settingsDataLimit: Int? { return nil }
    var exerciseDataLimit: Int? { return nil }

    func uploadExerciseData(added: [StoredWorkout], deleted: [UUID]) async throws {}

    var healthSampleDataLimit: Int? { return nil }

    func uploadHealthSamples(kind: StoredHealthSample.Kind, added: [StoredHealthSample], deleted: [UUID]) async throws {}

    var exerciseDataDescription: String? { return nil }
}
