//
//  SharedPluginConfigurationTests.swift
//  LoopKitTests
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import XCTest
@testable import LoopKit

class SharedPluginConfigurationTests: XCTestCase {

    func testRawValueRoundTripsTheHeaderAndLeavesTheStateOpaque() {
        let asOf = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let configuration = SharedPluginConfiguration(managerIdentifier: "Pump", asOf: asOf, deliveredUnits: 12.35,
                                                      state: ["key": "value", "nested": ["n": 1]])

        let restored = SharedPluginConfiguration(rawValue: configuration.rawValue)

        XCTAssertEqual(restored?.managerIdentifier, "Pump")
        XCTAssertEqual(restored?.asOf, asOf)
        XCTAssertEqual(restored?.deliveredUnits, 12.35)
        XCTAssertEqual(restored?.state["key"] as? String, "value")
        XCTAssertEqual((restored?.state["nested"] as? [String: Any])?["n"] as? Int, 1)
    }

    func testDeliveredUnitsIsOptional() {
        let configuration = SharedPluginConfiguration(managerIdentifier: "CGM", asOf: Date(), state: [:])
        XCTAssertNil(configuration.rawValue["deliveredUnits"])
        XCTAssertNotNil(SharedPluginConfiguration(rawValue: configuration.rawValue))
        XCTAssertNil(SharedPluginConfiguration(rawValue: configuration.rawValue)?.deliveredUnits)
    }

    func testAnIncompleteRawValueIsRefused() {
        XCTAssertNil(SharedPluginConfiguration(rawValue: ["managerIdentifier": "Pump", "state": [:]]))
        XCTAssertNil(SharedPluginConfiguration(rawValue: ["asOf": Date(), "state": [:]]))
        XCTAssertNil(SharedPluginConfiguration(rawValue: ["managerIdentifier": "Pump", "asOf": Date()]))
    }

    func testTheRawValueIsAPropertyList() throws {
        let configuration = SharedPluginConfiguration(managerIdentifier: "Pump", asOf: Date(), deliveredUnits: 1,
                                                      state: ["data": Data([1, 2]), "date": Date()])
        let data = try PropertyListSerialization.data(fromPropertyList: configuration.rawValue, format: .binary, options: 0)
        let decoded = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        XCTAssertEqual(decoded.flatMap(SharedPluginConfiguration.init(rawValue:))?.state["data"] as? Data, Data([1, 2]))
    }
}
