//
//  ContentView.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/27.
//

import SwiftUI
import SwiftData
import Swift_Matter

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \MatterDevice.createdAt) private var devices: [MatterDevice]
    @State private var selectedDeviceID: UUID?
    @State private var isPresentingAddDevice = false
    @State private var simulator = MatterDeviceSimulator()
    @State private var virtualMachineManager = MatterVirtualMachineManager()
    @State private var guestControlClient = MatterGuestControlClient()

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedDeviceID) {
                Section("Simulated Devices") {
                    ForEach(devices) { device in
                        DeviceRow(device: device)
                            .tag(device.id)
                            .contextMenu {
                                Button("Delete", role: .destructive) {
                                    delete(device)
                                }
                            }
                    }
                    .onDelete(perform: delete)
                }
            }
            .navigationTitle("Matter Devices")
            .toolbar {
                ToolbarItem {
                    Button {
                        isPresentingAddDevice = true
                    } label: {
                        Label("Add Device", systemImage: "plus")
                    }
                    .help("Add a simulated Matter device")
                }
            }
        } detail: {
            if let selectedDevice {
                DeviceDetailView(
                    device: selectedDevice,
                    simulator: $simulator,
                    virtualMachineManager: virtualMachineManager,
                    guestControlClient: guestControlClient
                )
            } else {
                ContentUnavailableView(
                    "No Device Selected",
                    systemImage: "sensor.tag.radiowaves.forward",
                    description: Text("Select a simulated device or add a new one.")
                )
            }
        }
        .sheet(isPresented: $isPresentingAddDevice) {
            AddDeviceView { device in
                modelContext.insert(device)
                simulator.register(
                    deviceID: device.id,
                    initialState: MatterDeviceState(
                        isOn: device.isOn,
                        isCommissioned: device.isCommissioned
                    )
                )
                selectedDeviceID = device.id
                Task {
                    await virtualMachineManager.start(
                        deviceID: device.id,
                        guest: device.guestConfiguration
                    )
                    syncStatus(for: device)
                    await discoverGuest(for: device)
                }
            }
        }
        .onAppear {
            for device in devices {
                simulator.register(
                    deviceID: device.id,
                    initialState: MatterDeviceState(
                        isOn: device.isOn,
                        isCommissioned: device.isCommissioned
                    )
                )
                Task {
                    await virtualMachineManager.start(
                        deviceID: device.id,
                        guest: device.guestConfiguration
                    )
                    syncStatus(for: device)
                    await discoverGuest(for: device)
                }
            }
        }
        .onDisappear {
            for device in devices {
                Task {
                    await virtualMachineManager.stop(deviceID: device.id)
                }
            }
        }
    }

    private var selectedDevice: MatterDevice? {
        devices.first { $0.id == selectedDeviceID }
    }

    private func delete(_ device: MatterDevice) {
        simulator.remove(deviceID: device.id)
        Task {
            await virtualMachineManager.remove(deviceID: device.id)
        }
        modelContext.delete(device)
        if selectedDeviceID == device.id {
            selectedDeviceID = nil
        }
    }

    private func syncStatus(for device: MatterDevice) {
        guard let status = virtualMachineManager.statuses[device.id] else { return }
        device.vmState = status.state
        device.guestIPAddress = status.ipAddress
        device.guestMACAddress = status.macAddress
    }

    private func discoverGuest(for device: MatterDevice) async {
        guard device.vmState == .running else { return }
        do {
            let result = try await guestControlClient.discover(deviceID: device.id)
            device.guestIPAddress = result.address
            device.isOn = result.state.isOn
            device.isCommissioned = result.state.isCommissioned
        } catch {
            device.vmState = .failed
        }
    }

    private func delete(offsets: IndexSet) {
        for index in offsets {
            delete(devices[index])
        }
    }
}

private struct DeviceRow: View {
    let device: MatterDevice

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: device.kind.systemImage)
                .font(.title3)
                .foregroundStyle(device.isOn ? .yellow : .secondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                    .font(.headline)
                Text(device.kind.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(device.vmState.rawValue.capitalized)
                    .font(.caption2)
                    .foregroundStyle(device.vmState == .running ? .green : .secondary)
            }

            Spacer()

            Circle()
                .fill(device.isCommissioned ? .green : .secondary)
                .frame(width: 8, height: 8)
                .help(device.isCommissioned ? "Commissioned" : "Not commissioned")
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    ContentView()
        .modelContainer(for: MatterDevice.self, inMemory: true)
        .frame(minWidth: 800, minHeight: 500)
}
