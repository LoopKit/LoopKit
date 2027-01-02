//
//  DoseStoreTests.swift
//  LoopKit
//
//  Copyright © 2017 LoopKit Authors. All rights reserved.
//

import XCTest
import CoreData
import HealthKit
@testable import LoopKit

class DoseStoreDelegateMock: DoseStoreDelegate {
    var updateCount = 0
    var basal: [AbsoluteScheduleValue<Double>] = []

    func doseStoreHasUpdatedPumpEventData(_ doseStore: LoopKit.DoseStore) {
        updateCount += 1
    }

    func scheduledBasalHistory(from start: Date, to end: Date) async throws -> [AbsoluteScheduleValue<Double>] {
        return basal.compactMap { entry in
            guard entry.endDate >= start, entry.startDate <= end else { return nil }
            return AbsoluteScheduleValue(startDate: max(start, entry.startDate), endDate: min(end, entry.endDate), value: entry.value)
        }
    }
}

class HeldBasalHistoryDoseStoreDelegate: DoseStoreDelegateMock {
    private let lock = NSLock()
    private var holdNextCall = false
    private var heldCall: CheckedContinuation<Void, Never>?
    var onHeld: (() -> Void)?

    func holdNextBasalHistoryCall() {
        lock.withLock { holdNextCall = true }
    }

    func releaseHeldCall() {
        let continuation = lock.withLock {
            defer { heldCall = nil }
            return heldCall
        }
        continuation?.resume()
    }

    override func scheduledBasalHistory(from start: Date, to end: Date) async throws -> [AbsoluteScheduleValue<Double>] {
        let hold = lock.withLock {
            defer { holdNextCall = false }
            return holdNextCall
        }
        if hold {
            await withCheckedContinuation { continuation in
                lock.withLock { heldCall = continuation }
                onHeld?()
            }
        }
        return try await super.scheduledBasalHistory(from: start, to: end)
    }
}

class DoseStoreTests: PersistenceControllerTestCase {
    
    let doseStoreDelegate = DoseStoreDelegateMock()
    
    func defaultStore(testingDate: Date? = nil, basalRateSchedule: BasalRateSchedule? = nil) async -> DoseStore {
        
        let healthStore = HKHealthStoreMock()
        
        let sampleStore = HealthKitSampleStore(
            healthStore: healthStore,
            observeHealthKitSamplesFromCurrentApp: false,
            observeHealthKitSamplesFromOtherApps: false,
            type: HealthKitSampleStore.insulinQuantityType,
            observationEnabled: false)
        
        let defaultBasalSchedule = BasalRateSchedule(
            rawValue: [
                "timeZone": -28800,
                "items": [
                    [
                        "value": 0.75,
                        "startTime": 0.0
                    ],
                    ["value": 0.8, "startTime": 10800.0],
                    ["value": 0.85, "startTime": 32400.0],
                    ["value": 1.0, "startTime": 68400.0]
                ]
            ]
        )!
        
        let start = (testingDate ?? Date()).addingTimeInterval(-.hours(24))
        
        let basal = BasalRateSchedule.generateTimeline(
            schedules: [(date: start, schedule: (basalRateSchedule ?? defaultBasalSchedule))],
            startDate: start,
            endDate:   start.addingTimeInterval(.hours(24))
        )
        
        doseStoreDelegate.basal = basal
        
        let doseStore = await DoseStore(
            healthKitSampleStore: sampleStore,
            cacheStore: cacheStore,
            longestEffectDuration: .hours(4),
            syncVersion: 1,
            provenanceIdentifier: Bundle.main.bundleIdentifier!,
            test_currentDate: testingDate
        )
        doseStore.delegate = doseStoreDelegate
        
        return doseStore
    }
    
    let testingDateFormatter = DateFormatter.descriptionFormatter
    
    func testingDate(_ input: String) -> Date {
        return testingDateFormatter.date(from: input)!
    }
    
    func testPumpEventTypeDoseMigration() {
        cacheStore.managedObjectContext.performAndWait {
            let event = PumpEvent(entity: PumpEvent.entity(), insertInto: cacheStore.managedObjectContext)
            
            event.date = Date()
            event.duration = .minutes(30)
            event.unit = .unitsPerHour
            event.type = .tempBasal
            event.value = 0.5
            event.doseType = nil
            
            XCTAssertNotNil(event.dose)
            XCTAssertEqual(.tempBasal, event.dose!.type)
        }
    }
    
    func testDeduplication() {
        cacheStore.managedObjectContext.performAndWait {
            let bolus1 = PumpEvent(context: cacheStore.managedObjectContext)
            
            bolus1.date = DateFormatter.descriptionFormatter.date(from: "2018-04-30 02:12:42 +0000")
            bolus1.raw = Data(hexadecimalString: "0100a600a6001b006a0c335d12")!
            bolus1.type = PumpEventType.bolus
            bolus1.dose = DoseEntry(type: .bolus, startDate: bolus1.date!, value: 4.15, unit: .units, doseId: nil, syncIdentifier: bolus1.raw?.hexadecimalString)
            
            let bolus2 = PumpEvent(context: cacheStore.managedObjectContext)
            
            bolus2.date = DateFormatter.descriptionFormatter.date(from: "2018-04-30 00:00:00 +0000")
            bolus2.raw = Data(hexadecimalString: "0100a600a6001b006a0c335d12")!
            bolus2.type = PumpEventType.bolus
            bolus2.dose = DoseEntry(type: .bolus, startDate: bolus2.date!, value: 0.15, unit: .units, doseId: nil, syncIdentifier: bolus1.raw?.hexadecimalString)
            
            let request: NSFetchRequest<PumpEvent> = PumpEvent.fetchRequest()
            let eventsBeforeSave = try! cacheStore.managedObjectContext.fetch(request)
            XCTAssertEqual(2, eventsBeforeSave.count)
            
            try! cacheStore.managedObjectContext.save()
            
            let eventsAfterSave = try! cacheStore.managedObjectContext.fetch(request)
            XCTAssertEqual(1, eventsAfterSave.count)
        }
    }
    
    /// See https://github.com/LoopKit/Loop/issues/853
    func testOutOfOrderDosesSyncedToHealth() async throws {
        let formatter = DateFormatter.descriptionFormatter
        let f = { (input) in
            return formatter.date(from: input)!
        }
        
        // 1. Create a DoseStore
        let healthStore = HKHealthStoreMock()
        
        let doseStoreInitialization = expectation(description: "Expect DoseStore to finish initialization")
        
        let sampleStore = HealthKitSampleStore(
            healthStore: healthStore,
            observeHealthKitSamplesFromCurrentApp: false,
            observeHealthKitSamplesFromOtherApps: false,
            type: HealthKitSampleStore.insulinQuantityType,
            observationEnabled: false)
        
        let basalSchedule = BasalRateSchedule(rawValue: [
            "timeZone": -28800,
            "items": [ // Timezone = -0800
                ["value": 0.75, "startTime": 0.0],       // 0000 - Midnight
                ["value": 0.8, "startTime": 10800.0],    // 0300 - 3am
                ["value": 0.85, "startTime": 32400.0],   // 0900 - 9am
                ["value": 1.0, "startTime": 68400.0]]])
        
        let basal = BasalRateSchedule.generateTimeline(
            schedules: [(date: f("2018-12-12 16:00:00 +0000"), schedule: basalSchedule!)],
            startDate: f("2018-12-12 16:00:00 +0000"),
            endDate:   f("2018-12-14 16:00:00 +0000")
        )
        
        let doseStoreDelegate = DoseStoreDelegateMock()
        doseStoreDelegate.basal = basal
        
        let doseStore = await DoseStore(
            healthKitSampleStore: sampleStore,
            cacheStore: cacheStore,
            longestEffectDuration: .hours(4),
            syncVersion: 1,
            provenanceIdentifier: Bundle.main.bundleIdentifier!,
            onReady: { _ in doseStoreInitialization.fulfill() },
            
            // Set the current date
            test_currentDate: f("2018-12-12 18:07:14 +0000")
        )
        
        doseStore.delegate = doseStoreDelegate
        
        await fulfillment(of: [doseStoreInitialization], timeout: 30)
        
        // 2. Add a temp basal which has already ended. It should be saved to Health
        let pumpEvents1 = [
            NewPumpEvent(date: f("2018-12-12 17:35:58 +0000"), dose: nil, raw: UUID().data, title: "TempBasalPumpEvent(length: 8, rawData: 8 bytes, rateType: MinimedKit.TempBasalPumpEvent.RateType.Absolute, rate: 2.125, timestamp: calendar: gregorian (fixed) year: 2018 month: 12 day: 12 hour: 9 minute: 35 second: 58 isLeapMonth: false )", type: nil),
            NewPumpEvent(date: f("2018-12-12 17:35:58 +0000"), dose: DoseEntry(type: .tempBasal, startDate: f("2018-12-12 17:35:58 +0000"), endDate: f("2018-12-12 18:05:58 +0000"), value: 2.125, unit: .unitsPerHour, doseId: nil), raw: Data(hexadecimalString: "1601fa23094c12")!, title: "TempBasalDurationPumpEvent(length: 7, rawData: 7 bytes, duration: 30, timestamp: calendar: gregorian (fixed) year: 2018 month: 12 day: 12 hour: 9 minute: 35 second: 58 isLeapMonth: false )", type: .tempBasal)
        ]
        
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate = f("2018-12-12 17:35:58 +0000")
        
        let addPumpEvents1 = expectation(description: "add pumpEvents1")
        healthStore.setSaveHandler({ (objects, success, error) in
            XCTAssertEqual(1, objects.count)
            let sample = objects.first as! HKQuantitySample
            XCTAssertEqual(HKInsulinDeliveryReason.basal, sample.insulinDeliveryReason)
            XCTAssertNil(error)
            addPumpEvents1.fulfill()
        })
        let lastBasalEndDateSetExpectation = expectation(description: "last basal end date set")
        lastBasalEndDateSetExpectation.assertForOverFulfill = false
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDateDidSet = {
            lastBasalEndDateSetExpectation.fulfill()
        }
        try await doseStore.addPumpEvents(pumpEvents1, lastReconciliation: f("2018-12-12 18:05:58 +0000"))
        
        await fulfillment(of: [addPumpEvents1, lastBasalEndDateSetExpectation], timeout: 2)
        
        XCTAssertEqual(f("2018-12-12 18:05:58 +0000"), doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate)
        
        
        // 3. Add a bolus a little later, which started before the last temp basal ends, but wasn't written to pump history until it completed (x22 pump behavior)
        // Even though it is before lastBasalEndDate, it should be saved to HealthKit.
        doseStore.insulinDeliveryStore.test_currentDate = f("2018-12-12 18:16:23 +0000")
        
        let pumpEvents2 = [
            NewPumpEvent(date: f("2018-12-12 18:05:14 +0000"), dose: DoseEntry(type: .bolus, startDate: f("2018-12-12 18:05:14 +0000"), endDate: f("2018-12-12 18:05:14 +0000"), value: 5.0, unit: .units, doseId: nil), raw: Data(hexadecimalString: "01323200ce052a0c12")!, title: "BolusNormalPumpEvent(length: 9, rawData: 9 bytes, timestamp: calendar: gregorian (fixed) year: 2018 month: 12 day: 12 hour: 10 minute: 5 second: 14 isLeapMonth: false , unabsorbedInsulinRecord: nil, amount: 5.0, programmed: 5.0, unabsorbedInsulinTotal: 0.0, type: MinimedKit.BolusNormalPumpEvent.BolusType.normal, duration: 0.0, deliveryUnitsPerMinute: 1.5)", type: .bolus)
        ]
        
        let addPumpEvents2 = expectation(description: "add pumpEvents2")
        addPumpEvents2.expectedFulfillmentCount = 2
        healthStore.setSaveHandler({ (objects, success, error) in
            XCTAssertEqual(1, objects.count)
            let sample = objects.first as! HKQuantitySample
            XCTAssertEqual(HKInsulinDeliveryReason.bolus, sample.insulinDeliveryReason)
            XCTAssertEqual(5.0, sample.quantity.doubleValue(for: .internationalUnit()))
            XCTAssertEqual(f("2018-12-12 18:05:14 +0000"), sample.startDate)
            XCTAssertNil(error)
            addPumpEvents2.fulfill()
        })
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDateDidSet = {
            addPumpEvents2.fulfill()
        }
        try await doseStore.addPumpEvents(pumpEvents2, lastReconciliation: f("2018-12-12 18:15:14 +0000"))
        
        await fulfillment(of: [addPumpEvents2], timeout: 5)
        
        XCTAssertEqual(f("2018-12-12 18:05:58 +0000"), doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate)
        
        
        // Add the next set of pump events, which haven't completed and shouldn't be saved to HealthKit
        doseStore.insulinDeliveryStore.test_currentDate = f("2018-12-12 18:21:22 +0000")
        
        let pumpEvents3 = [
            NewPumpEvent(date: f("2018-12-12 18:16:31 +0000"), dose: nil, raw: UUID().data, title: "TempBasalPumpEvent(length: 8, rawData: 8 bytes, rateType: MinimedKit.TempBasalPumpEvent.RateType.Absolute, rate: 0.0, timestamp: calendar: gregorian (fixed) year: 2018 month: 12 day: 12 hour: 10 minute: 16 second: 31 isLeapMonth: false )", type: nil),
            NewPumpEvent(date: f("2018-12-12 18:16:31 +0000"), dose: DoseEntry(type: .tempBasal, startDate: f("2018-12-12 18:16:31 +0000"), endDate: f("2018-12-12 18:46:31 +0000"), value: 0.0, unit: .unitsPerHour, doseId: nil), raw: Data(hexadecimalString: "1601df100a4c12")!, title: "TempBasalDurationPumpEvent(length: 7, rawData: 7 bytes, duration: 30, timestamp: calendar: gregorian (fixed) year: 2018 month: 12 day: 12 hour: 10 minute: 16 second: 31 isLeapMonth: false )", type: .tempBasal),
        ]
        
        healthStore.setSaveHandler({ (objects, success, error) in
            XCTFail()
        })
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDateDidSet = nil
        try await doseStore.addPumpEvents(pumpEvents3, lastReconciliation: f("2018-12-12 18:46:31 +0000"))
        
        XCTAssertEqual(f("2018-12-12 18:05:58 +0000"), doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate)
    }
    
    /// https://github.com/LoopKit/Loop/issues/852
    func testSplitBasalsSyncedToHealth() async throws {
        let formatter = DateFormatter.descriptionFormatter
        let f = { (input) in
            return formatter.date(from: input)!
        }
        
        // Create a DoseStore
        let healthStore = HKHealthStoreMock()
        
        let doseStoreInitialization = expectation(description: "Expect DoseStore to finish initialization")
        
        let sampleStore = HealthKitSampleStore(
            healthStore: healthStore,
            observeHealthKitSamplesFromCurrentApp: false,
            observeHealthKitSamplesFromOtherApps: false,
            type: HealthKitSampleStore.insulinQuantityType,
            observationEnabled: false)
        
        let basalSchedule = BasalRateSchedule(
            rawValue: [
                "timeZone": -28800,
                "items": [
                    [
                        "value": 0.75,
                        "startTime": 0.0
                    ],
                    ["value": 0.8, "startTime": 10800.0],
                    ["value": 0.85, "startTime": 32400.0],
                    ["value": 1.0, "startTime": 68400.0]
                ]
            ]
        )
        
        let basal = BasalRateSchedule.generateTimeline(
            schedules: [(date: f("2018-11-29 00:00:00 +0000"), schedule: basalSchedule!)],
            startDate: f("2018-11-29 00:00:00 +0000"),
            endDate:   f("2018-12-30 00:00:00 +0000")
        )
        
        let doseStoreDelegate = DoseStoreDelegateMock()
        doseStoreDelegate.basal = basal
        
        let doseStore = await DoseStore(
            healthKitSampleStore: sampleStore,
            cacheStore: cacheStore,
            longestEffectDuration: .hours(4),
            syncVersion: 1,
            provenanceIdentifier: Bundle.main.bundleIdentifier!,
            
            onReady: { _ in doseStoreInitialization.fulfill() },
            
            // Set the current date (5 minutes later)
            test_currentDate: f("2018-11-29 11:04:27 +0000")
        )
        
        doseStore.delegate = doseStoreDelegate
        
        await fulfillment(of: [doseStoreInitialization], timeout: 30)
        
        doseStore.pumpRecordsBasalProfileStartEvents = false
        
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate = f("2018-11-29 10:54:28 +0000")
        
        // Add a temp basal. It hasn't finished yet, and should not be saved to Health
        let pumpEvents1 = [
            NewPumpEvent(date: f("2018-11-29 10:59:28 +0000"), dose: DoseEntry(type: .tempBasal, startDate: f("2018-11-29 10:59:28 +0000"), endDate: f("2018-11-29 11:29:28 +0000"), value: 0.3, unit: .unitsPerHour, doseId: nil, isMutable: true), raw: Data(hexadecimalString: "5bffc7cace53e48e87f7cfcb")!, title: "TempBasalDurationPumpEvent(length: 7, rawData: 7 bytes, duration: 30, timestamp: calendar: gregorian (fixed) year: 2018 month: 11 day: 29 hour: 2 minute: 59 second: 28 isLeapMonth: false )", type: .tempBasal)
        ]
        
        healthStore.setSaveHandler({ (objects, success, error) in
            XCTAssertEqual(1, objects.count)
            let basal = objects[0] as! HKQuantitySample
            XCTAssertEqual(f("2018-11-29 10:54:28 +0000"), basal.startDate)
            XCTAssertEqual(f("2018-11-29 10:59:28 +0000"), basal.endDate)
            
        })
        try await doseStore.addPumpEvents(pumpEvents1, lastReconciliation: f("2018-11-29 11:04:27 +0000"))
        
        XCTAssertEqual(f("2018-11-29 10:59:28 +0000"), doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate)
        XCTAssertEqual(f("2018-11-28 11:04:27 +0000"), doseStore.pumpEventQueryAfterDate)
        
        // Add the next query of the same pump events (no new data) 5 minutes later. Expect the same result
        doseStore.insulinDeliveryStore.test_currentDate = f("2018-11-29 11:09:27 +0000")
        
        healthStore.setSaveHandler({ (objects, success, error) in
            XCTFail()
        })
        try await doseStore.addPumpEvents(pumpEvents1, lastReconciliation: f("2018-11-29 10:59:28 +0000"))
        
        XCTAssertEqual(f("2018-11-29 10:59:28 +0000"), doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate)
        XCTAssertEqual(f("2018-11-28 11:04:27 +0000"), doseStore.pumpEventQueryAfterDate)
        
        // Add the next set of pump events, including the last temp basal change.
        // The previous, completed basal entries should be saved to Health
        doseStore.insulinDeliveryStore.test_currentDate = f("2018-11-29 11:14:28 +0000")
        
        let pumpEvents3 = [
            NewPumpEvent(date: f("2018-11-29 10:59:28 +0000"), dose: DoseEntry(type: .tempBasal, startDate: f("2018-11-29 10:59:28 +0000"), endDate: f("2018-11-29 11:09:27 +0000"), value: 0.3, unit: .unitsPerHour, doseId: nil, isMutable: false), raw: Data(hexadecimalString: "5bffc7cace53e48e87f7cfcb")!, title: "TempBasalDurationPumpEvent(length: 7, rawData: 7 bytes, duration: 30, timestamp: calendar: gregorian (fixed) year: 2018 month: 11 day: 29 hour: 2 minute: 59 second: 28 isLeapMonth: false )", type: .tempBasal),
            NewPumpEvent(date: f("2018-11-29 11:09:27 +0000"), dose: DoseEntry(type: .tempBasal, startDate: f("2018-11-29 11:09:27 +0000"), endDate: f("2018-11-29 11:39:27 +0000"), value: 0.325, unit: .unitsPerHour, doseId: nil), raw: Data(hexadecimalString: "5bffca22ce53e48e87f7d624")!, title: "TempBasalDurationPumpEvent(length: 7, rawData: 7 bytes, duration: 30, timestamp: calendar: gregorian (fixed) year: 2018 month: 11 day: 29 hour: 3 minute: 9 second: 27 isLeapMonth: false )", type: .tempBasal)
        ]
        
        let addPumpEvents3 = expectation(description: "add pumpEvents3")
        addPumpEvents3.expectedFulfillmentCount = 2
        healthStore.setSaveHandler({ (objects, success, error) in
            XCTAssertEqual(1, objects.count)
            let temp1 = objects[0] as! HKQuantitySample
            XCTAssertEqual(HKInsulinDeliveryReason.basal, temp1.insulinDeliveryReason)
            XCTAssertEqual(f("2018-11-29 10:59:28 +0000"), temp1.startDate)
            XCTAssertEqual(f("2018-11-29 11:09:27 +0000"), temp1.endDate)
            XCTAssertEqual("5bffc7cace53e48e87f7cfcb", temp1.metadata![HKMetadataKeySyncIdentifier] as! String)
            XCTAssertEqual(0.05, temp1.quantity.doubleValue(for: .internationalUnit()), accuracy: 0.01)
            XCTAssertNil(error)
            addPumpEvents3.fulfill()
        })
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDateDidSet = {
            addPumpEvents3.fulfill()
        }
        try await doseStore.addPumpEvents(pumpEvents3, lastReconciliation: f("2018-11-29 11:14:28 +0000"))
        
        await fulfillment(of: [addPumpEvents3], timeout: 30)
        
        XCTAssertEqual(f("2018-11-29 11:09:27 +0000"), doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate)
        XCTAssertEqual(f("2018-11-29 11:09:27 +0000"), doseStore.pumpEventQueryAfterDate)
        
        // Add the next set of pump events, including the last immutable temp basal cancel
        doseStore.insulinDeliveryStore.test_currentDate = f("2018-11-29 11:19:28 +0000")
        
        let pumpEvents4 = [
            NewPumpEvent(date: f("2018-11-29 11:14:28 +0000"), dose: nil, raw: UUID().data, title: "TempBasalPumpEvent(length: 8, rawData: 8 bytes, rateType: MinimedKit.TempBasalPumpEvent.RateType.Absolute, rate: 0, timestamp: calendar: gregorian (fixed) year: 2018 month: 11 day: 29 hour: 3 minute: 14 second: 28 isLeapMonth: false )", type: nil),
            NewPumpEvent(date: f("2018-11-29 11:14:28 +0000"), dose: DoseEntry(type: .tempBasal, startDate: f("2018-11-29 11:14:28 +0000"), endDate: f("2018-11-29 11:14:28 +0000"), value: 0.0, unit: .unitsPerHour, doseId: nil), raw: Data(hexadecimalString: "5bffced1ce53e48e87f7e33b")!, title: "TempBasalDurationPumpEvent(length: 7, rawData: 7 bytes, duration: 30, timestamp: calendar: gregorian (fixed) year: 2018 month: 11 day: 29 hour: 3 minute: 14 second: 28 isLeapMonth: false )", type: .tempBasal)
        ]
        
        let addPumpEvents4 = expectation(description: "add pumpEvents4")
        addPumpEvents4.expectedFulfillmentCount = 2
        healthStore.setSaveHandler({ (objects, success, error) in
            XCTAssertEqual(1, objects.count)
            let temp = objects[0] as! HKQuantitySample
            XCTAssertEqual(HKInsulinDeliveryReason.basal, temp.insulinDeliveryReason)
            XCTAssertEqual(f("2018-11-29 11:09:27 +0000"), temp.startDate)
            XCTAssertEqual(f("2018-11-29 11:14:28 +0000"), temp.endDate)
            XCTAssertEqual("5bffca22ce53e48e87f7d624", temp.metadata![HKMetadataKeySyncIdentifier] as! String)
            XCTAssertEqual(0.05, temp.quantity.doubleValue(for: .internationalUnit()), accuracy: 0.01)
            XCTAssertNil(error)
            addPumpEvents4.fulfill()
        })
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDateDidSet = {
            addPumpEvents4.fulfill()
        }
        try await doseStore.addPumpEvents(pumpEvents4, lastReconciliation: f("2018-11-29 11:19:28 +0000"))
        await fulfillment(of: [addPumpEvents4], timeout: 30)
        
        XCTAssertEqual(f("2018-11-29 11:14:28 +0000"), doseStore.pumpEventQueryAfterDate)
        XCTAssertEqual(f("2018-11-29 11:14:28 +0000"), doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate)
        
        // Add the final mutable pump event, it should NOT be synced to HealthKit
        doseStore.insulinDeliveryStore.test_currentDate = f("2018-11-29 11:24:28 +0000")
        
        let pumpEvents5 = [
            NewPumpEvent(date: f("2018-11-29 11:14:28 +0000"), dose: DoseEntry(type: .tempBasal, startDate: f("2018-11-29 11:14:28 +0000"), endDate: f("2018-11-29 11:44:28 +0000"), value: 1.0, unit: .unitsPerHour, doseId: nil, isMutable: true), raw: Data(hexadecimalString: "e48e87f7e33b5bffced1ce53")!, title: "TempBasalDurationPumpEvent(length: 7, rawData: 7 bytes, duration: 30, timestamp: calendar: gregorian (fixed) year: 2018 month: 11 day: 29 hour: 3 minute: 14 second: 28 isLeapMonth: false )", type: .tempBasal)
        ]
        
        let addPumpEvents5 = expectation(description: "add pumpEvents5")
        healthStore.setSaveHandler({ (objects, success, error) in
            XCTFail()
        })
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDateDidSet = {
            addPumpEvents5.fulfill()
        }
        try await doseStore.addPumpEvents(pumpEvents5, lastReconciliation: f("2018-11-29 11:24:28 +0000"))
        await fulfillment(of: [addPumpEvents5], timeout: 30)
        
        XCTAssertEqual(f("2018-11-29 11:14:28 +0000"), doseStore.pumpEventQueryAfterDate)
        XCTAssertEqual(f("2018-11-29 11:14:28 +0000"), doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate)
    }
    
    func testAddPumpEventsProgrammedByPumpUI() async throws {
        let formatter = DateFormatter.descriptionFormatter
        let f = { (input) in
            return formatter.date(from: input)!
        }
        
        let basalSchedule = BasalRateSchedule(
            rawValue: [
                "timeZone": -28800,
                "items": [
                    [
                        "value": 0.75,
                        "startTime": 0.0
                    ],
                    ["value": 0.8, "startTime": 10800.0],
                    ["value": 0.85, "startTime": 32400.0],
                    ["value": 1.0, "startTime": 37800.0]
                ]
            ]
        )
        
        let basal = BasalRateSchedule.generateTimeline(
            schedules: [(date: f("2018-12-12 00:00:00 +0000"), schedule: basalSchedule!)],
            startDate: f("2018-11-12 00:00:00 +0000"),
            endDate:   f("2018-12-13 00:00:00 +0000")
        )
        
        let doseStoreDelegate = DoseStoreDelegateMock()
        doseStoreDelegate.basal = basal
        
        
        let doseStoreInitialization = expectation(description: "Expect DoseStore to finish initialization")
        
        // 1. Create a DoseStore
        let doseStore = await DoseStore(
            cacheStore: cacheStore,
            longestEffectDuration: .hours(4),
            syncVersion: 1,
            provenanceIdentifier: Bundle.main.bundleIdentifier!,
            
            onReady: { _ in doseStoreInitialization.fulfill() },
            
            // Set the current date
            test_currentDate: f("2018-12-12 18:07:14 +0000")
        )
        doseStore.delegate = doseStoreDelegate
        await fulfillment(of: [doseStoreInitialization], timeout: 30)
        
        
        // 2. Add a temp basal which has already ended. It should persist in InsulinDeliveryStore.
        let pumpEvents1 = [
            NewPumpEvent(date: f("2018-12-12 17:35:00 +0000"), dose: nil, raw: UUID().data, title: "TempBasalPumpEvent(length: 8, rawData: 8 bytes, rateType: MinimedKit.TempBasalPumpEvent.RateType.Absolute, rate: 2.125, timestamp: calendar: gregorian (fixed) year: 2018 month: 12 day: 12 hour: 9 minute: 35 second: 0 isLeapMonth: false )", type: nil),
            NewPumpEvent(date: f("2018-12-12 17:35:00 +0000"), dose: DoseEntry(type: .tempBasal, startDate: f("2018-12-12 17:35:00 +0000"), endDate: f("2018-12-12 18:05:00 +0000"), value: 2.125, unit: .unitsPerHour, doseId: nil, wasProgrammedByPumpUI: true), raw: Data(hexadecimalString: "1601fa23094c12")!, title: "TempBasalDurationPumpEvent(length: 7, rawData: 7 bytes, duration: 30, timestamp: calendar: gregorian (fixed) year: 2018 month: 12 day: 12 hour: 9 minute: 35 second: 0 isLeapMonth: false )", type: .tempBasal)
        ]
        
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate = f("2018-12-12 17:35:00 +0000")
        doseStore.insulinDeliveryStore.test_currentDate = f("2018-12-12 18:07:14 +0000")
        
        try await doseStore.addPumpEvents(pumpEvents1, lastReconciliation: f("2018-12-12 18:07:14 +0000"))
        var doseEntries = try await doseStore.insulinDeliveryStore.getDoseEntries()
        XCTAssertEqual(doseEntries.count, 1)
        XCTAssertEqual(doseEntries[0].type, .tempBasal)
        XCTAssertEqual(doseEntries[0].startDate, f("2018-12-12 17:35:00 +0000"))
        XCTAssertEqual(doseEntries[0].endDate, f("2018-12-12 18:05:00 +0000"))
        XCTAssertEqual(doseEntries[0].value, 2.125)
        XCTAssertEqual(doseEntries[0].deliveredUnits, 1.05)
        XCTAssertEqual(doseEntries[0].unit, .unitsPerHour)
        XCTAssertEqual(doseEntries[0].syncIdentifier, "1601fa23094c12")
        XCTAssertFalse(doseEntries[0].isMutable)
        
        doseEntries = try await doseStore.insulinDeliveryStore.getDoseEntries()
        XCTAssertEqual(doseEntries.count, 1)
        XCTAssertEqual(doseEntries[0].type, .tempBasal)
        XCTAssertEqual(doseEntries[0].startDate, f("2018-12-12 17:35:00 +0000"))
        XCTAssertEqual(doseEntries[0].endDate, f("2018-12-12 18:05:00 +0000"))
        XCTAssertEqual(doseEntries[0].value, 2.125)
        XCTAssertEqual(doseEntries[0].deliveredUnits, 1.05)
        XCTAssertEqual(doseEntries[0].unit, .unitsPerHour)
        XCTAssertEqual(doseEntries[0].syncIdentifier, "1601fa23094c12")
        XCTAssertFalse(doseEntries[0].isMutable)
        XCTAssertTrue(doseEntries[0].wasProgrammedByPumpUI)
        
        XCTAssertEqual(f("2018-12-12 18:05:00 +0000"), doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate)

    }

    func testAddPumpEventsKeepsDoseMetadata() async throws {
        let formatter = DateFormatter.descriptionFormatter
        let f = { (input) in
            return formatter.date(from: input)!
        }

        let doseStoreInitialization = expectation(description: "Expect DoseStore to finish initialization")
        let doseStore = await DoseStore(
            cacheStore: cacheStore,
            longestEffectDuration: .hours(4),
            syncVersion: 1,
            provenanceIdentifier: Bundle.main.bundleIdentifier!,
            onReady: { _ in doseStoreInitialization.fulfill() },
            test_currentDate: f("2018-12-12 18:07:14 +0000")
        )
        let doseStoreDelegate = DoseStoreDelegateMock()
        doseStoreDelegate.basal = BasalRateSchedule.generateTimeline(
            schedules: [(date: f("2018-12-12 00:00:00 +0000"), schedule: BasalRateSchedule(dailyItems: [RepeatingScheduleValue(startTime: 0, value: 1.0)])!)],
            startDate: f("2018-12-11 00:00:00 +0000"),
            endDate: f("2018-12-13 00:00:00 +0000")
        )
        doseStore.delegate = doseStoreDelegate
        await fulfillment(of: [doseStoreInitialization], timeout: 30)
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate = f("2018-12-12 18:00:00 +0000")
        doseStore.insulinDeliveryStore.test_currentDate = f("2018-12-12 18:07:14 +0000")

        let metadata = DoseMetadata(origin: .remote, decisionId: UUID(), activationType: .manualNoRecommendation)
        let bolus = DoseEntry(type: .bolus, startDate: f("2018-12-12 18:05:14 +0000"), value: 1.5, unit: .units, doseId: UUID(), metadata: metadata, deliveredUnits: 1.5)
        let event = NewPumpEvent(date: bolus.startDate, dose: bolus, raw: Data(hexadecimalString: "01323200ce052a0c12")!, title: "Bolus", type: .bolus)

        try await doseStore.addPumpEvents([event], lastReconciliation: f("2018-12-12 18:07:14 +0000"))

        let (_, pumpEvents) = try await doseStore.executePumpEventQuery(fromQueryAnchor: nil, limit: 10)
        XCTAssertEqual(pumpEvents.count, 1)
        XCTAssertEqual(pumpEvents[0].dose?.metadata, metadata)

        let doseEntries = try await doseStore.insulinDeliveryStore.getDoseEntries()
        let storedBolus = doseEntries.first { $0.doseId == bolus.doseId }
        XCTAssertEqual(storedBolus?.type, .bolus)
        XCTAssertEqual(storedBolus?.metadata, metadata)
    }

    func testAddPumpEventsKeepsComponentReplacement() async throws {
        let formatter = DateFormatter.descriptionFormatter
        let f = { (input) in
            return formatter.date(from: input)!
        }

        let doseStoreInitialization = expectation(description: "Expect DoseStore to finish initialization")
        let doseStore = await DoseStore(
            cacheStore: cacheStore,
            longestEffectDuration: .hours(4),
            syncVersion: 1,
            provenanceIdentifier: Bundle.main.bundleIdentifier!,
            onReady: { _ in doseStoreInitialization.fulfill() },
            test_currentDate: f("2018-12-12 18:07:14 +0000")
        )
        let doseStoreDelegate = DoseStoreDelegateMock()
        doseStoreDelegate.basal = BasalRateSchedule.generateTimeline(
            schedules: [(date: f("2018-12-12 00:00:00 +0000"), schedule: BasalRateSchedule(dailyItems: [RepeatingScheduleValue(startTime: 0, value: 1.0)])!)],
            startDate: f("2018-12-11 00:00:00 +0000"),
            endDate: f("2018-12-13 00:00:00 +0000")
        )
        doseStore.delegate = doseStoreDelegate
        await fulfillment(of: [doseStoreInitialization], timeout: 30)

        let replacement = ComponentReplacement(previous: .init(stopDate: f("2018-12-12 18:00:00 +0000"), reason: .expired), primes: [.init(target: .cannula, volume: 0.5)], expirationDate: f("2018-12-15 18:05:00 +0000"))
        let event = NewPumpEvent(date: f("2018-12-12 18:05:00 +0000"), dose: nil, raw: Data("Pod Change".utf8), title: "Pod Change", type: .replaceComponent(componentType: .pump), componentReplacement: replacement)

        try await doseStore.addPumpEvents([event], lastReconciliation: f("2018-12-12 18:07:14 +0000"))

        let (_, pumpEvents) = try await doseStore.executePumpEventQuery(fromQueryAnchor: nil, limit: 10)
        XCTAssertEqual(pumpEvents.map(\.componentReplacement), [replacement])
    }

    func testBolusStoredDuringAnotherBatchSyncIsKept() async throws {
        let formatter = DateFormatter.descriptionFormatter
        let f = { (input) in
            return formatter.date(from: input)!
        }

        let doseStoreInitialization = expectation(description: "Expect DoseStore to finish initialization")
        let doseStore = await DoseStore(
            cacheStore: cacheStore,
            longestEffectDuration: .hours(4),
            syncVersion: 1,
            provenanceIdentifier: Bundle.main.bundleIdentifier!,
            onReady: { _ in doseStoreInitialization.fulfill() },
            test_currentDate: f("2018-12-12 18:07:14 +0000")
        )
        let delegate = HeldBasalHistoryDoseStoreDelegate()
        delegate.basal = BasalRateSchedule.generateTimeline(
            schedules: [(date: f("2018-12-12 00:00:00 +0000"), schedule: BasalRateSchedule(dailyItems: [RepeatingScheduleValue(startTime: 0, value: 1.0)])!)],
            startDate: f("2018-12-11 00:00:00 +0000"),
            endDate: f("2018-12-13 00:00:00 +0000")
        )
        doseStore.delegate = delegate
        await fulfillment(of: [doseStoreInitialization], timeout: 30)
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate = f("2018-12-12 18:00:00 +0000")
        doseStore.insulinDeliveryStore.test_currentDate = f("2018-12-12 18:07:14 +0000")

        let lastReconciliation = f("2018-12-12 18:07:14 +0000")
        let raw = Data(hexadecimalString: "01323200ce052a0c12")!
        let mutableBolus = DoseEntry(type: .bolus, startDate: f("2018-12-12 18:06:00 +0000"), endDate: f("2018-12-12 18:06:40 +0000"), value: 1.0, unit: .units, deliveredUnits: 0.4, isMutable: true)
        let finalizedBolus = DoseEntry(type: .bolus, startDate: f("2018-12-12 18:06:00 +0000"), endDate: f("2018-12-12 18:06:40 +0000"), value: 1.0, unit: .units, deliveredUnits: 1.0)

        // An empty batch's sync reads the pump events, then waits on the delegate.
        let held = expectation(description: "basal history call held")
        delegate.onHeld = { held.fulfill() }
        delegate.holdNextBasalHistoryCall()
        let emptyBatch = Task {
            try await doseStore.addPumpEvents([], lastReconciliation: lastReconciliation)
        }
        await fulfillment(of: [held], timeout: 10)

        // The next batch reports a new bolus while that sync is waiting.
        let bolusBatch = Task {
            try await doseStore.addPumpEvents([NewPumpEvent(date: mutableBolus.startDate, dose: mutableBolus, raw: raw, title: "Bolus", type: .bolus)], lastReconciliation: lastReconciliation)
        }
        try await Task.sleep(for: .milliseconds(500))

        delegate.releaseHeldCall()
        try await emptyBatch.value
        try await bolusBatch.value

        var doses = try await doseStore.insulinDeliveryStore.getDoseEntries(includeMutable: true)
        XCTAssertEqual(doses.filter { $0.type == .bolus }.map(\.isMutable), [true])

        try await doseStore.addPumpEvents([NewPumpEvent(date: finalizedBolus.startDate, dose: finalizedBolus, raw: raw, title: "Bolus", type: .bolus)], lastReconciliation: lastReconciliation)

        doses = try await doseStore.insulinDeliveryStore.getDoseEntries(includeMutable: true)
        XCTAssertEqual(doses.filter { $0.type == .bolus }.map(\.deliveredUnits), [1.0])
    }

    func testBasalInsertionBetweenTempBasals() async throws {
        let start = testingDate("2018-12-12 17:00:00 +0000")
        let now = start.addingTimeInterval(.minutes(20))
        
        let doseStore = await defaultStore(testingDate: now)
        
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate = start
        
        // 2. Add a temp basal which has already ended. It should persist in InsulinDeliveryStore.
        let pumpEvents1 = [
            NewPumpEvent(
                date: start,
                dose: DoseEntry(
                    type: .tempBasal,
                    startDate: start,
                    endDate: start.addingTimeInterval(.minutes(5)),
                    value: 1.5,
                    unit: .unitsPerHour,
                    doseId: nil,
                    automatic: true),
                raw: Data(hexadecimalString: "01")!,
                title: "First Temp",
                type: .tempBasal),
            NewPumpEvent(
                date: start.addingTimeInterval(.minutes(10)),
                dose: DoseEntry(
                    type: .tempBasal,
                    startDate: start.addingTimeInterval(.minutes(10)),
                    endDate: start.addingTimeInterval(.minutes(15)),
                    value: 1.5,
                    unit: .unitsPerHour,
                    doseId: nil,
                    automatic: true),
                raw: Data(hexadecimalString: "02")!,
                title: "Second Temp",
                type: .tempBasal)
        ]
        
        
        try await doseStore.addPumpEvents(pumpEvents1, lastReconciliation: now)
        let doseEntries = try await doseStore.insulinDeliveryStore.getDoseEntries(start: start, end: start.addingTimeInterval(.minutes(20)))
        XCTAssertEqual(doseEntries.count, 3)
        XCTAssertTrue(doseEntries[0].automatic!)
        //XCTAssertTrue(doseEntries[1].automatic!)
        XCTAssertTrue(doseEntries[2].automatic!)
    }
    
    func testUnfinalizedTempBasalCrossingScheduleChange() async throws {
        let formatter = DateFormatter.descriptionFormatter
        let f = { (input) in
            return formatter.date(from: input)!
        }
        
        let doseStart = f("2018-12-12 16:45:00 +0000")
        let currentTime = doseStart.addingTimeInterval(.minutes(2))
        
        let doseStore = await defaultStore(testingDate: currentTime)
        
        doseStore.insulinDeliveryStore.test_lastImmutableBasalEndDate = doseStart //.addingTimeInterval(.minutes(-2))
        
        let pumpEvent = [
            NewPumpEvent(date: doseStart, dose: DoseEntry(type: .tempBasal, startDate: doseStart, endDate: doseStart.addingTimeInterval(.minutes(30)), value: 2.125, unit: .unitsPerHour, doseId: nil, isMutable: true), raw: Data(hexadecimalString: "1234567890")!, title: "TempBasal Test Data", type: .tempBasal)
        ]
        
        try await doseStore.addPumpEvents(pumpEvent, lastReconciliation: currentTime)
        let doseEntries = try await doseStore.insulinDeliveryStore.getDoseEntries(includeMutable: true)
        XCTAssertEqual(doseEntries.count, 1)
        XCTAssertEqual(doseEntries[0].type, .tempBasal)
        XCTAssertEqual(doseEntries[0].startDate, f("2018-12-12 16:45:00 +0000"))
        XCTAssertEqual(doseEntries[0].endDate, f("2018-12-12 17:15:00 +0000"))
        XCTAssertEqual(doseEntries[0].value, 2.125)
        XCTAssertEqual(doseEntries[0].deliveredUnits, nil)
        XCTAssertEqual(doseEntries[0].unit, .unitsPerHour)
        XCTAssertEqual(doseEntries[0].syncIdentifier, "1234567890")
        XCTAssertEqual(doseEntries[0].scheduledBasalRate, nil)
        XCTAssertTrue(doseEntries[0].isMutable)
    }
    
    func testLaggingPumpReconciliationWithReservoir() async throws {
        let now = testingDate("2024-06-04 17:20:16 +0000")
        let doseStore = await defaultStore(testingDate: now)
        
        let pumpEvents = [
            NewPumpEvent(
                date: testingDate("2024-06-04 16:56:27 +0000"),
                dose: DoseEntry(
                    type: .tempBasal,
                    startDate: testingDate("2024-06-04 16:56:27 +0000"),
                    endDate: testingDate("2024-06-04 17:01:27 +0000"),
                    value: 1.25,
                    unit: .unitsPerHour,
                    doseId: nil,
                    deliveredUnits: 0.09980625328687837,
                    syncIdentifier: "74656d70426173616c20302e36323520323032342d30362d30345431363a35363a32375a",
                    automatic: true,
                    isMutable: false
                ),
                raw: Data("74656d70426173616c20302e36323520323032342d30362d30345431363a35363a32375a".utf8),
                title: "temp basal 1",
                type: .tempBasal),
            NewPumpEvent(
                date: testingDate("2024-06-04 17:01:27 +0000"),
                dose: DoseEntry(
                    type: .tempBasal,
                    startDate: testingDate("2024-06-04 17:01:27 +0000"),
                    endDate: testingDate("2024-06-04 17:06:27 +0000"),
                    value: 0.3,
                    unit: .unitsPerHour,
                    doseId: nil,
                    deliveredUnits: 0.04986030185585366,
                    syncIdentifier: "74656d70426173616c20302e313520323032342d30362d30345431373a30313a32375a",
                    automatic: true,
                    isMutable: false
                ),
                raw: Data("74656d70426173616c20302e313520323032342d30362d30345431373a30313a32375a".utf8),
                title: "temp basal 2",
                type: .tempBasal),
            NewPumpEvent(
                date: testingDate("2024-06-04 17:06:27 +0000"),
                dose: DoseEntry(
                    type: .tempBasal,
                    startDate: testingDate("2024-06-04 17:06:27 +0000"),
                    endDate: testingDate("2024-06-04 17:36:27 +0000"),
                    value: 0,
                    unit: .unitsPerHour,
                    doseId: nil,
                    deliveredUnits: nil,
                    syncIdentifier: "74656d70426173616c20302e3020323032342d30362d30345431373a30363a32375a",
                    automatic: true,
                    isMutable: true
                ),
                raw: Data("74656d70426173616c20302e3020323032342d30362d30345431373a30363a32375a".utf8),
                title: "temp basal 3",
                type: .tempBasal),
            NewPumpEvent(
                date: testingDate("2024-06-04 17:13:44 +0000"),
                dose: DoseEntry(
                    type: .bolus,
                    startDate: testingDate("2024-06-04 17:13:44 +0000"),
                    endDate: testingDate("2024-06-04 17:14:20 +0000"),
                    value: 0.95,
                    unit: .units,
                    doseId: nil,
                    deliveredUnits: nil,
                    syncIdentifier: "626f6c757320302e393520323032342d30362d30345431373a31333a34345a",
                    automatic: false,
                    isMutable: false
                ),
                raw: Data("626f6c757320302e393520323032342d30362d30345431373a31333a34345a".utf8),
                title: "bolus1",
                type: .tempBasal),
            NewPumpEvent(
                date: testingDate("2024-06-04 17:19:59 +0000"),
                dose: DoseEntry(
                    type: .bolus,
                    startDate: testingDate("2024-06-04 17:19:59 +0000"),
                    endDate: testingDate("2024-06-04 17:22:59 +0000"),
                    value: 4.5,
                    unit: .units,
                    doseId: nil,
                    deliveredUnits: nil,
                    syncIdentifier: "626f6c757320342e3520323032342d30362d30345431373a31393a35395a",
                    automatic: false,
                    isMutable: true
                ),
                raw: Data("626f6c757320342e3520323032342d30362d30345431373a31393a35395a".utf8),
                title: "bolus1",
                type: .tempBasal)
        ]
        try await doseStore.addPumpEvents(pumpEvents, lastReconciliation: testingDate("2024-06-04 17:16:27 +0000"))
        
        // Recent reservoir values from issue report
        var reservoirReadings = [
            NewReservoirValue(startDate: testingDate("2024-06-04 17:20:15 +0000"), unitVolume: 223.0),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:20:13 +0000"), unitVolume: 223.05),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:20:11 +0000"), unitVolume: 223.1),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:20:09 +0000"), unitVolume: 223.15),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:20:07 +0000"), unitVolume: 223.2),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:20:05 +0000"), unitVolume: 223.25),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:20:03 +0000"), unitVolume: 223.3),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:20:01 +0000"), unitVolume: 223.35),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:20:00 +0000"), unitVolume: 223.4),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:20 +0000"), unitVolume: 223.45),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:18 +0000"), unitVolume: 223.5),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:16 +0000"), unitVolume: 223.55),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:14 +0000"), unitVolume: 223.6),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:12 +0000"), unitVolume: 223.65),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:10 +0000"), unitVolume: 223.7),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:08 +0000"), unitVolume: 223.75),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:06 +0000"), unitVolume: 223.8),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:04 +0000"), unitVolume: 223.85),
            NewReservoirValue(startDate: testingDate("2024-06-04 17:14:02 +0000"), unitVolume: 223.9)
        ]
        // Add more entries to make the reservoir history go back long enough to be considered continuous
        var date = reservoirReadings.last!.startDate
        var value = reservoirReadings.last!.unitVolume
        while date > now.addingTimeInterval(-.hours(6)) {
            date = date.addingTimeInterval(-.minutes(5))
            value -= 0.05
            reservoirReadings.append(NewReservoirValue(startDate: date, unitVolume: value))
        }
        
        for reading in reservoirReadings.reversed() {
            let (_, _, _) = try await doseStore.addReservoirValue(reading.unitVolume, at: reading.startDate)
        }
        
        
        let doses = try await doseStore.getNormalizedDoseEntries(start: now.addingTimeInterval(-.hours(5)), end: now.addingTimeInterval(.hours(6)))
        
        let rates = doses.map { $0.unitsPerHour }
        
        let expectedRates = [
            1.25,
            0.3,
            0.0,
            95.0,
            0.53,
            180,  // Actual rate is 90U/h, but time quantization to seconds makes this high
            90,
            90,
            90,
            90,
            90,
            90,
            90,
            90,
            0.0
        ]
        
        for (rate, expectedRate) in zip(rates, expectedRates) {
            XCTAssertEqual(rate, expectedRate, accuracy: 0.05)
        }
        
    }
    
    
    func testReservoirSingleValueUsed() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        
        let pumpEvents = [
            NewPumpEvent(
                date: testingDate("2024-10-14 16:22:07 +0000"),
                dose: DoseEntry(
                    type: .tempBasal,
                    startDate: testingDate("2024-10-14 16:22:07 +0000"),
                    endDate: testingDate("2024-10-14 16:27:07 +0000"),
                    value: 2.65,
                    unit: .unitsPerHour,
                    doseId: nil,
                    deliveredUnits: 0.02,
                    syncIdentifier: "74656d70426173616c20312e33323520323032342d31302d31345431363a32323a30375a",
                    automatic: true,
                    isMutable: false
                ),
                raw: Data("74656d70426173616c20312e33323520323032342d31302d31345431363a32323a30375a".utf8),
                title: "temp basal 1",
                type: .tempBasal),
            NewPumpEvent(
                date: testingDate("2024-10-14 16:27:07 +0000"),
                dose: DoseEntry(
                    type: .tempBasal,
                    startDate: testingDate(" 2024-10-14 16:27:07 +0000"),
                    endDate: testingDate("2024-10-14 16:36:20 +0000"),
                    value: 5.0,
                    unit: .unitsPerHour,
                    doseId: nil,
                    deliveredUnits: 0.75,
                    syncIdentifier: "74656d70426173616c20322e3520323032342d31302d31345431363a32373a30375a",
                    automatic: true,
                    isMutable: false
                ),
                raw: Data("74656d70426173616c20322e3520323032342d31302d31345431363a32373a30375a".utf8),
                title: "temp basal 1",
                type: .tempBasal)
        ]
        
        // pump events reconciliation happened just before last reservoir reading
        let lastPumpEventsReconciliation = testingDate("2024-10-14 16:37:08 +0000").addingTimeInterval(-0.1)
        try await doseStore.addPumpEvents(pumpEvents, lastReconciliation: lastPumpEventsReconciliation)
        
        
        var reservoirReadings = [
            NewReservoirValue(startDate: testingDate("2024-10-14 16:37:08 +0000"), unitVolume: 102.55000000000132),
            NewReservoirValue(startDate: testingDate("2024-10-14 16:32:07 +0000"), unitVolume: 103.30000000000132),
            NewReservoirValue(startDate: testingDate("2024-10-14 16:27:07 +0000"), unitVolume: 103.50000000000132),
            NewReservoirValue(startDate: testingDate("2024-10-14 16:17:07 +0000"), unitVolume: 103.95000000000132),
            NewReservoirValue(startDate: testingDate("2024-10-14 16:07:07 +0000"), unitVolume: 104.40000000000133),
            NewReservoirValue(startDate: testingDate("2024-10-14 16:02:07 +0000"), unitVolume: 104.50000000000132),
            NewReservoirValue(startDate: testingDate("2024-10-14 15:52:07 +0000"), unitVolume: 104.70000000000132),
            NewReservoirValue(startDate: testingDate("2024-10-14 15:47:07 +0000"), unitVolume: 104.80000000000132),
            NewReservoirValue(startDate: testingDate("2024-10-14 15:37:07 +0000"), unitVolume: 104.90000000000131),
            NewReservoirValue(startDate: testingDate("2024-10-14 15:27:07 +0000"), unitVolume: 105.10000000000132),
            NewReservoirValue(startDate: testingDate("2024-10-14 15:17:07 +0000"), unitVolume: 105.20000000000131),
            NewReservoirValue(startDate: testingDate("2024-10-14 15:07:07 +0000"), unitVolume: 105.3000000000013),
            NewReservoirValue(startDate: testingDate("2024-10-14 14:57:07 +0000"), unitVolume: 105.4000000000013),
            NewReservoirValue(startDate: testingDate("2024-10-14 14:42:07 +0000"), unitVolume: 105.7500000000013),
            NewReservoirValue(startDate: testingDate("2024-10-14 14:37:07 +0000"), unitVolume: 105.85000000000129),
            NewReservoirValue(startDate: testingDate("2024-10-14 14:27:07 +0000"), unitVolume: 106.10000000000129),
            NewReservoirValue(startDate: testingDate("2024-10-14 14:22:07 +0000"), unitVolume: 106.20000000000128),
            NewReservoirValue(startDate: testingDate("2024-10-14 14:17:07 +0000"), unitVolume: 106.30000000000128),
            NewReservoirValue(startDate: testingDate("2024-10-14 14:12:07 +0000"), unitVolume: 106.40000000000127)
        ]
        
        // Add more entries to make the reservoir history go back long enough to be considered continuous
        var date = reservoirReadings.last!.startDate
        var value = reservoirReadings.last!.unitVolume
        while date > now.addingTimeInterval(-.hours(6)) {
            date = date.addingTimeInterval(-.minutes(5))
            value -= 0.05
            reservoirReadings.append(NewReservoirValue(startDate: date, unitVolume: value))
        }
        
        for reading in reservoirReadings.reversed() {
            let (_, _, _) = try await doseStore.addReservoirValue(reading.unitVolume, at: reading.startDate)
        }
        
        let doses = try await doseStore.getNormalizedDoseEntries(start: now.addingTimeInterval(-.hours(6)), end: now)
        XCTAssertEqual(3, doses.count)
        
        XCTAssertEqual(0.02, doses[0].deliveredUnits!, accuracy: 0.01) // First temp basal
        XCTAssertEqual(0.41, doses[1].deliveredUnits!, accuracy: 0.01) // Part of second temp
        XCTAssertEqual(0.75, doses[2].deliveredUnits!, accuracy: 0.01) // Reservoir
    }

    // A pod deactivation leaves a suspend with no resume. A Medtronic pump added afterwards reports
    // BasalProfileStart (.basal) events, which do not close it.
    private func podSuspendThenMedtronicEvents(now: Date, resumeAt resumeDate: Date?) -> [NewPumpEvent] {
        var events = [
            NewPumpEvent(date: now - .hours(3), dose: DoseEntry(suspendDate: now - .hours(3)), raw: Data("pod suspend".utf8), title: "Suspend"),
            NewPumpEvent(date: now - .hours(2), dose: DoseEntry(type: .basal, startDate: now - .hours(2), endDate: now + .hours(22), value: 0.75, unit: .unitsPerHour), raw: Data("mdt basal profile start".utf8), title: "BasalProfileStart"),
            NewPumpEvent(date: now - .hours(1), dose: DoseEntry(type: .bolus, startDate: now - .hours(1), endDate: now - .hours(1), value: 1.0, unit: .units, deliveredUnits: 1.0), raw: Data("mdt bolus".utf8), title: "Bolus"),
        ]
        if let resumeDate {
            events.insert(NewPumpEvent(date: resumeDate, dose: DoseEntry(resumeDate: resumeDate), raw: Data("resume".utf8), title: "Resume"), at: 1)
        }
        return events
    }

    func testSuspendWithoutResumeCountsLaterBasalDeliveryAsSuspended() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents(podSuspendThenMedtronicEvents(now: now, resumeAt: nil), lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6))

        let suspend = try XCTUnwrap(doses.first { $0.type == .suspend })
        XCTAssertEqual(suspend.startDate, now - .hours(3))
        XCTAssertGreaterThan(suspend.endDate, now + .hours(6))
        XCTAssertFalse(doses.contains { $0.type == .basal && $0.startDate >= now - .hours(3) && $0.endDate <= now })
    }

    func testResumeEndsTheSuspendBeforeLaterBasalDelivery() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents(podSuspendThenMedtronicEvents(now: now, resumeAt: now - .hours(2)), lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6))

        let suspend = try XCTUnwrap(doses.first { $0.type == .suspend })
        XCTAssertEqual(suspend.endDate, now - .hours(2))
    }

    private func added(_ date: Date) -> NewPumpEvent {
        NewPumpEvent(date: date, dose: nil, raw: Data("added \(date)".utf8), title: "Pump Added", type: .pumpAdded)
    }

    func testPumpAddedEndsAnOpenSuspend() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents(podSuspendThenMedtronicEvents(now: now, resumeAt: nil) + [added(now - .hours(2))], lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6), end: now)
        let suspend = try XCTUnwrap(doses.first { $0.type == .suspend })
        XCTAssertEqual(suspend.endDate, now - .hours(2))
        XCTAssertTrue(doses.contains { $0.type == .basal && $0.startDate == now - .hours(2) })
    }

    func testPumpAddedEndsTheRemovalSuspendEarly() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents([removal(now - .minutes(50)), added(now - .minutes(40))], lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6), end: now)
        let suspends = doses.filter { $0.type == .suspend }
        XCTAssertEqual(suspends.count, 1)
        XCTAssertEqual(suspends.first?.endDate, now - .minutes(40))
    }

    func testPumpAddedWhileSuspendedStaysSuspended() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        let start = now - .minutes(30)
        let suspend = NewPumpEvent(date: start, dose: DoseEntry(suspendDate: start), raw: Data("new pump suspend".utf8), title: "Suspend")
        try await doseStore.addPumpEvents([removal(now - .hours(3)), suspend, added(start)], lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6))
        let newPumpSuspend = try XCTUnwrap(doses.first { $0.type == .suspend && $0.startDate == start })
        XCTAssertGreaterThan(newPumpSuspend.endDate, now)
    }

    func testPumpAddedWithNothingOpenAddsNoDoses() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents([added(now - .minutes(30))], lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6), end: now)
        XCTAssertFalse(doses.contains { $0.type == .suspend || $0.type == .resume })
    }

    func testPumpAddedDoesNotMoveTheHistoryQueryDate() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents(podSuspendThenMedtronicEvents(now: now, resumeAt: nil), lastReconciliation: now - .hours(1))
        let queryDate = doseStore.pumpEventQueryAfterDate

        try await doseStore.addPumpEvents([added(now - .minutes(10))], lastReconciliation: now - .hours(1), replacePendingEvents: false)
        XCTAssertEqual(doseStore.pumpEventQueryAfterDate, queryDate)

        let ready = expectation(description: "reloaded store ready")
        let reloadedStore = await DoseStore(cacheStore: cacheStore, provenanceIdentifier: "test", onReady: { _ in ready.fulfill() }, test_currentDate: now)
        await fulfillment(of: [ready], timeout: 2)
        XCTAssertEqual(reloadedStore.pumpEventQueryAfterDate, queryDate)
    }

    private func removal(_ date: Date) -> NewPumpEvent {
        NewPumpEvent(date: date, dose: nil, raw: Data("removed \(date)".utf8), title: "Pump Removed", type: .pumpRemoved)
    }

    func testPumpRemovalEndsTheSuspendAfterAnHour() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        let suspend = NewPumpEvent(date: now - .hours(3), dose: DoseEntry(suspendDate: now - .hours(3)), raw: Data("pod suspend".utf8), title: "Suspend")
        try await doseStore.addPumpEvents([suspend, removal(now - .hours(3))], lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6), end: now)
        let suspends = doses.filter { $0.type == .suspend }
        XCTAssertEqual(suspends.count, 1)
        XCTAssertEqual(suspends.first?.startDate, now - .hours(3))
        XCTAssertEqual(suspends.first?.endDate, now - .hours(2))
    }

    func testSecondRemovalWithNoPumpActivityAddsNothing() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents([removal(now - .hours(3)), removal(now - .hours(1))], lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6), end: now)
        let suspends = doses.filter { $0.type == .suspend }
        XCTAssertEqual(suspends.count, 1)
        XCTAssertEqual(suspends.first?.endDate, now - .hours(2))
    }

    func testPumpRemovalWithoutASuspendStopsDeliveryForAnHour() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents([removal(now - .minutes(20))], lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6))
        let suspend = try XCTUnwrap(doses.first { $0.type == .suspend })
        XCTAssertEqual(suspend.startDate, now - .minutes(20))
        XCTAssertEqual(suspend.endDate, now + .minutes(40))
    }

    func testNewPumpDeliveryEndsTheRemovalSuspendEarly() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        let temp = NewPumpEvent(date: now - .minutes(30), dose: DoseEntry(type: .tempBasal, startDate: now - .minutes(30), endDate: now, value: 1.0, unit: .unitsPerHour), raw: Data("temp".utf8), title: "TempBasal")
        try await doseStore.addPumpEvents([removal(now - .minutes(50)), temp], lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6), end: now)
        let suspend = try XCTUnwrap(doses.first { $0.type == .suspend })
        XCTAssertEqual(suspend.endDate, now - .minutes(30))
    }

    func testRemovalDoesNotEndTheNewPumpsOwnSuspend() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        let resume = NewPumpEvent(date: now - .minutes(80), dose: DoseEntry(resumeDate: now - .minutes(80)), raw: Data("new pod resume".utf8), title: "Resume")
        let suspend = NewPumpEvent(date: now - .minutes(70), dose: DoseEntry(suspendDate: now - .minutes(70)), raw: Data("new pod suspend".utf8), title: "Suspend")
        try await doseStore.addPumpEvents([removal(now - .minutes(90)), resume, suspend], lastReconciliation: now)

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6))
        let newPumpSuspend = try XCTUnwrap(doses.first { $0.type == .suspend && $0.startDate == now - .minutes(70) })
        XCTAssertGreaterThan(newPumpSuspend.endDate, now)
    }

    func testPumpRemovalDoesNotMoveTheHistoryQueryDate() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents(podSuspendThenMedtronicEvents(now: now, resumeAt: nil), lastReconciliation: now - .hours(1))
        let queryDate = doseStore.pumpEventQueryAfterDate

        try await doseStore.addPumpEvents([removal(now - .minutes(10))], lastReconciliation: now - .hours(1), replacePendingEvents: false)
        XCTAssertEqual(doseStore.pumpEventQueryAfterDate, queryDate)

        let ready = expectation(description: "reloaded store ready")
        let reloadedStore = await DoseStore(cacheStore: cacheStore, provenanceIdentifier: "test", onReady: { _ in ready.fulfill() }, test_currentDate: now)
        await fulfillment(of: [ready], timeout: 2)
        XCTAssertEqual(reloadedStore.pumpEventQueryAfterDate, queryDate)
    }

    private func suspendThenRemoval(now: Date, into doseStore: DoseStore) async throws {
        let suspend = NewPumpEvent(date: now - .minutes(50), dose: DoseEntry(suspendDate: now - .minutes(50)), raw: Data("pod suspend".utf8), title: "Suspend")
        try await doseStore.addPumpEvents([suspend], lastReconciliation: now)
        try await doseStore.addPumpEvents([removal(now - .minutes(40))], lastReconciliation: now, replacePendingEvents: false)
    }

    func testRemovingASuspendedPumpKeepsTheSavedSuspend() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await suspendThenRemoval(now: now, into: doseStore)

        let saved = try await doseStore.insulinDeliveryStore.getDoseEntries(includeMutable: true)
        let suspend = try XCTUnwrap(saved.first { $0.type == .suspend })
        XCTAssertEqual(suspend.startDate, now - .minutes(50))
        XCTAssertFalse(saved.contains { $0.type != .suspend && $0.endDate > now - .minutes(50) })

        let doses = try await doseStore.getNormalizedDoseEntries(start: now - .hours(6))
        XCTAssertEqual(doses.filter { $0.type == .suspend }.map(\.endDate), [now + .minutes(20)])
    }

    func testRemovingASuspendedPumpEndsTheSavedSuspendAfterAnHourWithNoNewPump() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await suspendThenRemoval(now: now, into: doseStore)

        let later = now + .hours(3)
        let ready = expectation(description: "later store ready")
        let laterStore = await DoseStore(cacheStore: cacheStore, provenanceIdentifier: "test", onReady: { _ in ready.fulfill() }, test_currentDate: later)
        await fulfillment(of: [ready], timeout: 2)

        let doses = try await laterStore.getNormalizedDoseEntries(start: now - .hours(6))
        XCTAssertEqual(doses.filter { $0.type == .suspend }.map(\.endDate), [now + .minutes(20)])
    }

    func testRemovalSuspendIsNotSavedBeforeThePumpsOwnSuspendArrives() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents([removal(now - .minutes(40))], lastReconciliation: now - .minutes(45), replacePendingEvents: false)
        var saved = try await doseStore.insulinDeliveryStore.getDoseEntries(includeMutable: true)
        XCTAssertFalse(saved.contains { $0.type == .suspend })

        let suspend = NewPumpEvent(date: now - .minutes(42), dose: DoseEntry(suspendDate: now - .minutes(42)), raw: Data("pod suspend".utf8), title: "Suspend")
        try await doseStore.addPumpEvents([suspend], lastReconciliation: now - .minutes(45), replacePendingEvents: false)
        saved = try await doseStore.insulinDeliveryStore.getDoseEntries(includeMutable: true)
        XCTAssertEqual(saved.filter { $0.type == .suspend }.map(\.startDate), [now - .minutes(42)])
    }

    func testRemovalWithoutASuspendSavesItsSuspendWhenTheNewPumpDelivers() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await doseStore.addPumpEvents([removal(now - .minutes(40))], lastReconciliation: now - .minutes(45), replacePendingEvents: false)
        let tempBasal = NewPumpEvent(date: now - .minutes(20), dose: DoseEntry(type: .tempBasal, startDate: now - .minutes(20), endDate: now - .minutes(10), value: 1, unit: .unitsPerHour), raw: Data("new pump temp".utf8), title: "Temp Basal")
        try await doseStore.addPumpEvents([tempBasal], lastReconciliation: now, replacePendingEvents: false)

        let saved = try await doseStore.insulinDeliveryStore.getDoseEntries(includeMutable: true)
        let suspend = try XCTUnwrap(saved.first { $0.type == .suspend })
        XCTAssertEqual(suspend.startDate, now - .minutes(40))
        XCTAssertEqual(suspend.endDate, now - .minutes(20))
        XCTAssertFalse(saved.contains { $0.type != .suspend && $0.endDate > now - .minutes(40) && $0.startDate < now - .minutes(20) })
    }

    func testRemovingASuspendedPumpSavesTheSuspendUntilTheNewPumpResumes() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)
        try await suspendThenRemoval(now: now, into: doseStore)
        let resume = NewPumpEvent(date: now - .minutes(20), dose: DoseEntry(resumeDate: now - .minutes(20)), raw: Data("new pump resume".utf8), title: "Resume")
        try await doseStore.addPumpEvents([resume], lastReconciliation: now, replacePendingEvents: false)

        let saved = try await doseStore.insulinDeliveryStore.getDoseEntries(includeMutable: true)
        let suspend = try XCTUnwrap(saved.first { $0.type == .suspend })
        XCTAssertEqual(suspend.startDate, now - .minutes(50))
        XCTAssertEqual(suspend.endDate, now - .minutes(20))
        XCTAssertFalse(suspend.isMutable)
        XCTAssertFalse(saved.contains { $0.type != .suspend && $0.endDate > now - .minutes(50) && $0.startDate < now - .minutes(20) })
    }

    func testPumpReplacementSeparatesReservoirValues() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)

        _ = try await doseStore.addReservoirValue(12.0, at: now.addingTimeInterval(-.minutes(20)))
        _ = try await doseStore.addReservoirValue(11.5, at: now.addingTimeInterval(-.minutes(15)))
        XCTAssertEqual(doseStore.lastReservoirValue?.unitVolume, 11.5)

        let podChange = NewPumpEvent(date: now.addingTimeInterval(-.minutes(10)), dose: nil, raw: Data("Pod Change".utf8), title: "Pod Change", type: .replaceComponent(componentType: .pump))
        try await doseStore.addPumpEvents([podChange], lastReconciliation: now)

        XCTAssertNil(doseStore.lastReservoirValue)
        let history = try await doseStore.getReservoirValues(since: now.addingTimeInterval(-.hours(1)))
        XCTAssertEqual(history.map(\.unitVolume), [11.5, 12.0])

        let reloadedStore = await defaultStore(testingDate: now)
        XCTAssertNil(reloadedStore.lastReservoirValue)

        let (value, previousValue, _) = try await doseStore.addReservoirValue(49.0, at: now.addingTimeInterval(-.minutes(5)))
        XCTAssertEqual(value.unitVolume, 49.0)
        XCTAssertNil(previousValue)
        XCTAssertEqual(doseStore.lastReservoirValue?.unitVolume, 49.0)
    }

    func testInfusionSetReplacementKeepsReservoirValues() async throws {
        let now = testingDate("2024-10-14 16:37:08 +0000")
        let doseStore = await defaultStore(testingDate: now)

        _ = try await doseStore.addReservoirValue(11.5, at: now.addingTimeInterval(-.minutes(15)))

        let setChange = NewPumpEvent(date: now.addingTimeInterval(-.minutes(10)), dose: nil, raw: Data("Set Change".utf8), title: "Set Change", type: .replaceComponent(componentType: .infusionSet))
        try await doseStore.addPumpEvents([setChange], lastReconciliation: now)

        XCTAssertEqual(doseStore.lastReservoirValue?.unitVolume, 11.5)
    }

    func testReservoirAccounting() async throws {
        let now = testingDate("2026-12-01 12:00:00 +0000")
        let schedule = BasalRateSchedule(dailyItems: [RepeatingScheduleValue(startTime: 0, value: 1.0)])
        let doseStore = await defaultStore(testingDate: now, basalRateSchedule: schedule)
        func at(_ minutes: Double) -> Date { now.addingTimeInterval(.minutes(minutes)) }

        _ = try await doseStore.addReservoirValue(100, at: at(-60))
        _ = try await doseStore.addReservoirValue(97.5, at: at(-30))
        // A refill
        _ = try await doseStore.addReservoirValue(200, at: at(-20))
        // 10 minutes of basal and nothing else on record, but the reservoir dropped by a unit
        _ = try await doseStore.addReservoirValue(199, at: at(-10))

        let bolus = DoseEntry(type: .bolus, startDate: at(-50), endDate: at(-49), value: 2, unit: .units, deliveredUnits: 2)
        try await doseStore.addPumpEvents([NewPumpEvent(date: bolus.startDate, dose: bolus, raw: Data("bolus".utf8), title: "Bolus")], lastReconciliation: now)

        let accounting = try await doseStore.getReservoirAccounting(since: at(-120))

        XCTAssertEqual(accounting.map(\.startDate), [at(-60), at(-20)])
        XCTAssertEqual(accounting[0].measuredUnits, 2.5, accuracy: 0.0001)
        XCTAssertEqual(accounting[0].expectedUnits, 2.5, accuracy: 0.0001)
        XCTAssertEqual(accounting[1].measuredUnits, 1, accuracy: 0.0001)
        XCTAssertEqual(accounting[1].difference, 1 - 10.0 / 60, accuracy: 0.0001)
        // Saved basal starts at the first pump event, 10 minutes into this pair
        XCTAssertEqual(try XCTUnwrap(accounting[0].savedUnits), 2 + 20.0 / 60, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(accounting[1].savedUnits), 10.0 / 60, accuracy: 0.0001)

        let report = await doseStore.generateDiagnosticReport()
        XCTAssertTrue(report.contains("* intervals: 2, measuredUnits: 3.500, expectedUnits: 2.667, difference: 0.833, largestIntervalDifference: 0.833"), report)
    }

    func testReservoirAccountingLeavesOutAPrime() async throws {
        let now = testingDate("2026-12-01 12:00:00 +0000")
        let doseStore = await defaultStore(testingDate: now)

        _ = try await doseStore.addReservoirValue(100, at: now.addingTimeInterval(-.minutes(30)))
        _ = try await doseStore.addReservoirValue(90, at: now.addingTimeInterval(-.minutes(20)))
        _ = try await doseStore.addReservoirValue(89.9, at: now.addingTimeInterval(-.minutes(10)))
        let prime = NewPumpEvent(date: now.addingTimeInterval(-.minutes(25)), dose: nil, raw: Data("prime".utf8), title: "Prime", type: .prime)
        try await doseStore.addPumpEvents([prime], lastReconciliation: now)

        let accounting = try await doseStore.getReservoirAccounting(since: now.addingTimeInterval(-.hours(1)))
        XCTAssertEqual(accounting.map(\.startDate), [now.addingTimeInterval(-.minutes(20))])
    }

    func testReportsAreJournaledAsReceived() async throws {
        let now = testingDate("2026-12-01 12:00:00 +0000")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = PumpReportJournal(directory: directory)
        let doseStore = await DoseStore(cacheStore: cacheStore, provenanceIdentifier: "test", reportJournal: journal, test_currentDate: now)
        doseStore.delegate = doseStoreDelegate

        let bolus = DoseEntry(type: .bolus, startDate: now.addingTimeInterval(-.minutes(5)), endDate: now.addingTimeInterval(-.minutes(4)), value: 2, unit: .units, isMutable: true)
        let event = NewPumpEvent(date: bolus.startDate, dose: bolus, raw: Data("bolus".utf8), title: "Bolus")
        let lastReconciliation = now.addingTimeInterval(-.minutes(1))

        try await doseStore.addPumpEvents([event], lastReconciliation: lastReconciliation, replacePendingEvents: false)
        _ = try await doseStore.addReservoirValue(150, at: lastReconciliation)
        try await doseStore.addPumpEvents([], lastReconciliation: now)

        XCTAssertEqual(journal.reports(since: .distantPast), [
            PumpReport(receivedAt: now, content: .pumpEvents([event], lastReconciliation: lastReconciliation, replacePendingEvents: false)),
            PumpReport(receivedAt: now, content: .reservoir(units: 150, date: lastReconciliation)),
            PumpReport(receivedAt: now, content: .pumpEvents([], lastReconciliation: now, replacePendingEvents: true)),
        ])

        let report = await doseStore.generateDiagnosticReport()
        XCTAssertTrue(report.contains("### PumpReportJournal"))
    }
}

class DoseStoreQueryAnchorTests: XCTestCase {
    
    var rawValue: DoseStore.QueryAnchor.RawValue = [
        "modificationCounter": Int64(123)
    ]
    
    func testInitializerDefault() {
        let queryAnchor = DoseStore.QueryAnchor()
        XCTAssertEqual(queryAnchor.modificationCounter, 0)
    }
    
    func testInitializerRawValue() {
        let queryAnchor = DoseStore.QueryAnchor(rawValue: rawValue)
        XCTAssertNotNil(queryAnchor)
        XCTAssertEqual(queryAnchor?.modificationCounter, 123)
    }
    
    func testInitializerRawValueMissingModificationCounter() {
        rawValue["modificationCounter"] = nil
        XCTAssertNil(DoseStore.QueryAnchor(rawValue: rawValue))
    }
    
    func testInitializerRawValueInvalidModificationCounter() {
        rawValue["modificationCounter"] = "123"
        XCTAssertNil(DoseStore.QueryAnchor(rawValue: rawValue))
    }
    
    func testRawValueWithDefault() {
        let rawValue = DoseStore.QueryAnchor().rawValue
        XCTAssertEqual(rawValue.count, 1)
        XCTAssertEqual(rawValue["modificationCounter"] as? Int64, Int64(0))
    }
    
    func testRawValueWithNonDefault() {
        var queryAnchor = DoseStore.QueryAnchor()
        queryAnchor.modificationCounter = 123
        let rawValue = queryAnchor.rawValue
        XCTAssertEqual(rawValue.count, 1)
        XCTAssertEqual(rawValue["modificationCounter"] as? Int64, Int64(123))
    }
    
}

class DoseStoreQueryTests: PersistenceControllerTestCase {
    
    let insulinModel = WalshInsulinModel(actionDuration: .hours(4))
    let basalProfile = BasalRateSchedule(rawValue: ["timeZone": -28800, "items": [["value": 0.75, "startTime": 0.0], ["value": 0.8, "startTime": 10800.0], ["value": 0.85, "startTime": 32400.0], ["value": 1.0, "startTime": 68400.0]]])
    let insulinSensitivitySchedule = InsulinSensitivitySchedule(rawValue: ["unit": "mg/dL", "timeZone": -28800, "items": [["value": 40.0, "startTime": 0.0], ["value": 35.0, "startTime": 21600.0], ["value": 40.0, "startTime": 57600.0]]])
    
    var doseStore: DoseStore!
    var queryAnchor: DoseStore.QueryAnchor!
    var limit: Int!
    
    override func setUp() async throws {
        try await super.setUp()

        doseStore = await DoseStore(cacheStore: cacheStore,
                              longestEffectDuration: insulinModel.effectDuration,
                              provenanceIdentifier: Bundle.main.bundleIdentifier!)

        queryAnchor = DoseStore.QueryAnchor()
        limit = Int.max
    }
    
    override func tearDown() async throws {
        limit = nil
        queryAnchor = nil
        doseStore = nil
        
        try await super.tearDown()
    }

    func testPumpEventEmptyWithDefaultQueryAnchor() async throws {
        let (anchor, data) = try await doseStore.executePumpEventQuery(fromQueryAnchor: queryAnchor, limit: limit)
        XCTAssertEqual(anchor.modificationCounter, 0)
        XCTAssertEqual(data.count, 0)
    }
    
    func testPumpEventEmptyWithMissingQueryAnchor() async throws {
        queryAnchor = nil
        
        let (anchor, data) = try await doseStore.executePumpEventQuery(fromQueryAnchor: queryAnchor, limit: limit)
        XCTAssertEqual(anchor.modificationCounter, 0)
        XCTAssertEqual(data.count, 0)
    }
    
    func testPumpEventEmptyWithNonDefaultQueryAnchor() async throws {
        queryAnchor.modificationCounter = 1
        
        let (anchor, data) = try await doseStore.executePumpEventQuery(fromQueryAnchor: queryAnchor, limit: limit)
        XCTAssertEqual(anchor.modificationCounter, 1)
        XCTAssertEqual(data.count, 0)
    }
    
    func testPumpEventDataWithUnusedQueryAnchor() async throws {
        let syncIdentifiers = [generateSyncIdentifier(), generateSyncIdentifier(), generateSyncIdentifier()]
        
        addPumpEventData(withSyncIdentifiers: syncIdentifiers)

        let (anchor, data) = try await doseStore.executePumpEventQuery(fromQueryAnchor: queryAnchor, limit: limit)
        XCTAssertEqual(anchor.modificationCounter, 3)
        XCTAssertEqual(data.count, 3)
        for (index, syncIdentifier) in syncIdentifiers.enumerated() {
            XCTAssertEqual(data[index].raw?.hexadecimalString, syncIdentifier)
        }
    }
    
    func testPumpEventDataWithStaleQueryAnchor() async throws {
        let syncIdentifiers = [generateSyncIdentifier(), generateSyncIdentifier(), generateSyncIdentifier()]
        
        addPumpEventData(withSyncIdentifiers: syncIdentifiers)

        queryAnchor.modificationCounter = 2
        
        let (anchor, data) = try await doseStore.executePumpEventQuery(fromQueryAnchor: queryAnchor, limit: limit)
        XCTAssertEqual(anchor.modificationCounter, 3)
        XCTAssertEqual(data.count, 1)
        XCTAssertEqual(data[0].raw?.hexadecimalString, syncIdentifiers[2])
    }
    
    func testPumpEventDataWithCurrentQueryAnchor() async throws {
        let syncIdentifiers = [generateSyncIdentifier(), generateSyncIdentifier(), generateSyncIdentifier()]
        
        addPumpEventData(withSyncIdentifiers: syncIdentifiers)

        queryAnchor.modificationCounter = 3
        
        let (anchor, data) = try await doseStore.executePumpEventQuery(fromQueryAnchor: queryAnchor, limit: limit)
        XCTAssertEqual(anchor.modificationCounter, 3)
        XCTAssertEqual(data.count, 0)
    }
    
    func testPumpEventDataWithLimitCoveredByData() async throws {
        let syncIdentifiers = [generateSyncIdentifier(), generateSyncIdentifier(), generateSyncIdentifier()]
        
        addPumpEventData(withSyncIdentifiers: syncIdentifiers)

        limit = 2
        
        let (anchor, data) = try await doseStore.executePumpEventQuery(fromQueryAnchor: queryAnchor, limit: limit)
        XCTAssertEqual(anchor.modificationCounter, 2)
        XCTAssertEqual(data.count, 2)
        XCTAssertEqual(data[0].raw?.hexadecimalString, syncIdentifiers[0])
        XCTAssertEqual(data[1].raw?.hexadecimalString, syncIdentifiers[1])
    }
    
    private func addPumpEventData(withSyncIdentifiers syncIdentifiers: [String]) {
        cacheStore.managedObjectContext.performAndWait {
            for syncIdentifier in syncIdentifiers {
                let pumpEvent = PumpEvent(context: self.cacheStore.managedObjectContext)
                pumpEvent.date = Date()
                pumpEvent.type = PumpEventType.allCases.randomElement()!
                pumpEvent.raw = Data(hexadecimalString: syncIdentifier)
                
                self.cacheStore.save()
            }
        }
    }
    
    private func generateSyncIdentifier() -> String {
        return UUID().data.hexadecimalString
    }
    
}

class DoseStoreCriticalEventLogTests: PersistenceControllerTestCase {
    let insulinModel = WalshInsulinModel(actionDuration: .hours(4))
    let basalProfile = BasalRateSchedule(rawValue: ["timeZone": -28800, "items": [["value": 0.75, "startTime": 0.0], ["value": 0.8, "startTime": 10800.0], ["value": 0.85, "startTime": 32400.0], ["value": 1.0, "startTime": 68400.0]]])
    let insulinSensitivitySchedule = InsulinSensitivitySchedule(rawValue: ["unit": "mg/dL", "timeZone": -28800, "items": [["value": 40.0, "startTime": 0.0], ["value": 35.0, "startTime": 21600.0], ["value": 40.0, "startTime": 57600.0]]])

    var doseStore: DoseStore!
    var outputStream: MockOutputStream!
    var progress: Progress!
    
    override func setUp() async throws {
        try await super.setUp()

        let persistedDate = dateFormatter.date(from: "2100-01-02T03:00:00Z")!
        let url = URL(string: "http://a.b.com")!
        let events = [PersistedPumpEvent(date: dateFormatter.date(from: "2100-01-02T03:08:00Z")!, persistedDate: persistedDate, dose: nil, isUploaded: false, objectIDURL: url, raw: nil, title: nil, type: nil),
                      PersistedPumpEvent(date: dateFormatter.date(from: "2100-01-02T03:10:00Z")!, persistedDate: persistedDate, dose: nil, isUploaded: false, objectIDURL: url, raw: nil, title: nil, type: nil),
                      PersistedPumpEvent(date: dateFormatter.date(from: "2100-01-02T03:04:00Z")!, persistedDate: persistedDate, dose: nil, isUploaded: false, objectIDURL: url, raw: nil, title: nil, type: nil),
                      PersistedPumpEvent(date: dateFormatter.date(from: "2100-01-02T03:06:00Z")!, persistedDate: persistedDate, dose: nil, isUploaded: false, objectIDURL: url, raw: nil, title: nil, type: nil),
                      PersistedPumpEvent(date: dateFormatter.date(from: "2100-01-02T03:02:00Z")!, persistedDate: persistedDate, dose: nil, isUploaded: false, objectIDURL: url, raw: nil, title: nil, type: nil)]

        let semaphore = DispatchSemaphore(value: 0)

        doseStore = await DoseStore(cacheStore: cacheStore,
                              longestEffectDuration: insulinModel.effectDuration,
                              provenanceIdentifier: Bundle.main.bundleIdentifier!, onReady: { error in
                                    semaphore.signal()
                                }
        )

        try await doseStore.addPumpEvents(events: events)

        outputStream = MockOutputStream()
        progress = Progress()
    }

    override func tearDown() async throws {
        doseStore = nil

        try await super.tearDown()
    }
    
    func testExportProgressTotalUnitCount() {
        switch doseStore.exportProgressTotalUnitCount(startDate: dateFormatter.date(from: "2100-01-02T03:03:00Z")!,
                                                      endDate: dateFormatter.date(from: "2100-01-02T03:09:00Z")!) {
        case .failure(let error):
            XCTFail("Unexpected failure: \(error)")
        case .success(let progressTotalUnitCount):
            XCTAssertEqual(progressTotalUnitCount, 3 * 1)
        }
    }
    
    func testExportProgressTotalUnitCountEmpty() {
        switch doseStore.exportProgressTotalUnitCount(startDate: dateFormatter.date(from: "2100-01-02T03:00:00Z")!,
                                                      endDate: dateFormatter.date(from: "2100-01-02T03:01:00Z")!) {
        case .failure(let error):
            XCTFail("Unexpected failure: \(error)")
        case .success(let progressTotalUnitCount):
            XCTAssertEqual(progressTotalUnitCount, 0)
        }
    }

    func testExport() {
        XCTAssertNil(doseStore.export(startDate: dateFormatter.date(from: "2100-01-02T03:03:00Z")!,
                                      endDate: dateFormatter.date(from: "2100-01-02T03:09:00Z")!,
                                      to: outputStream,
                                      progress: progress))
        XCTAssertEqual(outputStream.string, """
[
{"createdAt":"2100-01-02T03:00:00.000Z","date":"2100-01-02T03:08:00.000Z","duration":0,"insulinType":0,"modificationCounter":1,"mutable":false,"uploaded":false,"wasProgrammedByPumpUI":false},
{"createdAt":"2100-01-02T03:00:00.000Z","date":"2100-01-02T03:04:00.000Z","duration":0,"insulinType":0,"modificationCounter":3,"mutable":false,"uploaded":false,"wasProgrammedByPumpUI":false},
{"createdAt":"2100-01-02T03:00:00.000Z","date":"2100-01-02T03:06:00.000Z","duration":0,"insulinType":0,"modificationCounter":4,"mutable":false,"uploaded":false,"wasProgrammedByPumpUI":false}
]
"""
        )
        XCTAssertEqual(progress.completedUnitCount, 3 * 1)
    }
    
    func testExportEmpty() {
        XCTAssertNil(doseStore.export(startDate: dateFormatter.date(from: "2100-01-02T03:00:00Z")!,
                                      endDate: dateFormatter.date(from: "2100-01-02T03:01:00Z")!,
                                      to: outputStream,
                                      progress: progress))
        XCTAssertEqual(outputStream.string, "[]")
        XCTAssertEqual(progress.completedUnitCount, 0)
    }

    func testExportCancelled() {
        progress.cancel()
        XCTAssertEqual(doseStore.export(startDate: dateFormatter.date(from: "2100-01-02T03:03:00Z")!,
                                        endDate: dateFormatter.date(from: "2100-01-02T03:09:00Z")!,
                                        to: outputStream,
                                        progress: progress) as? CriticalEventLogError, CriticalEventLogError.cancelled)
    }

    private let dateFormatter = ISO8601DateFormatter()
}

class DoseStoreEffectTests: PersistenceControllerTestCase {
    var doseStore: DoseStore!

    var insulinSensitivitySchedule: InsulinSensitivitySchedule {
        return InsulinSensitivitySchedule(unit: LoopUnit.milligramsPerDeciliter, dailyItems: [RepeatingScheduleValue(startTime: 0.0, value: 40.0)], timeZone: .currentFixed)!
    }

    let dateFormatter = ISO8601DateFormatter.localTimeDate()

    override func setUp() async throws {
        try await super.setUp()
        let healthStore = HKHealthStoreMock()
        let exponentialInsulinModel: InsulinModel = ExponentialInsulinModelPreset.rapidActingAdult
        let startDate = dateFormatter.date(from: "2015-07-13T12:00:00")!

        let sampleStore = HealthKitSampleStore(
            healthStore: healthStore,
            observeHealthKitSamplesFromCurrentApp: false,
            observeHealthKitSamplesFromOtherApps: false,
            type: HealthKitSampleStore.insulinQuantityType,
            observationEnabled: false)

        doseStore = await DoseStore(
            healthKitSampleStore: sampleStore,
            cacheStore: cacheStore,
            longestEffectDuration: exponentialInsulinModel.effectDuration,
            provenanceIdentifier: Bundle.main.bundleIdentifier!,
            test_currentDate: startDate
        )
    }
    
    override func tearDown() async throws {
        doseStore = nil
        
        try await super.tearDown()
    }

    func loadGlucoseEffectFixture(_ resourceName: String) -> [GlucoseEffect] {
        let fixture: [JSONDictionary] = loadFixture(resourceName)
        let dateFormatter = ISO8601DateFormatter.localTimeDate()

        return fixture.map {
            return GlucoseEffect(startDate: dateFormatter.date(from: $0["date"] as! String)!, quantity: LoopQuantity(unit: LoopUnit(from: $0["unit"] as! String), doubleValue:$0["amount"] as! Double))
        }
    }

    func loadDoseFixture(_ resourceName: String) -> [DoseEntry] {
        let fixture: [JSONDictionary] = loadFixture(resourceName)
        let dateFormatter = ISO8601DateFormatter.localTimeDate()

        return fixture.compactMap {
            guard let unit = DoseUnit(rawValue: $0["unit"] as! String),
                let pumpType = PumpEventType(rawValue: $0["type"] as! String),
                let type = DoseType(pumpEventType: pumpType) else {
                    return nil
            }

            var scheduledBasalRate: LoopQuantity? = nil
            if let scheduled = $0["scheduled"] as? Double {
                scheduledBasalRate = LoopQuantity(unit: unit.unit, doubleValue: scheduled)
            }

            return DoseEntry(
                type: type,
                startDate: dateFormatter.date(from: $0["start_at"] as! String)!,
                endDate: dateFormatter.date(from: $0["end_at"] as! String)!,
                value: $0["amount"] as! Double,
                unit: unit,
                doseId: nil,
                description: $0["description"] as? String,
                syncIdentifier: $0["raw"] as? String,
                scheduledBasalRate: scheduledBasalRate
            )
        }
    }

    func injectDoseEvents(from fixture: String) async throws {
        let events = loadDoseFixture(fixture).map {
            NewPumpEvent(
                date: $0.startDate,
                dose: $0,
                raw: Data(UUID().uuidString.utf8),
                title: "",
                type: $0.type.pumpEventType
            )
        }
        try await doseStore.addPumpEvents(events, lastReconciliation: nil)
    }
}
