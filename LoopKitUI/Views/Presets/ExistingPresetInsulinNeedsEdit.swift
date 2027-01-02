//
//  ExistingPresetInsulinNeedsEdit.swift
//  Loop
//
//  Created by Pete Schwamb on 4/18/25.
//  Copyright © 2025 LoopKit Authors. All rights reserved.
//

import SwiftUI
import LoopKit

struct ExistingPresetInsulinNeedsEdit: View {
    @Environment(\.dismiss) private var dismiss

    var guardrail: Guardrail<LoopQuantity>
    @Binding var scaleFactor: Double
    @State var editedScale: Double
    var presetUsesScheduledRange: Bool = false
    
    let impactForInsulinMultiplier: (Double) -> TherapySettings.InsulinMultiplierImpact

    init(insulinScaleFactor: Binding<Double>, presetUsesScheduledRange: Bool, impactForInsulinMultiplier: @escaping (Double) -> TherapySettings.InsulinMultiplierImpact) {
        _scaleFactor = insulinScaleFactor
        editedScale = insulinScaleFactor.wrappedValue
        guardrail = Guardrail.presetInsulinNeeds
        self.presetUsesScheduledRange = presetUsesScheduledRange
        self.impactForInsulinMultiplier = impactForInsulinMultiplier
    }

    var body: some View {
        CardSectionScrollView {
            CardSection {
                InsulinScaleAdjustView(insulinMultiplier: $editedScale, guardrail: Guardrail.presetInsulinNeeds, impactForInsulinMultiplier: impactForInsulinMultiplier)
            }
        } actionArea: {
            if let crossedThreshold {
                WarningView(
                    title: crossedThreshold.insulinNeedsScaleWarningTitle,
                    caption: crossedThreshold.insulinNeedsScaleWarningCaption,
                    severity: crossedThreshold.severity
                )
            } else if presetUsesScheduledRange && editedScale == 1 {
                NoticeView(
                    title: Text(LocalizedString("Adjust Overall Insulin Needs", comment: "")),
                    caption: Text(LocalizedString("With correction range set to using your scheduled range, overall insulin needs adjustment is required.", comment: ""))
                )
            }
            actionButton
        }
        .navigationBarBackButtonHidden(editedScale != scaleFactor)
        .navigationBarItems(
            trailing: cancelButton
        )
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(LocalizedString("Edit Preset", comment: ""))
    }

    private var cancelButton: some View {
        Group {
            if editedScale != scaleFactor {
                Button(LocalizedString("Cancel", comment: "")) {
                    dismiss()
                }
                .foregroundColor(.blue)
            }
        }
    }


    private var actionButton: some View {
        Button(LocalizedString("Save", comment: "")) {
            scaleFactor = editedScale
            dismiss()
        }
        .disabled(editedScale == scaleFactor || (editedScale == 1 && presetUsesScheduledRange))
        .buttonStyle(ActionButtonStyle(.primary))
    }

    var crossedThreshold: SafetyClassification.Threshold? {
        switch guardrail.classification(for: LoopQuantity(unit: .percent, doubleValue: editedScale * 100)) {
        case .withinRecommendedRange:
            return nil
        case .outsideRecommendedRange(let threshold):
            return threshold
        }
    }
}
