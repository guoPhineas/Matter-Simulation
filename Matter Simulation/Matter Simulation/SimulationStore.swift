//
//  SimulationStore.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import Observation
import SwiftData
import Swift_Matter

@MainActor
@Observable
final class SimulationStore {
    private(set) var snapshots: [UUID: MatterDeviceSnapshot] = [:]
    var errorMessage: String?
    @ObservationIgnored private var nodes: [UUID: MatterDeviceNode] = [:]
    @ObservationIgnored private var observations: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var busy: Set<UUID> = []
    @ObservationIgnored private let storage: MatterFileStorage

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Matter Simulation", isDirectory: true).appendingPathComponent("Devices", isDirectory: true)
        storage = MatterFileStorage(directory: root)
    }
    func snapshot(for id: UUID) -> MatterDeviceSnapshot { snapshots[id] ?? .init() }
    func restore(_ devices: [MatterDevice], context: ModelContext) async {
        var occupied = Set(devices.filter { $0.port >= 1024 }.map(\.port))
        for device in devices where device.port == 0 || device.setupPIN == 0 || device.discriminator < 0 {
            var port = 5540; while occupied.contains(port) && port < 65535 { port += 1 }
            occupied.insert(port); device.port = port
            device.discriminator = Int.random(in: 0...4095); device.setupPIN = Int(MatterSetupPayload.randomPasscode())
            device.isCommissioned = false
            if let payload = try? device.configuration().setupPayload() { device.pairingCode = payload.manualCode }
        }
        do { try context.save() } catch { errorMessage = error.localizedDescription; return }
        for device in devices { await start(device, context: context) }
    }
    func start(_ device: MatterDevice, context: ModelContext) async {
        guard !busy.contains(device.id), nodes[device.id] == nil else { return }
        busy.insert(device.id); defer { busy.remove(device.id) }
        do {
            let config = try device.configuration()
            guard !nodes.values.contains(where: { $0.configuration.port == config.port }) else { throw MatterError.invalidConfiguration("Another simulated device is already using UDP port \(config.port).") }
            let node = try MatterDeviceNode(configuration: config, storage: storage)
            nodes[device.id] = node
            observations[device.id] = Task { [weak self, weak device] in
                for await snapshot in node.snapshots {
                    guard !Task.isCancelled, let self, let device, !device.isDeleted else { break }
                    self.snapshots[device.id] = snapshot
                    device.isOn = snapshot.deviceState.isOn; device.isCommissioned = snapshot.deviceState.isCommissioned
                    do { try context.save() } catch { self.errorMessage = error.localizedDescription }
                }
            }
            try await node.start()
        } catch {
            if let node = nodes.removeValue(forKey: device.id) { await node.stop() }
            observations.removeValue(forKey: device.id)?.cancel()
            var snapshot = snapshots[device.id] ?? .init(); snapshot.state = .failed; snapshot.lastError = error.localizedDescription
            snapshots[device.id] = snapshot; errorMessage = error.localizedDescription
        }
    }
    func stop(_ device: MatterDevice) async {
        guard !busy.contains(device.id) else { return }
        busy.insert(device.id); defer { busy.remove(device.id) }
        guard let node = nodes.removeValue(forKey: device.id) else { return }
        await node.stop(); snapshots[device.id] = await node.currentSnapshot()
        observations.removeValue(forKey: device.id)?.cancel()
    }
    func setPower(_ device: MatterDevice, value: Bool) async {
        do { try await requireNode(device.id).setPower(value) } catch { errorMessage = error.localizedDescription }
    }
    func setLocked(_ device: MatterDevice, value: Bool) async {
        do { try await requireNode(device.id).setLocked(value) } catch { errorMessage = error.localizedDescription }
    }
    func toggleSwitch(_ device: MatterDevice) async {
        do { try await requireNode(device.id).toggleSwitch() } catch { errorMessage = error.localizedDescription }
    }
    func setTemperature(_ device: MatterDevice, value: Double) async {
        do { try await requireNode(device.id).setTemperature(value) } catch { errorMessage = error.localizedDescription }
    }
    func openWindow(_ device: MatterDevice) async {
        do { try await requireNode(device.id).openCommissioningWindow() } catch { errorMessage = error.localizedDescription }
    }
    func reset(_ device: MatterDevice) async {
        do { try await requireNode(device.id).factoryReset() } catch { errorMessage = error.localizedDescription }
    }
    func delete(_ device: MatterDevice, context: ModelContext) async {
        guard !busy.contains(device.id) else { return }
        await stop(device)
        do {
            try await storage.remove(deviceID: device.id)
            snapshots.removeValue(forKey: device.id); context.delete(device); try context.save()
        } catch { errorMessage = error.localizedDescription }
    }
    func stopAll() async {
        for node in nodes.values { await node.stop() }
        nodes.removeAll(); for observation in observations.values { observation.cancel() }; observations.removeAll()
    }
    private func requireNode(_ id: UUID) throws -> MatterDeviceNode {
        guard let node = nodes[id], snapshots[id]?.state == .running else { throw MatterError.invalidConfiguration("Start this device before using its controls.") }; return node
    }
}
