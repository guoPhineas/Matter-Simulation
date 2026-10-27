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
    @State private var networkService = MatterNetworkService()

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
                    networkService: networkService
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
                    descriptor: device.descriptor,
                    initialState: MatterDeviceState(
                        isOn: device.isOn,
                        isCommissioned: device.isCommissioned
                    )
                )
                networkService.register(
                    descriptor: device.descriptor,
                    name: device.name,
                    pairingCode: device.pairingCode,
                    initialState: MatterDeviceState(
                        isOn: device.isOn,
                        isCommissioned: device.isCommissioned
                    )
                )
                selectedDeviceID = device.id
            }
        }
        .onAppear {
            networkService.start()
            networkService.onStateChange = { deviceID, state in
                guard let device = try? modelContext.fetch(FetchDescriptor<MatterDevice>())
                    .first(where: { $0.id == deviceID }) else { return }
                device.isOn = state.isOn
                device.isCommissioned = state.isCommissioned
            }
            for device in devices {
                simulator.register(
                    descriptor: device.descriptor,
                    initialState: MatterDeviceState(
                        isOn: device.isOn,
                        isCommissioned: device.isCommissioned
                    )
                )
                networkService.register(
                    descriptor: device.descriptor,
                    name: device.name,
                    pairingCode: device.pairingCode,
                    initialState: MatterDeviceState(
                        isOn: device.isOn,
                        isCommissioned: device.isCommissioned
                    )
                )
            }
        }
        .onDisappear {
            networkService.stop()
        }
    }

    private var selectedDevice: MatterDevice? {
        devices.first { $0.id == selectedDeviceID }
    }

    private func delete(_ device: MatterDevice) {
        simulator.remove(deviceID: device.id)
        networkService.unregister(deviceID: device.id)
        modelContext.delete(device)
        if selectedDeviceID == device.id {
            selectedDeviceID = nil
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
