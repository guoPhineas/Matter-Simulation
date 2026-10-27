//
//  MatterControlProtocol.swift
//  Swift-Matter
//
//  Created by Phineas Guo on 2026/10/27.
//

import Foundation

public enum MatterControlMessageKind: String, Codable, Sendable {
    case commission
    case getState
    case setPower
    case state
}

public struct MatterControlMessage: Codable, Sendable {
    public let kind: MatterControlMessageKind
    public let deviceID: UUID
    public let pairingCode: String?
    public let requestedPower: Bool?
    public let state: MatterDeviceState?

    public init(
        kind: MatterControlMessageKind,
        deviceID: UUID,
        pairingCode: String? = nil,
        requestedPower: Bool? = nil,
        state: MatterDeviceState? = nil
    ) {
        self.kind = kind
        self.deviceID = deviceID
        self.pairingCode = pairingCode
        self.requestedPower = requestedPower
        self.state = state
    }
}
