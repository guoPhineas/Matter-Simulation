//
//  MatterDeviceKind.swift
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
