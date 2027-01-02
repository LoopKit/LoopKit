//
//  InsulinScaleInformationView.swift
//  Loop
//
//  Created by Pete Schwamb on 2/25/25.
//  Copyright © 2025 LoopKit Authors. All rights reserved.
//


import SwiftUI

struct InsulinScaleInformationView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Close button
            VStack {
                Button(LocalizedString("Close", comment: "")) {
                    dismiss()
                }
                .font(.title3)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding()
            }
            .background(Color(.systemBackground))

            // Header
            VStack(alignment: .leading) {
                Text(LocalizedString("Overall Insulin", comment: ""))
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .padding(.vertical)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .background(Color(.systemBackground))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Description Text
                    Text(LocalizedString("Overall insulin should be adjusted when your body needs more or less insulin than usual.", comment: ""))
                        .padding(.top)

                    Text(LocalizedString("At 100%, your settings remain unchanged from your scheduled settings.", comment: ""))

                    // What gets affected
                    VStack(alignment: .leading, spacing: 16) {
                        Text(LocalizedString("Changing the percentage will affect:", comment: ""))
                            .fontWeight(.medium)

                        BulletPoint(text: LocalizedString("Basal Rate", comment: ""))
                        BulletPoint(text: LocalizedString("Carb Ratio", comment: ""))
                        BulletPoint(text: LocalizedString("Insulin Sensitivity Factor (ISF)", comment: ""))
                    }

                    // Decision guidance
                    VStack(alignment: .leading, spacing: 8) {
                        Text(LocalizedString("Before deciding to adjust your overall insulin,", comment: ""))
                        Text(LocalizedString("ask yourself, does my body need more or less than usual?", comment: ""))
                            .fontWeight(.bold)
                    }

                    // Tip section
                    TipSection()
                }
                .padding()
            }
        }
    }
}

struct BulletPoint: View {
    let text: String

    var body: some View {
        HStack(alignment: .top) {
            Circle()
                .fill(Color.blue.opacity(0.3))
                .frame(width: 8, height: 8)
                .padding(.top, 6)

            Text(text)
                .padding(.leading, 4)
        }
    }
}

struct TipSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "lightbulb.fill")
                    .foregroundColor(.blue)

                Text(LocalizedString("Tip", comment: ""))
                    .font(.headline)
                    .foregroundColor(.blue)
            }
            .padding(.bottom, 4)

            HStack(alignment: .top) {
                Circle()
                    .fill(Color.blue.opacity(0.3))
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)

                VStack(alignment: .leading) {
                    Text(LocalizedString("A percentage ", comment: "")) +
                    Text(LocalizedString("below 100%", comment: "")).fontWeight(.semibold) +
                    Text(LocalizedString(" tells the system you need less insulin", comment: ""))
                }
            }

            HStack(alignment: .top) {
                Circle()
                    .fill(Color.blue.opacity(0.3))
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)

                VStack(alignment: .leading) {
                    Text(LocalizedString("A percentage ", comment: "")) +
                    Text(LocalizedString("above 100%", comment: "")).fontWeight(.semibold) +
                    Text(LocalizedString(" indicates you need more insulin", comment: ""))
                }
            }
        }
        .padding()
        .background(Color.blue.opacity(0.1))
        .cornerRadius(8)
    }
}

struct OverallInsulinView_Previews: PreviewProvider {
    static var previews: some View {
        InsulinScaleInformationView()
    }
}
