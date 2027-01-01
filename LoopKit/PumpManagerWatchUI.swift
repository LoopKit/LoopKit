//
//  PumpManagerWatchUI.swift
//  LoopKit
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

#if os(watchOS)
import SwiftUI

/// A pump that gives the watch a view of its own, as `PumpManagerUI` does on the phone. Its use today
/// is limited: a faulted pump that alarms until it is deactivated, so the watch can offer that even when
/// the fault alert was missed. The view acts through the pump manager; the watch shows it and does not
/// know what it does.
public protocol PumpManagerWatchUI: PumpManager {
    /// The pump's view for the watch. While the pump `isInoperable`, the watch shows it on its main
    /// screen without a tap, since it can be the only way to stop the pump's alarm.
    @MainActor func watchControlsView() -> AnyView
}
#endif
