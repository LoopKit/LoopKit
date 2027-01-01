//
//  InsulinTypeSelectionView.swift
//  LoopKitUI
//
//  Created by Pete Schwamb on 1/13/26.
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import SwiftUI
import LoopKit

/// The pump "Insulin Type" screen. Each pump plugin supplies the insulin types it supports.
public struct InsulinTypeSelectionView: View {

    public enum Context {
        /// Pump setup or replacement. Presented modally (in its own navigation stack) over the setup flow:
        /// Done/Cancel in the toolbar, and saving applies the selection right away.
        case setup
        /// A pump in use. Pushed from the pump settings: back navigation only, and saving asks for confirmation first.
        case activePump
    }

    @Environment(\.dismiss) private var dismiss

    @State private var insulinType: InsulinType?
    @State private var showingConfirmation = false

    private let originalInsulinType: InsulinType?
    private let supportedInsulinTypes: [InsulinType]
    private let context: Context
    private let didConfirm: (InsulinType) -> Void
    private let didCancel: (() -> Void)?

    public init(
        initialValue: InsulinType?,
        supportedInsulinTypes: [InsulinType],
        context: Context,
        didConfirm: @escaping (InsulinType) -> Void,
        didCancel: (() -> Void)? = nil
    ) {
        self._insulinType = State(initialValue: initialValue)
        self.originalInsulinType = initialValue
        self.supportedInsulinTypes = supportedInsulinTypes
        self.context = context
        self.didConfirm = didConfirm
        self.didCancel = didCancel
    }

    private var canSave: Bool {
        insulinType != nil && insulinType != originalInsulinType
    }

    private var descriptionText: String {
        switch context {
        case .setup:
            LocalizedString("Select the type of insulin you are using in this pump.", comment: "Description on the insulin type screen during pump setup")
        case .activePump:
            LocalizedString("Select the type of insulin you are using with your current pump session.", comment: "Description on the insulin type screen for an active pump")
        }
    }

    public var body: some View {
        List {
            Section {
                Text(descriptionText)
                    .font(.subheadline)
            }
            Section {
                InsulinTypeChooser(insulinType: $insulinType, supportedInsulinTypes: supportedInsulinTypes)
                    .listRowSeparator(.hidden)
            }
            .buttonStyle(PlainButtonStyle()) // Disable row highlighting on selection
        }
        .insetGroupedListStyle()
        .actionAreaInset {
            Button(action: saveTapped) {
                Text(LocalizedString("Save", comment: "Text for save button"))
                    .actionButtonStyle(canSave ? .primary : .deactivated)
            }
            .disabled(!canSave)
        }
        .toolbar {
            if context == .setup {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if insulinType != originalInsulinType {
                        Button(LocalizedString("Cancel", comment: "Cancel button title")) {
                            didCancel?()
                            dismiss()
                        }
                    } else {
                        Button(LocalizedString("Done", comment: "Done button title")) {
                            dismiss()
                        }
                    }
                }
            }
        }
        .navigationTitle(LocalizedString("Insulin Type", comment: "Title of insulin selection screen"))
        .navigationBarTitleDisplayMode(.large)
        .alert(Text(LocalizedString("Change Insulin Type?", comment: "Alert title for confirming an insulin type change")), isPresented: $showingConfirmation) {
            Button {
                confirm()
            } label: {
                Text(LocalizedString("Yes, Change Insulin", comment: "Button confirming an insulin type change"))
            }
            .keyboardShortcut(.defaultAction) // The alert's bold, preferred action
            Button(role: .cancel) {} label: {
                Text(LocalizedString("Cancel", comment: "Cancel button title"))
            }
        } message: {
            Text(LocalizedString("Are you sure you want to change your insulin type?\n\nChanging your insulin type during an active pump session only affects insulin delivered after the change. It does not apply to any insulin already delivered.", comment: "Alert message for confirming an insulin type change"))
        }
    }

    private func saveTapped() {
        switch context {
        case .setup:
            confirm()
        case .activePump:
            showingConfirmation = true
        }
    }

    private func confirm() {
        guard let insulinType else { return }
        didConfirm(insulinType)
        dismiss()
    }
}

#Preview("Active pump") {
    NavigationStack {
        InsulinTypeSelectionView(initialValue: .humalog, supportedInsulinTypes: [.novolog, .humalog, .fiasp, .lyumjev], context: .activePump) { _ in }
    }
}

#Preview("Setup") {
    NavigationStack {
        InsulinTypeSelectionView(initialValue: nil, supportedInsulinTypes: [.novolog, .humalog, .fiasp, .lyumjev], context: .setup) { _ in }
    }
}
