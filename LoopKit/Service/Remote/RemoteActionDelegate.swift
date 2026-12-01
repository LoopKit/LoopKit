//
//  RemoteActionDelegate.swift
//  LoopKit
//
//  Created by Bill Gestrich on 3/19/23.
//  Copyright © 2023 LoopKit Authors. All rights reserved.
//

import Foundation

public protocol RemoteActionDelegate: AnyObject {
    func enactRemoteOverride(name: String, durationTime: TimeInterval?, remoteAddress: String) async throws
    func cancelRemoteOverride() async throws
    func deliverRemoteCarbs(amountInGrams: Double, absorptionTime: TimeInterval?, foodType: String?, startDate: Date?) async throws
    func deliverRemoteBolus(amountInUnits: Double, decisionId: UUID?) async throws
    /// Delivers a bolus for a remote command; the request is kept in the dose's metadata.
    func deliverRemoteBolus(amountInUnits: Double, decisionId: UUID?, request: DoseMetadata.RemoteRequest?) async throws

    /// The remote actions this app performs. A service can upload this so a caregiver's app offers only these.
    var supportedRemoteActions: Set<RemoteActionKind> { get }

    // The profile actions refuse a change made from an outdated copy: `expectedFingerprint` is the fingerprint of the
    // profile, or of the scheduled switch list, the caregiver saw (`TherapyProfile.fingerprint(unit:)` and
    // `ScheduledProfileSwitches.fingerprint(_:)`). A service uploads these fingerprints with the profiles so a
    // caregiver's app sends back the value it was shown. `request` says who sent the command.

    /// Activates the profile named `name` when it matches `expectedFingerprint`.
    func switchRemoteTherapyProfile(name: String, expectedFingerprint: String, request: DoseMetadata.RemoteRequest?) async throws
    /// Creates `profile` when `originalName` is nil, else updates that profile. An update requires an
    /// `expectedFingerprint` and throws `TherapyProfileError.fingerprintRequired` without one.
    func saveRemoteTherapyProfile(_ profile: TherapyProfile, originalName: String?, expectedFingerprint: String?, request: DoseMetadata.RemoteRequest?) async throws
    /// Deletes the profile named `name` when it matches `expectedFingerprint`.
    func deleteRemoteTherapyProfile(name: String, expectedFingerprint: String, request: DoseMetadata.RemoteRequest?) async throws
    /// Replaces the scheduled profile switches when the current list matches `expectedFingerprint`.
    func saveRemoteScheduledProfileSwitches(_ entries: [ScheduledProfileSwitch], expectedFingerprint: String, request: DoseMetadata.RemoteRequest?) async throws
}

extension RemoteActionDelegate {
    public func deliverRemoteBolus(amountInUnits: Double, decisionId: UUID?, request: DoseMetadata.RemoteRequest?) async throws {
        try await deliverRemoteBolus(amountInUnits: amountInUnits, decisionId: decisionId)
    }

    public var supportedRemoteActions: Set<RemoteActionKind> {
        [.override, .cancelOverride, .carbs, .bolus]
    }

    public func switchRemoteTherapyProfile(name: String, expectedFingerprint: String, request: DoseMetadata.RemoteRequest?) async throws {
        throw RemoteActionUnsupportedError()
    }

    public func saveRemoteTherapyProfile(_ profile: TherapyProfile, originalName: String?, expectedFingerprint: String?, request: DoseMetadata.RemoteRequest?) async throws {
        throw RemoteActionUnsupportedError()
    }

    public func deleteRemoteTherapyProfile(name: String, expectedFingerprint: String, request: DoseMetadata.RemoteRequest?) async throws {
        throw RemoteActionUnsupportedError()
    }

    public func saveRemoteScheduledProfileSwitches(_ entries: [ScheduledProfileSwitch], expectedFingerprint: String, request: DoseMetadata.RemoteRequest?) async throws {
        throw RemoteActionUnsupportedError()
    }
}

/// A remote action this app does not perform.
public struct RemoteActionUnsupportedError: LocalizedError {
    public init() {}

    public var errorDescription: String? {
        LocalizedString("This remote command is not supported by this app", comment: "Error when a remote command has no implementation in the host app")
    }
}

/// The kinds of remote action a `RemoteActionDelegate` can perform.
public struct RemoteActionKind: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let override = RemoteActionKind(rawValue: "override")
    public static let cancelOverride = RemoteActionKind(rawValue: "cancel-override")
    public static let carbs = RemoteActionKind(rawValue: "carbs")
    public static let bolus = RemoteActionKind(rawValue: "bolus")
    public static let profileSwitch = RemoteActionKind(rawValue: "profile-switch")
    public static let profileSave = RemoteActionKind(rawValue: "profile-save")
    public static let profileDelete = RemoteActionKind(rawValue: "profile-delete")
    public static let scheduledSwitchesSave = RemoteActionKind(rawValue: "profile-scheduled-switches-save")

    /// The profile actions.
    public static let profileActions: Set<RemoteActionKind> = [.profileSwitch, .profileSave, .profileDelete, .scheduledSwitchesSave]
}
