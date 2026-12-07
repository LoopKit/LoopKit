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

/// A device several controllers use at once (for example a CGM a phone and a watch both read). The
/// controller that set it up can change its configuration at any time, and the others follow.
public protocol ShareableDeviceControl: PluginConfigurationSharing, DeviceManager {
    /// The export this manager was built from changed (for example a new sensor or pairing code). Take
    /// it on in place, keeping this manager and what it holds open (such as its Bluetooth central).
    /// The host calls it only on a manager built with `init(adopting:localState:)`, with an export
    /// whose `managerIdentifier` is this manager's `pluginIdentifier`.
    func adoptConfiguration(_ configuration: SharedPluginConfiguration)
}

/// A device whose hardware allows one controller at a time. Release, take and readiness say
/// nothing about who the controllers are; that is the host's business.
public protocol ExclusiveDeviceControl: PluginConfigurationSharing, DeviceManager {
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
    static func takeControlNeedsSearch(adopting configuration: SharedPluginConfiguration, localState: [String: Any]?) -> Bool
}

public extension ExclusiveDeviceControl {
    var isControlReady: Bool { true }
    var otherControllerDetectedAt: Date? { nil }
    static func takeControlNeedsSearch(adopting configuration: SharedPluginConfiguration, localState: [String: Any]?) -> Bool { false }
}

public extension DeviceManagerDelegate {
    func deviceManagerControlDidBecomeReady(_ manager: DeviceManager) async {}
}
