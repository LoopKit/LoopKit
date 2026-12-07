//
//  QuantityPicker.swift
//  LoopKitUI
//
//  Created by Michael Pangburn on 4/23/20.
//  Copyright © 2020 LoopKit Authors. All rights reserved.
//

import SwiftUI
import LoopKit


public struct QuantityPicker: View {
    @Binding var value: LoopQuantity
    var unit: LoopUnit
    var isUnitLabelVisible: Bool
    var colorForValue: (_ value: Double) -> Color

    private let selectableValues: [Double]
    private let formatter: NumberFormatter
    private let accessibilityLabel: String?

    public init(
        value: Binding<LoopQuantity>,
        unit: LoopUnit,
        guardrail: Guardrail<LoopQuantity>,
        formatter: NumberFormatter? = nil,
        isUnitLabelVisible: Bool = true,
        accessibilityLabel: String? = nil,
        guidanceColors: GuidanceColors = GuidanceColors()
    ) {
        let selectableValues = guardrail.allValues(forUnit: unit)
        self.init(value: value,
                  unit: unit,
                  guardrail: guardrail,
                  selectableValues: selectableValues,
                  formatter: formatter,
                  isUnitLabelVisible: isUnitLabelVisible,
                  accessibilityLabel: accessibilityLabel,
                  guidanceColors: guidanceColors)
    }

    public init(
        value: Binding<LoopQuantity>,
        unit: LoopUnit,
        guardrail: Guardrail<LoopQuantity>,
        selectableValues: [Double],
        formatter: NumberFormatter? = nil,
        isUnitLabelVisible: Bool = true,
        accessibilityLabel: String? = nil,
        guidanceColors: GuidanceColors
    ) {
        self.init(
            value: value,
            unit: unit,
            selectableValues: selectableValues.map { unit.roundForPicker(value: $0) },
            formatter: formatter,
            isUnitLabelVisible: isUnitLabelVisible,
            accessibilityLabel: accessibilityLabel,
            colorForValue: { value in
                let quantity = LoopQuantity(unit: unit, doubleValue: value)
                return guardrail.color(for: quantity, guidanceColors: guidanceColors)
            }
        )
    }

    public init(
        value: Binding<LoopQuantity>,
        unit: LoopUnit,
        selectableValues: [Double],
        formatter: NumberFormatter? = nil,
        isUnitLabelVisible: Bool = true,
        accessibilityLabel: String? = nil,
        colorForValue: @escaping (_ value: Double) -> Color = { _ in .primary }
    ) {
        self._value = value
        self.unit = unit
        self.selectableValues = selectableValues
        self.formatter = formatter ?? {
            let quantityFormatter = QuantityFormatter(for: unit)
            return quantityFormatter.numberFormatter
        }()
        self.isUnitLabelVisible = isUnitLabelVisible
        self.accessibilityLabel = accessibilityLabel
        self.colorForValue = colorForValue
    }

    private var selectedValue: Binding<Double> {
        Binding(
            get: {
                unit.roundForPicker(value: value.doubleValue(for: unit))
            },
            set: { newValue in
                self.value = LoopQuantity(unit: unit, doubleValue: newValue)
            }
        )
    }

    public var body: some View {
        HStack(spacing: 8) {
            picker
                .labelsHidden()
                .pickerStyle(.wheel)

            if isUnitLabelVisible {
                Text(unit.shortLocalizedUnitString())
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        // Keep unlabelled wheels compact when composing a range or decimal.
        .frame(maxWidth: isUnitLabelVisible ? .infinity : nil)
        .accessibility(identifier: "quantity_picker")
    }

    @ViewBuilder
    private var picker: some View {
        // NOTE: iOS 15.1 introduced an issue where SwiftUI Pickers would not obey the `.clipped()`
        // directive when it comes to touchable area.  I have submitted a bug (Feedback) to Apple (FB9788944).
        // This uses a custom Picker that works around the issue, but not perfectly (it isn't a 1 to 1 match).
        // If they ever do fix this, consider restoring the code from the commit prior to this change.
        // See LOOP-3870 for more details.
        ResizeablePicker(selection: selectedValue,
                         data: selectableValues,
                         formatter: { self.formatter.string(from: $0) ?? "\($0)" },
                         colorer: colorForValue,
                         accessibilityLabel: accessibilityLabel)
    }
}
