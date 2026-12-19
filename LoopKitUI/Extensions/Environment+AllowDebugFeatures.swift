//
//  Environment+AllowDebugFeatures.swift
//  LoopKitUI
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import SwiftUI

private struct AllowDebugFeaturesKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// Whether the host is a debug build that may show test tools; a property of the
    /// host's build, so any plugin view reads it the same way. `false` by default.
    var allowDebugFeatures: Bool {
        get { self[AllowDebugFeaturesKey.self] }
        set { self[AllowDebugFeaturesKey.self] = newValue }
    }
}
