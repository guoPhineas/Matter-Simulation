//
//  MatterDevice.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/27.
//

import Foundation
import SwiftData
import Swift_Matter

@Model
final class MatterDevice {
    var id: UUID
    var name: String
    var kindRawValue: String
    var diskImagePath: String
    var guestIPAddress: String?
    var guestMACAddress: String?
    var vmStateRawValue: String
    var pairingCode: String
    var isOn: Bool
    var isCommissioned: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        kind: MatterDeviceKind,
        diskImagePath: String,
        guestIPAddress: String? = nil,
        guestMACAddress: String? = nil,
        vmState: MatterVirtualMachineState = .stopped,
        pairingCode: String = MatterDevice.makePairingCode(),
        isOn: Bool = false,
        isCommissioned: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.kindRawValue = kind.rawValue
        self.diskImagePath = diskImagePath
        self.guestIPAddress = guestIPAddress
        self.guestMACAddress = guestMACAddress
        self.vmStateRawValue = vmState.rawValue
        self.pairingCode = pairingCode
        self.isOn = isOn
        self.isCommissioned = isCommissioned
        self.createdAt = createdAt
    }

    var kind: MatterDeviceKind {
        get { MatterDeviceKind(rawValue: kindRawValue) ?? .light }
        set { kindRawValue = newValue.rawValue }
    }

    var vmState: MatterVirtualMachineState {
        get { MatterVirtualMachineState(rawValue: vmStateRawValue) ?? .stopped }
        set { vmStateRawValue = newValue.rawValue }
    }

    var guestConfiguration: MatterLinuxGuestConfiguration {
        MatterLinuxGuestConfiguration(diskImagePath: diskImagePath)
    }

    private static func makePairingCode() -> String {
        String(format: "%04d-%04d", Int.random(in: 1000...9999), Int.random(in: 1000...9999))
    }
}
