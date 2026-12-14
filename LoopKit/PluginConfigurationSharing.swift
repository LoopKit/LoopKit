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

/// A device manager or service that can export what another controller needs and be built from
/// such an export. Plugins that cannot simply don't conform; callers find it by conditional cast.
public protocol PluginConfigurationSharing: Pluggable {
    /// Export for another host. The plugin leaves out what is local to this host.
    func exportConfiguration() -> SharedPluginConfiguration

    /// Build this plugin from another host's export ("passed the configuration"), with the
    /// `localState` it left on this host before.
    init?(adopting configuration: SharedPluginConfiguration, localState: [String: Any]?)

    /// What this plugin keeps on this host only (for a device, its Bluetooth handle for example):
    /// never in the export, and it should outlive this instance. The host keeps the latest
    /// value per `pluginIdentifier` (an export's `managerIdentifier`) and passes it to the next
    /// `init(adopting:localState:)`. Default: nil.
    var localState: [String: Any]? { get }

    /// Whether the user wants this plugin's configuration shared with another host (for example a
    /// watch reading a CGM itself). The host exports only while it is true. Default: true.
    var isConfigurationSharingEnabled: Bool { get }
}

public extension PluginConfigurationSharing {
    var localState: [String: Any]? { nil }
    var isConfigurationSharingEnabled: Bool { true }
}
