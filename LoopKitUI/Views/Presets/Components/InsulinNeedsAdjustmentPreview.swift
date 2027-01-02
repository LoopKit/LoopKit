//
//  InsulinNeedsAdjustmentPreview.swift
//  Loop
//
//  Created by Pete Schwamb on 10/6/25.
//  Copyright © 2025 LoopKit Authors. All rights reserved.
//

import LoopKit
import SwiftUI

public struct InsulinNeedsAdjustmentPreview: View {
    @EnvironmentObject var displayGlucosePreference: DisplayGlucosePreference
    @Environment(\.guidanceColors) private var guidanceColors

    var range: ClosedRange<LoopQuantity>?
    var guardrail: Guardrail<LoopQuantity>
    private var insulinPercentage: Double
    var showDisclosure: Bool

    public init(insulinPercentage: Double, guardrail: Guardrail<LoopQuantity>, showDisclosure: Bool = false) {
        self.insulinPercentage = insulinPercentage
        self.guardrail = guardrail
        self.showDisclosure = showDisclosure
    }

    var valueColor: Color {
        switch Guardrail.presetInsulinNeeds.classification(for: .init(unit: .percent, doubleValue: insulinPercentage * 100)) {
        case .withinRecommendedRange:
            return .accentColor
        case .outsideRecommendedRange(let threshold):
            switch threshold {
            case .minimum, .maximum:
                return guidanceColors.critical
            case .belowWarning, .aboveWarning:
                return guidanceColors.critical
            case .belowRecommended, .aboveRecommended:
                return guidanceColors.warning
            }
        }
    }

    private var guardrailWarningIfNecessary: some View {

        let classification = Guardrail.presetInsulinNeeds.classification(for: .init(unit: .percent, doubleValue: insulinPercentage * 100))

        return Group {
            if case .outsideRecommendedRange(let threshold) = classification {
                WarningPanel(severity: threshold.severity) {
                    Text(SafetyClassification.captionForCrossedThresholds([threshold], isRange: true))
                        .accessibilityIdentifier("text_InsulinNeedsWarning");
                }
            }
        }
    }

    public var body: some View {
        VStack(alignment: .center, spacing: 8) {
            HStack {
                Text(LocalizedString("Overall Insulin", comment: ""))
                    .font(.headline)
                Spacer()
                if showDisclosure {
                    Image(systemName: "chevron.right")
                        .foregroundColor(.secondary)
                }
            }.padding(.bottom, 10)
            Text(insulinPercentage.formatted(.percent.precision(.fractionLength(0))))
                .font(.system(size: 34, weight: .semibold))
                .foregroundColor(valueColor)
            Text(LocalizedString("of scheduled", comment: ""))
            guardrailWarningIfNecessary
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.primary)
                .padding(.bottom, 5)
                .padding(.horizontal, 2)
        }
        .foregroundColor(.primary)
    }
}
