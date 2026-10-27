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
            let configuration = try makeConfiguration(deviceID: deviceID, guest: guest)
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
        deviceID: UUID,
        guest: MatterLinuxGuestConfiguration
    ) throws -> VZVirtualMachineConfiguration {
        let configuration = VZVirtualMachineConfiguration()
        configuration.cpuCount = guest.cpuCount
        configuration.memorySize = guest.initialRAMSize

        let diskURL = URL(fileURLWithPath: guest.diskImagePath)
        guard FileManager.default.fileExists(atPath: diskURL.path) else {
            throw MatterVirtualMachineError.diskImageNotFound(diskURL.path)
        }
        guard diskURL.pathExtension.lowercased() != "qcow2" else {
            throw MatterVirtualMachineError.unsupportedDiskImageFormat(
                "QCOW2 images are not supported directly. Convert the image to raw format before selecting it."
            )
        }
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
            let variableStoreDirectory = try efiVariableStoreDirectory()
                .appendingPathComponent(deviceID.uuidString, isDirectory: true)
            try FileManager.default.createDirectory(
                at: variableStoreDirectory,
                withIntermediateDirectories: true
            )

            let variableStoreURL = variableStoreDirectory
                .appendingPathComponent("efi-variable-store")
            let variableStore: VZEFIVariableStore
            if FileManager.default.fileExists(atPath: variableStoreURL.path) {
                variableStore = VZEFIVariableStore(url: variableStoreURL)
            } else {
                variableStore = try VZEFIVariableStore(
                    creatingVariableStoreAt: variableStoreURL,
                    options: []
                )
            }

            let bootLoader = VZEFIBootLoader()
            bootLoader.variableStore = variableStore
            configuration.bootLoader = bootLoader
        }
        let platform = VZGenericPlatformConfiguration()
        platform.machineIdentifier = VZGenericMachineIdentifier()
        configuration.platform = platform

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

    private func efiVariableStoreDirectory() throws -> URL {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = applicationSupport
            .appendingPathComponent("Matter Simulation", isDirectory: true)
            .appendingPathComponent("EFI", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }
#endif
}

public enum MatterVirtualMachineError: LocalizedError, Sendable {
    case noBridgedNetworkInterface
    case diskImageNotFound(String)
    case unsupportedDiskImageFormat(String)

    public var errorDescription: String? {
        switch self {
        case .noBridgedNetworkInterface:
            "No eligible physical network interface is available for bridged networking."
        case .diskImageNotFound(let path):
            "The Linux disk image does not exist: \(path)"
        case .unsupportedDiskImageFormat(let message):
            message
        }
    }
}
