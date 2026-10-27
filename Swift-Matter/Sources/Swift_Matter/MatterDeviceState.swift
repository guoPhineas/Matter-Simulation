//
//  MatterDeviceState.swift
//  Swift-Matter
//
//  Created by Phineas Guo on 2026/10/27.
//

import Foundation

public struct MatterDeviceState: Codable, Hashable, Sendable {
    public var isOn: Bool
    public var isCommissioned: Bool

    public init(isOn: Bool = false, isCommissioned: Bool = false) {
        self.isOn = isOn
        self.isCommissioned = isCommissioned
    }
}

public struct MatterDeviceSimulator: Sendable {
    private var states: [UUID: MatterDeviceState] = [:]

    public init() {}

    public mutating func register(
        deviceID: UUID,
        initialState: MatterDeviceState = MatterDeviceState()
    ) {
        states[deviceID] = initialState
    }

    public mutating func remove(deviceID: UUID) {
        states.removeValue(forKey: deviceID)
    }

    public func state(for deviceID: UUID) -> MatterDeviceState {
        states[deviceID] ?? MatterDeviceState()
    }

    @discardableResult
    public mutating func togglePower(for deviceID: UUID) -> MatterDeviceState {
        var currentState = state(for: deviceID)
        currentState.isOn.toggle()
        states[deviceID] = currentState
        return currentState
    }

    @discardableResult
    public mutating func commission(deviceID: UUID) -> MatterDeviceState {
        var currentState = state(for: deviceID)
        currentState.isCommissioned = true
        states[deviceID] = currentState
        return currentState
    }
}
