//
//  SmartwatchManagerUI.swift
//  LoopKitUI
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import SwiftUI
import UIKit
import LoopKit

public struct SmartwatchManagerDescriptor {
    public let identifier: String
    public let localizedTitle: String
    /// The watches the plugin supports, or other details shown under the title in the picker
    public let subtitle: String?
    public let manufacturer: String?
    public let image: UIImage?

    public init(
        identifier: String,
        localizedTitle: String,
        subtitle: String? = nil,
        manufacturer: String?,
        image: UIImage?
    ) {
        self.identifier = identifier
        self.localizedTitle = localizedTitle
        self.subtitle = subtitle
        self.manufacturer = manufacturer
        self.image = image
    }
}

/// What a watch plugin's setup and settings views get from the host. A struct, so
/// a new value doesn't change the view functions' signatures.
public struct SmartwatchManagerUIContext {
    /// The provider of Bluetooth functionality.
    public let bluetoothProvider: BluetoothProvider
    /// The glucose units to use for display.
    public let displayGlucosePreference: DisplayGlucosePreference
    /// The color palette to use for any UI.
    public let colorPalette: LoopUIColorPalette
    /// Whether the host is a debug build that may show test tools.
    public let allowDebugFeatures: Bool

    public init(
        bluetoothProvider: BluetoothProvider,
        displayGlucosePreference: DisplayGlucosePreference,
        colorPalette: LoopUIColorPalette,
        allowDebugFeatures: Bool
    ) {
        self.bluetoothProvider = bluetoothProvider
        self.displayGlucosePreference = displayGlucosePreference
        self.colorPalette = colorPalette
        self.allowDebugFeatures = allowDebugFeatures
    }
}

/// A watch plugin's UI: SwiftUI views the host shows in its own navigation. The
/// host owns the navigation stack; the plugin pushes its own screens inside it.
///
/// The plugin reads the display unit from its delegate after `hostDataDidChange`
/// with `.settings`, so the UI protocol doesn't observe unit changes separately.
public protocol SmartwatchManagerUI: SmartwatchManager, DeviceManagerUI {
    /// The view that sets up a new watch manager, shown in the host's navigation.
    ///
    /// - Parameters:
    ///   - context: What the host offers the plugin's UI.
    ///   - didCreate: Call once, with the manager, when it exists. The host then
    ///     keeps it and sets itself as its delegate.
    ///   - onDismiss: Call when the user is done, whether or not a manager was
    ///     created. The host then closes the view.
    @MainActor
    static func setupView(
        context: SmartwatchManagerUIContext,
        didCreate: @escaping (SmartwatchManagerUI) -> Void,
        onDismiss: @escaping () -> Void
    ) -> AnyView

    /// The settings of this watch manager, shown in the host's navigation.
    ///
    /// - Parameters:
    ///   - context: What the host offers the plugin's UI.
    ///   - onDismiss: Call when the user is done. The host then closes the view.
    ///     Deleting the manager goes through `delete()`, not this.
    @MainActor
    func settingsView(context: SmartwatchManagerUIContext, onDismiss: @escaping () -> Void) -> AnyView
}
