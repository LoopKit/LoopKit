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

/// A watch plugin's UI: SwiftUI views the host shows in its own navigation. The
/// host owns the navigation stack; the plugin pushes its own screens inside it.
///
/// **What the host provides** in the views' environment, as for LoopKitUI's own
/// screens:
/// - `\.dismissAction`: closes the view; call it when the user is done.
/// - `\.colorPalette`, and `\.guidanceColors`, `\.glucoseTintColor`,
///   `\.carbTintColor` and `\.insulinTintColor`.
/// - `DisplayGlucosePreference` as an environment object, which follows unit
///   changes while the view is shown.
/// - `\.allowDebugFeatures`: whether the host is a debug build that may show test
///   tools.
///
/// The plugin reads the display unit for what it sends to the watch from its
/// delegate after `hostDataDidChange` with `.settings`.
public protocol SmartwatchManagerUI: SmartwatchManager, DeviceManagerUI {
    /// The view that sets up a new watch manager.
    ///
    /// - Parameter didCreate: Call once, with the manager, when it exists. The host
    ///   then keeps it and sets itself as its delegate.
    @MainActor
    static func setupView(didCreate: @escaping (SmartwatchManagerUI) -> Void) -> AnyView

    /// The settings of this watch manager. Deleting the manager goes through
    /// `delete()`, not `\.dismissAction`.
    @MainActor
    func settingsView() -> AnyView
}
