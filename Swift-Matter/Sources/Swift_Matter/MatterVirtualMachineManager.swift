//
//  MatterVirtualMachineManager.swift
//  Swift-Matter
//
//  Created by Phineas Guo on 2026/10/27.
//

import Foundation
import Observation

#if os(macOS)
import Virtualization
#endif

@MainActor
@Observable
public final class MatterVirtualMachineManager {
    public private(set) var statuses: [UUID: MatterVirtualMachineStatus] = [:]
    public private(set) var lastError: String?

#if os(macOS)
    private var virtualMachines: [UUID: VZVirtualMachine] = [:]
#endif

    public init() {}

    public func start(
        deviceID: UUID,
        guest: MatterLinuxGuestConfiguration
    ) async {
        updateStatus(deviceID, status: MatterVirtualMachineStatus(state: .starting))

#if os(macOS)
        do {
            let configuration = try makeConfiguration(guest: guest)
            let virtualMachine = VZVirtualMachine(configuration: configuration)
            virtualMachines[deviceID] = virtualMachine
            try await virtualMachine.start()
            let status = MatterVirtualMachineStatus(
                state: .running,
                macAddress: configuration.networkDevices
                    .compactMap { $0.macAddress.string }
                    .first
            )
            updateStatus(deviceID, status: status)
        } catch {
            let status = MatterVirtualMachineStatus(
                state: .failed,
                errorMessage: error.localizedDescription
            )
            updateStatus(deviceID, status: status)
            lastError = error.localizedDescription
        }
#else
        let message = "Linux virtual machines are only available on macOS."
        updateStatus(
            deviceID,
            status: MatterVirtualMachineStatus(
                state: .failed,
                errorMessage: message
            )
        )
        lastError = message
#endif
    }

    public func stop(deviceID: UUID) async {
        updateStatus(
            deviceID,
            status: MatterVirtualMachineStatus(state: .stopping)
        )

#if os(macOS)
        guard let virtualMachine = virtualMachines[deviceID] else {
            updateStatus(
                deviceID,
                status: MatterVirtualMachineStatus(state: .stopped)
            )
            return
        }

        do {
            try await virtualMachine.stop()
            virtualMachines.removeValue(forKey: deviceID)
            updateStatus(
                deviceID,
                status: MatterVirtualMachineStatus(state: .stopped)
            )
        } catch {
            let status = MatterVirtualMachineStatus(
                state: .failed,
                errorMessage: error.localizedDescription
            )
            updateStatus(deviceID, status: status)
            lastError = error.localizedDescription
        }
#else
        updateStatus(
            deviceID,
            status: MatterVirtualMachineStatus(state: .stopped)
        )
#endif
    }

    public func remove(deviceID: UUID) async {
        await stop(deviceID: deviceID)
        statuses.removeValue(forKey: deviceID)
    }

    private func updateStatus(
        _ deviceID: UUID,
        status: MatterVirtualMachineStatus
    ) {
        statuses[deviceID] = status
    }

#if os(macOS)
    private func makeConfiguration(
        guest: MatterLinuxGuestConfiguration
    ) throws -> VZVirtualMachineConfiguration {
        let configuration = VZVirtualMachineConfiguration()
        configuration.cpuCount = guest.cpuCount
        configuration.memorySize = guest.initialRAMSize

        let diskURL = URL(fileURLWithPath: guest.diskImagePath)
        let diskAttachment = try VZDiskImageStorageDeviceAttachment(
            url: diskURL,
            readOnly: false
        )
        let storageDevice = VZVirtioBlockDeviceConfiguration(
            attachment: diskAttachment
        )
        configuration.storageDevices = [storageDevice]

        if let kernelPath = guest.kernelPath {
            let bootLoader = VZLinuxBootLoader(
                kernelURL: URL(fileURLWithPath: kernelPath)
            )
            configuration.bootLoader = bootLoader
        } else {
            configuration.bootLoader = VZEFIBootLoader()
        }

        guard let bridgedInterface = VZBridgedNetworkInterface.networkInterfaces.first else {
            throw MatterVirtualMachineError.noBridgedNetworkInterface
        }
        let networkAttachment = VZBridgedNetworkDeviceAttachment(
            interface: bridgedInterface
        )
        let networkDevice = VZVirtioNetworkDeviceConfiguration()
        networkDevice.macAddress = VZMACAddress.randomLocallyAdministered()
        networkDevice.attachment = networkAttachment
        configuration.networkDevices = [networkDevice]

        try configuration.validate()
        return configuration
    }
#endif
}

public enum MatterVirtualMachineError: LocalizedError, Sendable {
    case noBridgedNetworkInterface

    public var errorDescription: String? {
        switch self {
        case .noBridgedNetworkInterface:
            "No eligible physical network interface is available for bridged networking."
        }
    }
}
