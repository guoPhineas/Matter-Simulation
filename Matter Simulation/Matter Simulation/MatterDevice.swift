//
//  MatterDevice.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import SwiftData
import Swift_Matter

@Model
final class MatterDevice {
    var id: UUID
    var name: String
    var kindRawValue: String
    var pairingCode: String
    var isOn: Bool
    var isCommissioned: Bool
    var createdAt: Date
    var port: Int = 0
    var discriminator: Int = -1
    var setupPIN: Int = 0
    var vendorID: Int = 65521
    var productID: Int = 32768
    // Retained for lightweight migration of existing stores. The native runtime never uses them.
    var diskImagePath: String = ""
    var agentBinaryPath: String?
    var guestIPAddress: String?
    var guestMACAddress: String?
    var vmStateRawValue: String = "stopped"

    init(id: UUID = UUID(), name: String, kind: MatterDeviceKind, port: Int, discriminator: Int = Int.random(in: 0...4095), setupPIN: Int = Int(MatterSetupPayload.randomPasscode())) {
        self.id = id; self.name = name; self.kindRawValue = kind.rawValue; self.port = port
        self.discriminator = discriminator; self.setupPIN = setupPIN; pairingCode = ""
        isOn = false; isCommissioned = false; createdAt = Date()
        if let payload = try? configuration().setupPayload() { pairingCode = payload.manualCode }
    }
    var kind: MatterDeviceKind {
        get { MatterDeviceKind(rawValue: kindRawValue) ?? .light }
        set { kindRawValue = newValue.rawValue }
    }
    func configuration() throws -> MatterDeviceConfiguration {
        guard let port = UInt16(exactly: port), let discriminator = UInt16(exactly: discriminator),
              let passcode = UInt32(exactly: setupPIN), let vendor = UInt16(exactly: vendorID), let product = UInt16(exactly: productID) else {
            throw MatterError.invalidConfiguration("The stored device parameters are invalid.")
        }
        let value = MatterDeviceConfiguration(id: id, name: name, kind: kind, port: port, discriminator: discriminator, passcode: passcode, vendorID: vendor, productID: product)
        try value.validate(); return value
    }
}
