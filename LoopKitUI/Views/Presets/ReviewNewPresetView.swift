//
//  ReviewNewPresetView.swift
//  Loop
//
//  Created by Pete Schwamb on 3/6/25.
//  Copyright © 2025 LoopKit Authors. All rights reserved.
//

import Combine
import LoopKit
import SwiftUI

struct ReviewNewPresetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appName) private var appName

    @Binding var preset: NewCustomPreset
    @Binding var path: NavigationPath
    var scheduledRange: ClosedRange<LoopQuantity>
    var onCancel: () -> Void
    var onComplete: (_ startPreset: Bool) -> Void

    // Add a timer to trigger updates
    @State private var currentDate = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    // Computed property to check if start date is too soon
    private var isStartDateTooSoon: Bool {
        guard let startDate = preset.startDate, preset.savePreset else { return false }
        return startDate < currentDate.addingTimeInterval(60)
    }

    var body: some View {
        CardSectionScrollView {
            VStack(alignment: .leading) {
                Text(LocalizedString("New Preset", comment: "Title for new preset review"))
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .padding(.top, 40)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(LocalizedString("Review Settings", comment: ""))
                    .fontWeight(.semibold)
                Text(LocalizedString("Review your preset settings below. To make any changes, navigate back to the setting you’d like to edit. You can edit these settings after saving your preset as well.", comment: ""))
                    .font(.footnote)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor)
            .cornerRadius(10)
            .padding(.top, 10)

            CardSection(LocalizedString("Temporary Settings Adjustments", comment: "")) {
                InsulinNeedsAdjustmentPreview(insulinPercentage: preset.insulinMultiplier, guardrail: Guardrail.presetInsulinNeeds)
            }

            CardSection {
                CorrectionRangePreview(
                    range: preset.correctionRange,
                    guardrail: Guardrail.temporaryPresetCorrectionRange,
                    scheduledRange: scheduledRange,
                    veryHighInsulinNeeds: preset.veryHighInsulinNeeds
                )
            }

            // Name Field
            if preset.savePreset {
                CardSection {
                    HStack {
                        Text(LocalizedString("Name", comment: ""))
                            .font(.body)

                        Spacer()

                        Text(preset.name)
                            .font(.body)
                            .foregroundColor(.secondary)

                    }
                }
            }

            // Duration Section
            CardSection {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(LocalizedString("Duration", comment: "Preset duration label"))
                            .foregroundColor(.primary)
                        Spacer()
                        Group {
                            if let duration = preset.duration {
                                Text(duration.localizedTitle)
                            } else {
                                Text(LocalizedString("Required", comment: "Placeholder for required preset field"))
                            }
                        }
                        .foregroundColor(.secondary)
                    }
                }
            }

            // Schedule Toggle
            if preset.savePreset, let startDate = preset.startDate {
                CardSection {
                    HStack {
                        if preset.repeatOptions != .none  {
                            Text(LocalizedString("Start Date", comment: ""))
                        } else {
                            Text(LocalizedString("Start at", comment: ""))
                        }
                        Spacer()
                        Text(DateFormatter.localizedString(from: startDate, dateStyle: .short, timeStyle: .short))
                            .foregroundColor(.secondary)
                    }
                    if preset.repeatOptions != .none {
                        Divider()
                        HStack {
                            Text(LocalizedString("Repeat weekly on", comment: ""))
                            Spacer()
                            RepeatOptionView(repeatOptions: preset.repeatOptions)
                        }
                        .padding(.vertical, 4)
                    }
                }

                Text(String(format: LocalizedString("%1$@ will always ask you to confirm before turning on a scheduled preset.", comment: "Scheduled preset confirmation note (1: app name)"), appName))
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)

            }
        } actionArea: {
            if isStartDateTooSoon {
                WarningView(
                    title: Text(LocalizedString("Invalid Start Time", comment: "")),
                    caption: Text(LocalizedString("Start time must be at least 1 minute in the future.", comment: ""))
                )
            }

            if preset.savePreset, preset.startDate != nil {
                Button(LocalizedString("Save and Schedule for Later", comment: "")) {
                    onComplete(false)
                }
                .buttonStyle(ActionButtonStyle(.primary))
                .disabled(isStartDateTooSoon)
            } else if preset.savePreset {
                VStack {
                    Button(LocalizedString("Start Preset", comment: "")) {
                        onComplete(true)
                    }
                    .buttonStyle(ActionButtonStyle(.primary))
                    Button(LocalizedString("Save for Later", comment: "")) {
                        onComplete(false)
                    }
                    .buttonStyle(ActionButtonStyle(.secondary))
                }
            } else {
                Button(LocalizedString("Start Preset", comment: "")) {
                    onComplete(true)
                }
                .buttonStyle(ActionButtonStyle(.primary))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(LocalizedString("Create a Preset", comment: ""))
        .edgesIgnoringSafeArea([.top])
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(LocalizedString("Cancel", comment: "")) {
                    onCancel()
                }
            }
        }
        // Update currentDate every second
        .onReceive(timer) { _ in
            currentDate = Date()
        }
    }
}
