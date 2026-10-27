//
//  MatterVirtualMachine.swift
//  Swift-Matter
//
//  Created by Phineas Guo on 2026/10/27.
//

import Foundation

public struct MatterLinuxGuestConfiguration: Codable, Hashable, Sendable {
    public let diskImagePath: String
    public let kernelPath: String?
    public let initialRAMSize: UInt64
    public let cpuCount: Int

    public init(
        diskImagePath: String,
        kernelPath: String? = nil,
        initialRAMSize: UInt64 = 512 * 1024 * 1024,
        cpuCount: Int = 2
    ) {
        self.diskImagePath = diskImagePath
        self.kernelPath = kernelPath
        self.initialRAMSize = initialRAMSize
        self.cpuCount = cpuCount
    }
}

public enum MatterVirtualMachineState: String, Codable, CaseIterable, Sendable {
    case stopped
    case starting
    case running
    case stopping
    case failed
}

public struct MatterVirtualMachineStatus: Codable, Hashable, Sendable {
    public let state: MatterVirtualMachineState
    public let ipAddress: String?
    public let macAddress: String?
    public let errorMessage: String?

    public init(
        state: MatterVirtualMachineState,
        ipAddress: String? = nil,
        macAddress: String? = nil,
        errorMessage: String? = nil
    ) {
        self.state = state
        self.ipAddress = ipAddress
        self.macAddress = macAddress
        self.errorMessage = errorMessage
    }
}
