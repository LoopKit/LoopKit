//
//  DeviceManager.swift
//  LoopKit
//
//  Copyright © 2018 LoopKit Authors. All rights reserved.
//

import Foundation
import UserNotifications

public protocol DeviceManagerDelegate: AlertIssuer, PersistedAlertStore {
    /// Called from any thread, and not awaited, so a manager can log from anywhere. The delegate keeps
    /// entries in the order it receives them.
    func deviceManager(_ manager: DeviceManager, logEventForDeviceIdentifier deviceIdentifier: String?, type: DeviceLogEntryType, message: String, completion: ((Error?) -> Void)?)

    /// An `ExclusiveDeviceControl` device's link is up and the device has answered. Optional.
    func deviceManagerControlDidBecomeReady(_ manager: DeviceManager) async

    /// Records an event with the app's analytics services. Called from any thread, and not awaited.
    func deviceManager(_ manager: DeviceManager, recordAnalyticsEvent name: String, properties: [AnyHashable: Any]?)
}

public extension DeviceManagerDelegate {
    func deviceManager(_ manager: DeviceManager, recordAnalyticsEvent name: String, properties: [AnyHashable: Any]?) {}
}

public protocol DeviceManager: CustomDebugStringConvertible, AlertResponder, AlertSoundVendor, Pluggable {
    typealias RawStateValue = [String: Any]
    
    /// A title describing this manager
    var localizedTitle: String { get }

    /// Initializes the manager with its previously-saved state
    ///
    /// Return nil if the saved state is invalid to prevent restoration
    ///
    /// - Parameter rawState: The last state
    init?(rawState: RawStateValue)

    /// The current, serializable state of the manager
    var rawState: RawStateValue { get }

    /// Is the device manager onboarded and ready for use?
    var isOnboarded: Bool { get }
    
    /// Is the device in a state of signal loss (prolonged communication loss)
    var inSignalLoss: Bool { get }
    
    /// Is the device inoperable (e.g., in a failure state, expired, etc.)
    var isInoperable: Bool { get }

    /// Why the device is inoperable, rendered by the kit for display (e.g. its fault alarm's
    /// title). Default: nil.
    var localizedInoperableDescription: String? { get }
}

public extension DeviceManager {
    var localizedInoperableDescription: String? { nil }
}

// MARK: - Sharing a device with another controller

/// What another controller needs to use a device, plus a header the host can read.
public struct SharedDeviceConfiguration: RawRepresentable {
    public typealias RawValue = [String: Any]

    /// Which plugin builds from it: the exporting manager's `pluginIdentifier`.
    public let managerIdentifier: String
    /// When it was true.
    public let asOf: Date
    /// Pumps: the last known delivered total at `asOf`.
    public let deliveredUnits: Double?
    /// Opaque: only the kit reads it.
    public let state: [String: Any]

    public init(managerIdentifier: String, asOf: Date, deliveredUnits: Double? = nil, state: [String: Any]) {
        self.managerIdentifier = managerIdentifier
        self.asOf = asOf
        self.deliveredUnits = deliveredUnits
        self.state = state
    }

    public init?(rawValue: RawValue) {
        guard let managerIdentifier = rawValue["managerIdentifier"] as? String,
              let asOf = rawValue["asOf"] as? Date,
              let state = rawValue["state"] as? [String: Any] else {
            return nil
        }
        self.init(managerIdentifier: managerIdentifier, asOf: asOf,
                  deliveredUnits: rawValue["deliveredUnits"] as? Double, state: state)
    }

    public var rawValue: RawValue {
        var raw: RawValue = ["managerIdentifier": managerIdentifier, "asOf": asOf, "state": state]
        raw["deliveredUnits"] = deliveredUnits
        return raw
    }
}

/// A device manager that can export what another controller needs and be built from such an
/// export. Managers that cannot simply don't conform; callers find it by conditional cast.
public protocol DeviceConfigurationSharing: DeviceManager {
    /// Export for another controller. The kit leaves out what is local to this controller.
    func exportConfiguration() -> SharedDeviceConfiguration

    /// Build a manager from another controller's export ("passed the configuration"), with the
    /// `localState` an earlier manager of this plugin left here.
    init?(adopting configuration: SharedDeviceConfiguration, localState: [String: Any]?)

    /// What this controller learned about the device that is its own (for example its Bluetooth
    /// handle): never in the export, and it should outlive this manager. The host keeps the latest
    /// value per `pluginIdentifier` (an export's `managerIdentifier`) and passes it to the next
    /// `init(adopting:localState:)`. Default: nil.
    var localState: [String: Any]? { get }

    /// Whether the user wants this device shared with another controller (for example a watch reading
    /// a CGM itself). The host exports only while it is true. Default: true.
    var isConfigurationSharingEnabled: Bool { get }
}

public extension DeviceConfigurationSharing {
    var localState: [String: Any]? { nil }
    var isConfigurationSharingEnabled: Bool { true }
}

/// A device several controllers use at once (for example a CGM a phone and a watch both read). The
/// controller that set it up can change its configuration at any time, and the others follow.
public protocol ShareableDeviceControl: DeviceConfigurationSharing, DeviceManager {
    /// The export this manager was built from changed (for example a new sensor or pairing code). Take
    /// it on in place, keeping this manager and what it holds open (such as its Bluetooth central).
    /// The host calls it only on a manager built with `init(adopting:localState:)`, with an export
    /// whose `managerIdentifier` is this manager's `pluginIdentifier`.
    func adoptConfiguration(_ configuration: SharedDeviceConfiguration)
}

/// What a controller that held an exclusive device tells the one that released it: facts about the
/// device at a moment (for example a fault, its delivered total, its alerts and times). Never keys
/// or pairing: the controller that released the device kept its own.
public struct DeviceStateReport: RawRepresentable {
    public typealias RawValue = [String: Any]

    /// Which plugin reads it: the reporter's `pluginIdentifier`.
    public let managerIdentifier: String
    /// When it was true.
    public let asOf: Date
    /// Opaque: only the kit reads it.
    public let state: [String: Any]

    public init(managerIdentifier: String, asOf: Date, state: [String: Any]) {
        self.managerIdentifier = managerIdentifier
        self.asOf = asOf
        self.state = state
    }

    public init?(rawValue: RawValue) {
        guard let managerIdentifier = rawValue["managerIdentifier"] as? String,
              let asOf = rawValue["asOf"] as? Date,
              let state = rawValue["state"] as? [String: Any] else {
            return nil
        }
        self.init(managerIdentifier: managerIdentifier, asOf: asOf, state: state)
    }

    public var rawValue: RawValue {
        ["managerIdentifier": managerIdentifier, "asOf": asOf, "state": state]
    }
}

/// A device whose hardware allows one controller at a time. Release, take and readiness say
/// nothing about who the controllers are; that is the host's business.
public protocol ExclusiveDeviceControl: DeviceConfigurationSharing {
    /// True while control is released. Persisted by the kit, so a relaunch does not take it back.
    var isControlReleased: Bool { get }

    /// Stop bidding for the device; keep keys and pairing.
    func releaseControl()

    /// Connect, and keep reacquiring however the kit sees fit until ready or released. Readiness
    /// follows through `DeviceManagerDelegate.deviceManagerControlDidBecomeReady(_:)`.
    func takeControl()

    /// The link is up and the device has answered. Default: true.
    var isControlReady: Bool { get }

    /// When this controller found, on reaching the device, that another controller has used it since
    /// its own last contact. The kit then stops: it sends the device nothing until `takeControl()`.
    /// Nil when it has not, and after a take. Default: nil.
    var otherControllerDetectedAt: Date? { get }

    /// Whether taking control with this export and local state means finding the device first
    /// (the host may need to keep its screen or radio awake). Default: false.
    static func takeControlNeedsSearch(adopting configuration: SharedDeviceConfiguration, localState: [String: Any]?) -> Bool

    /// False while this manager has no device to control (for example a patch pump between
    /// patches): nothing to hand to another controller, and nothing to take back. Default: true.
    var hasDevice: Bool { get }

    /// What this controller knows of the device while it holds it, for the controller that released
    /// it. The kit leaves out keys, pairing and what is local to this controller.
    func exportStateReport() -> DeviceStateReport

    /// Another controller held the device while control was released here, and this is its latest
    /// report. Bring this manager up to date from it in place, keeping what is this controller's own
    /// (its keys, its pairing, its Bluetooth handle). Nothing is booked from it: the other
    /// controller's records carry its delivery. A report without a device leaves this manager
    /// without one (`hasDevice` false). The host calls it only while control is released, with a
    /// report whose `managerIdentifier` is this manager's `pluginIdentifier`.
    func syncDeviceState(from report: DeviceStateReport) async
}

public extension ExclusiveDeviceControl {
    var isControlReady: Bool { true }
    var otherControllerDetectedAt: Date? { nil }
    var hasDevice: Bool { true }
    static func takeControlNeedsSearch(adopting configuration: SharedDeviceConfiguration, localState: [String: Any]?) -> Bool { false }
}

public extension DeviceManagerDelegate {
    func deviceManagerControlDidBecomeReady(_ manager: DeviceManager) async {}
}
