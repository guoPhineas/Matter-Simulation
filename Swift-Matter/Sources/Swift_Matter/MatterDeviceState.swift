//
//  MatterDeviceState.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation

public struct MatterDeviceState: Codable, Hashable, Sendable {
    public var isOn: Bool
    public var isCommissioned: Bool
    public var isLocked: Bool
    public var temperature: Double
    public var heatingSetpoint: Double
    public init(isOn: Bool = false, isCommissioned: Bool = false, isLocked: Bool = true, temperature: Double = 21, heatingSetpoint: Double = 22) {
        self.isOn = isOn; self.isCommissioned = isCommissioned; self.isLocked = isLocked
        self.temperature = temperature; self.heatingSetpoint = heatingSetpoint
    }
}
