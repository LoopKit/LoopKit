//
//  PluginConfigurationSharing.swift
//  LoopKit
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import Foundation

/// What another controller needs to use a device or service, plus a header the host can read.
public struct SharedPluginConfiguration: RawRepresentable {
    public typealias RawValue = [String: Any]

    /// Which plugin builds from it: the exporter's `pluginIdentifier`.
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

/// A device manager or service that can export what another controller needs and be built from
/// such an export. Plugins that cannot simply don't conform; callers find it by conditional cast.
public protocol PluginConfigurationSharing: Pluggable {
    /// Export for another controller. The kit leaves out what is local to this controller.
    func exportConfiguration() -> SharedPluginConfiguration

    /// Build a manager from another controller's export ("passed the configuration"), with the
    /// `localState` an earlier manager of this plugin left here.
    init?(adopting configuration: SharedPluginConfiguration, localState: [String: Any]?)

    /// What this controller learned about the device that is its own (for example its Bluetooth
    /// handle): never in the export, and it should outlive this manager. The host keeps the latest
    /// value per `pluginIdentifier` (an export's `managerIdentifier`) and passes it to the next
    /// `init(adopting:localState:)`. Default: nil.
    var localState: [String: Any]? { get }

    /// Whether the user wants this device shared with another controller (for example a watch reading
    /// a CGM itself). The host exports only while it is true. Default: true.
    var isConfigurationSharingEnabled: Bool { get }
}

public extension PluginConfigurationSharing {
    var localState: [String: Any]? { nil }
    var isConfigurationSharingEnabled: Bool { true }
}
