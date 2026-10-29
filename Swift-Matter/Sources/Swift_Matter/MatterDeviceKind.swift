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

    public var deviceTypeID: UInt32 {
        switch self {
        case .light: 0x0100
        case .outlet: 0x010a
        case .switchDevice: 0x000f
        case .thermostat: 0x0301
        case .lock: 0x000a
        case .sensor: 0x0302
        }
    }
    public var supportsPowerControl: Bool { self == .light || self == .outlet }
    public var applicationClusters: [UInt32] {
        switch self {
        case .light: [0x0003, 0x0004, 0x0006]
        case .outlet: [0x0003, 0x0004, 0x0006]
        case .switchDevice: [0x0003, 0x003b]
        case .thermostat: [0x0003, 0x0201]
        case .lock: [0x0003, 0x0101]
        case .sensor: [0x0003, 0x0402]
        }
    }
}
