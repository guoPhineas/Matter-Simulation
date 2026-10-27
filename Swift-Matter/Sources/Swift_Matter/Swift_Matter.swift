//
//  Swift_Matter.swift
//  Swift-Matter
//
//  Created by Phineas Guo on 2026/10/27.
//

import Foundation

public enum MatterDeviceKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case light
    case switchDevice
    case outlet
    case thermostat
    case lock
    case sensor

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .light:
            "Light"
        case .switchDevice:
            "Switch"
        case .outlet:
            "Outlet"
        case .thermostat:
            "Thermostat"
        case .lock:
            "Lock"
        case .sensor:
            "Sensor"
        }
    }

    public var systemImage: String {
        switch self {
        case .light:
            "lightbulb"
        case .switchDevice:
            "switch.2"
        case .outlet:
            "powerplug"
        case .thermostat:
            "thermometer.medium"
        case .lock:
            "lock"
        case .sensor:
            "sensor"
        }
    }

    public var supportsPowerControl: Bool {
        switch self {
        case .light, .switchDevice, .outlet:
            true
        case .thermostat, .lock, .sensor:
            false
        }
    }
}

public struct MatterDeviceDescriptor: Codable, Hashable, Sendable {
    public let id: UUID
    public let kind: MatterDeviceKind
    public let ipAddress: String
    public let port: Int

    public init(
        id: UUID,
        kind: MatterDeviceKind,
        ipAddress: String,
        port: Int
    ) {
        self.id = id
        self.kind = kind
        self.ipAddress = ipAddress
        self.port = port
    }
}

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
        descriptor: MatterDeviceDescriptor,
        initialState: MatterDeviceState = MatterDeviceState()
    ) {
        states[descriptor.id] = initialState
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