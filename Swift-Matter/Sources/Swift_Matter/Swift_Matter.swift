//
//  Swift_Matter.swift
//  Swift-Matter
//
//  Created by Phineas Guo on 2026/10/27.
//

import Foundation
import Network
import Observation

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

public enum MatterPacketKind: String, Codable, Sendable {
    case discoveryRequest
    case discoveryResponse
    case commissionRequest
    case commissionResponse
    case getStateRequest
    case getStateResponse
    case setPowerRequest
    case setPowerResponse
    case stateChanged
    case error
}

public struct MatterPacket: Codable, Sendable {
    public static let protocolVersion = 1

    public let version: Int
    public let messageID: UUID
    public let kind: MatterPacketKind
    public let deviceID: UUID?
    public let deviceName: String?
    public let deviceKind: MatterDeviceKind?
    public let ipAddress: String?
    public let port: Int?
    public let pairingCode: String?
    public let requestedPower: Bool?
    public let state: MatterDeviceState?
    public let errorMessage: String?

    public init(
        kind: MatterPacketKind,
        deviceID: UUID? = nil,
        deviceName: String? = nil,
        deviceKind: MatterDeviceKind? = nil,
        ipAddress: String? = nil,
        port: Int? = nil,
        pairingCode: String? = nil,
        requestedPower: Bool? = nil,
        state: MatterDeviceState? = nil,
        errorMessage: String? = nil,
        messageID: UUID = UUID()
    ) {
        self.version = Self.protocolVersion
        self.messageID = messageID
        self.kind = kind
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceKind = deviceKind
        self.ipAddress = ipAddress
        self.port = port
        self.pairingCode = pairingCode
        self.requestedPower = requestedPower
        self.state = state
        self.errorMessage = errorMessage
    }
}

public struct MatterDiscoveredDevice: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let kind: MatterDeviceKind
    public let endpoint: String
    public let port: Int
    public let isCommissioned: Bool

    public init(
        id: UUID,
        name: String,
        kind: MatterDeviceKind,
        endpoint: String,
        port: Int,
        isCommissioned: Bool
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.endpoint = endpoint
        self.port = port
        self.isCommissioned = isCommissioned
    }
}

@MainActor
@Observable
public final class MatterNetworkService {
    public static let discoveryPort: UInt16 = 5541

    public private(set) var isRunning = false
    public private(set) var lastError: String?
    public private(set) var requestCount = 0
    public private(set) var discoveredDevices: [MatterDiscoveredDevice] = []

    public var onStateChange: ((UUID, MatterDeviceState) -> Void)?

    private struct RegisteredDevice {
        let descriptor: MatterDeviceDescriptor
        let name: String
        let pairingCode: String
        var state: MatterDeviceState
    }

    private var registeredDevices: [UUID: RegisteredDevice] = [:]
    private var listeners: [UUID: NWListener] = [:]
    private var discoveryListener: NWListener?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init() {}

    public func start() {
        guard discoveryListener == nil else { return }

        do {
            let listener = try NWListener(using: .udp, on: NWEndpoint.Port(rawValue: Self.discoveryPort)!)
            discoveryListener = listener
            configureDiscoveryListener(listener)
            listener.start(queue: .main)
            isRunning = true
            lastError = nil
        } catch {
            lastError = "Unable to start discovery listener: \(error.localizedDescription)"
        }
    }

    public func stop() {
        discoveryListener?.cancel()
        discoveryListener = nil
        for listener in listeners.values {
            listener.cancel()
        }
        listeners.removeAll()
        isRunning = false
    }

    public func register(
        descriptor: MatterDeviceDescriptor,
        name: String,
        pairingCode: String,
        initialState: MatterDeviceState
    ) {
        registeredDevices[descriptor.id] = RegisteredDevice(
            descriptor: descriptor,
            name: name,
            pairingCode: pairingCode,
            state: initialState
        )

        guard listeners[descriptor.id] == nil else { return }
        startDeviceListener(for: descriptor.id)
    }

    public func unregister(deviceID: UUID) {
        listeners[deviceID]?.cancel()
        listeners.removeValue(forKey: deviceID)
        registeredDevices.removeValue(forKey: deviceID)
    }

    public func updateState(_ state: MatterDeviceState, for deviceID: UUID) {
        guard var device = registeredDevices[deviceID] else { return }
        device.state = state
        registeredDevices[deviceID] = device
        onStateChange?(deviceID, state)
    }

    public func togglePower(for deviceID: UUID) {
        guard var device = registeredDevices[deviceID] else { return }
        guard device.descriptor.kind.supportsPowerControl else { return }
        device.state.isOn.toggle()
        registeredDevices[deviceID] = device
        onStateChange?(deviceID, device.state)
        send(
            MatterPacket(
                kind: .setPowerRequest,
                deviceID: deviceID,
                requestedPower: device.state.isOn
            ),
            to: device.descriptor
        )
    }

    public func setPower(_ isOn: Bool, for deviceID: UUID) {
        guard var device = registeredDevices[deviceID],
              device.descriptor.kind.supportsPowerControl else { return }
        device.state.isOn = isOn
        registeredDevices[deviceID] = device
        onStateChange?(deviceID, device.state)
        send(
            MatterPacket(
                kind: .setPowerRequest,
                deviceID: deviceID,
                requestedPower: isOn
            ),
            to: device.descriptor
        )
    }

    public func commission(deviceID: UUID, pairingCode: String) -> Bool {
        guard var device = registeredDevices[deviceID], device.pairingCode == pairingCode else {
            return false
        }
        device.state.isCommissioned = true
        registeredDevices[deviceID] = device
        onStateChange?(deviceID, device.state)
        send(
            MatterPacket(
                kind: .commissionRequest,
                deviceID: deviceID,
                pairingCode: pairingCode
            ),
            to: device.descriptor
        )
        return true
    }

    public func discover(timeout: Duration = .seconds(2)) async {
        guard let data = try? encoder.encode(MatterPacket(kind: .discoveryRequest)) else { return }

        let connection = NWConnection(
            host: NWEndpoint.Host("255.255.255.255"),
            port: NWEndpoint.Port(rawValue: Self.discoveryPort)!,
            using: .udp
        )
        connection.start(queue: .main)
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error {
                Task { @MainActor in
                    self?.lastError = "Discovery request failed: \(error.localizedDescription)"
                }
            } else {
                Task { @MainActor in
                    self?.receiveDiscovery(on: connection)
                }
            }
        })

        try? await Task.sleep(for: timeout)
        connection.cancel()
    }

    private func configureDiscoveryListener(_ listener: NWListener) {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .failed(let error) = state {
                Task { @MainActor in
                    self.lastError = "Discovery listener failed: \(error.localizedDescription)"
                    self.isRunning = false
                }
            }
        }

        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: .main)
            Task { @MainActor in
                self.receive(on: connection, for: nil)
            }
        }
    }

    private func startDeviceListener(for deviceID: UUID) {
        guard let device = registeredDevices[deviceID] else { return }
        guard let port = NWEndpoint.Port(rawValue: UInt16(device.descriptor.port)) else {
            lastError = "Invalid port for \(device.name)."
            return
        }

        do {
            let listener = try NWListener(using: .udp, on: port)
            listeners[deviceID] = listener
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                if case .failed(let error) = state {
                    Task { @MainActor in
                        self.lastError = "\(device.name) listener failed: \(error.localizedDescription)"
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                connection.start(queue: .main)
                Task { @MainActor in
                    self.receive(on: connection, for: deviceID)
                }
            }
            listener.start(queue: .main)
        } catch {
            lastError = "Unable to start \(device.name): \(error.localizedDescription)"
        }
    }

    private func receive(on connection: NWConnection, for deviceID: UUID?) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else {
                connection.cancel()
                return
            }

            if let data, let packet = try? self.decoder.decode(MatterPacket.self, from: data) {
                Task { @MainActor in
                    self.handle(packet, on: connection, for: deviceID)
                }
            } else if let error {
                Task { @MainActor in
                    self.lastError = "Network receive failed: \(error.localizedDescription)"
                }
            }

            if error == nil {
                Task { @MainActor in
                    self.receive(on: connection, for: deviceID)
                }
            } else {
                connection.cancel()
            }
        }
    }

    private func receiveDiscovery(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else {
                connection.cancel()
                return
            }

            if let data, let packet = try? self.decoder.decode(MatterPacket.self, from: data),
               packet.kind == .discoveryResponse,
               let id = packet.deviceID,
               let name = packet.deviceName,
               let kind = packet.deviceKind,
               let port = packet.port {
                let discovered = MatterDiscoveredDevice(
                    id: id,
                    name: name,
                    kind: kind,
                    endpoint: packet.ipAddress ?? "unknown",
                    port: port,
                    isCommissioned: packet.state?.isCommissioned ?? false
                )
                Task { @MainActor in
                    if !self.discoveredDevices.contains(where: { $0.id == discovered.id }) {
                        self.discoveredDevices.append(discovered)
                    }
                }
            }

            if error == nil {
                Task { @MainActor in
                    self.receiveDiscovery(on: connection)
                }
            } else {
                connection.cancel()
            }
        }
    }

    private func handle(_ packet: MatterPacket, on connection: NWConnection, for deviceID: UUID?) {
        requestCount += 1

        switch packet.kind {
        case .discoveryRequest:
            sendDiscoveryResponses(on: connection)
        case .commissionRequest:
            guard let deviceID, let device = registeredDevices[deviceID] else { return }
            let accepted = packet.pairingCode == device.pairingCode
            if accepted {
                var commissionedDevice = device
                commissionedDevice.state.isCommissioned = true
                registeredDevices[deviceID] = commissionedDevice
                onStateChange?(deviceID, commissionedDevice.state)
            }
            send(
                MatterPacket(
                    kind: .commissionResponse,
                    deviceID: deviceID,
                    state: registeredDevices[deviceID]?.state,
                    errorMessage: accepted ? nil : "Invalid pairing code."
                ),
                on: connection
            )
        case .getStateRequest:
            guard let deviceID, let device = registeredDevices[deviceID] else { return }
            send(
                MatterPacket(
                    kind: .getStateResponse,
                    deviceID: deviceID,
                    state: device.state
                ),
                on: connection
            )
        case .setPowerRequest:
            guard let deviceID, var device = registeredDevices[deviceID],
                  let requestedPower = packet.requestedPower,
                  device.descriptor.kind.supportsPowerControl else { return }
            device.state.isOn = requestedPower
            registeredDevices[deviceID] = device
            onStateChange?(deviceID, device.state)
            send(
                MatterPacket(
                    kind: .setPowerResponse,
                    deviceID: deviceID,
                    state: device.state
                ),
                on: connection
            )
        case .discoveryResponse, .commissionResponse, .getStateResponse, .setPowerResponse, .stateChanged, .error:
            break
        }
    }

    private func sendDiscoveryResponses(on connection: NWConnection) {
        for device in registeredDevices.values {
            send(
                MatterPacket(
                    kind: .discoveryResponse,
                    deviceID: device.descriptor.id,
                    deviceName: device.name,
                    deviceKind: device.descriptor.kind,
                    ipAddress: device.descriptor.ipAddress,
                    port: device.descriptor.port,
                    state: device.state
                ),
                on: connection
            )
        }
    }

    private func send(_ packet: MatterPacket, on connection: NWConnection) {
        guard let data = try? encoder.encode(packet) else { return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error {
                Task { @MainActor in
                    self?.lastError = "Network send failed: \(error.localizedDescription)"
                }
            }
        })
    }

    private func send(_ packet: MatterPacket, to descriptor: MatterDeviceDescriptor) {
        guard let port = NWEndpoint.Port(rawValue: UInt16(descriptor.port)),
              let data = try? encoder.encode(packet) else { return }

        let connection = NWConnection(
            host: NWEndpoint.Host(descriptor.ipAddress),
            port: port,
            using: .udp
        )
        connection.start(queue: .main)
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error {
                Task { @MainActor in
                    self?.lastError = "Network send failed: \(error.localizedDescription)"
                }
            }
            connection.cancel()
        })
    }
}