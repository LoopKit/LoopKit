//
//  BasalRatesInformationView.swift
//  LoopKitUI
//
//  Created by Anna Quinlan on 7/3/20.
//  Copyright © 2020 LoopKit Authors. All rights reserved.
//

import SwiftUI
import LoopKit

public struct BasalRatesInformationView: View {
    var onExit: (() -> Void)?
    var mode: SettingsPresentationMode
    var maximumScheduleEntryCount: Int
    
    @Environment(\.presentationMode) var presentationMode
    @Environment(\.appName) var appName
    
    public init(onExit: (() -> Void)?, mode: SettingsPresentationMode = .acceptanceFlow, maximumScheduleEntryCount: Int? = nil) {
        self.onExit = onExit
        self.mode = mode
        self.maximumScheduleEntryCount = min(maximumScheduleEntryCount ?? ScheduleEditorLimit.maximumEntryCount, ScheduleEditorLimit.maximumEntryCount)
    }
    
    public var body: some View {
        InformationView(
            title: Text(TherapySetting.basalRate.title),
            informationalContent: {text},
            onExit: onExit ?? { self.presentationMode.wrappedValue.dismiss() },
            mode: mode
        )
    }
    
    private var text: some View {
        VStack(alignment: .leading, spacing: 25) {
            Text(LocalizedString("Your Basal Rate of insulin is the number of units per hour that you want to use to cover your background insulin needs.", comment: "Information about basal rates"))
            Text(LocalizedString("You can add different Basal Rates for different times of day by using the ➕.", comment: "Information about adding basal rates for different times of day"))
            Text(String(format: LocalizedString("%1$@ supports 1 to %2$@ rates per day.", comment: "Information about max number of basal rates (1: app name) (2: maximum schedule entry count)"), appName, String(describing: maximumScheduleEntryCount)))
            Text(LocalizedString("The schedule starts at midnight and cannot equal 0 U/day.", comment: "Information about basal rate scheduling"))
        }.accessibilityIdentifier("text_BasalRatesInformation")
    }
}

struct BasalRatesInformationView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationView {
            BasalRatesInformationView(onExit: nil)
        }
        .colorScheme(.light)
        .previewDevice(PreviewDevice(rawValue: "iPod touch (7th generation)"))
        .previewDisplayName("SE light")
        
        NavigationView {
            BasalRatesInformationView(onExit: nil)
        }
        .preferredColorScheme(.dark)
        .colorScheme(.dark)
        .previewDevice(PreviewDevice(rawValue: "iPhone 12 Pro Max"))
        .previewDisplayName("12 Pro dark")
    }
}

