//
//  Swift_MatterTests.swift
//  Swift-Matter
//
//  Created by Phineas Guo on 2026/10/27.
//

import XCTest
@testable import Swift_Matter

final class Swift_MatterTests: XCTestCase {
    func testMatterControlMessageRoundTrip() throws {
        let message = MatterControlMessage(
            kind: .setPower,
            deviceID: UUID(uuidString: "D7B5B6E9-0B6D-4CF3-9A55-9F4BB02B9301")!,
            requestedPower: true
        )

        let data = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(MatterControlMessage.self, from: data)

        XCTAssertEqual(decoded.kind, .setPower)
        XCTAssertEqual(decoded.deviceID, message.deviceID)
        XCTAssertEqual(decoded.requestedPower, true)
    }

    func testSimulatorStateTransitions() {
        let id = UUID()
        var simulator = MatterDeviceSimulator()
        simulator.register(deviceID: id)

        XCTAssertFalse(simulator.state(for: id).isOn)
        XCTAssertTrue(simulator.togglePower(for: id).isOn)
        XCTAssertTrue(simulator.commission(deviceID: id).isCommissioned)
    }
}
