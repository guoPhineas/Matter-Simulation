//
//  Swift_MatterTests.swift
//  Swift-Matter
//
//  Created by Phineas Guo on 2026/10/27.
//

import XCTest
@testable import Swift_Matter

final class Swift_MatterTests: XCTestCase {
    func testMatterPacketRoundTrip() throws {
        let packet = MatterPacket(
            kind: .setPowerRequest,
            deviceID: UUID(uuidString: "D7B5B6E9-0B6D-4CF3-9A55-9F4BB02B9301"),
            requestedPower: true
        )

        let data = try JSONEncoder().encode(packet)
        let decoded = try JSONDecoder().decode(MatterPacket.self, from: data)

        XCTAssertEqual(decoded.kind, .setPowerRequest)
        XCTAssertEqual(decoded.deviceID, packet.deviceID)
        XCTAssertEqual(decoded.requestedPower, true)
        XCTAssertEqual(decoded.version, MatterPacket.protocolVersion)
    }

    func testSimulatorStateTransitions() {
        let id = UUID()
        let descriptor = MatterDeviceDescriptor(
            id: id,
            kind: .light,
            ipAddress: "192.168.1.100",
            port: 5540
        )
        var simulator = MatterDeviceSimulator()
        simulator.register(descriptor: descriptor)

        XCTAssertFalse(simulator.state(for: id).isOn)
        XCTAssertTrue(simulator.togglePower(for: id).isOn)
        XCTAssertTrue(simulator.commission(deviceID: id).isCommissioned)
    }
}
