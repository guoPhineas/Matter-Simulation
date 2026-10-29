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
    @Environment(SimulationStore.self) private var store

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedDeviceID) {
                Section("Simulated Devices") {
                    ForEach(devices) { device in
                        DeviceRow(device: device, snapshot: store.snapshot(for: device.id))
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
                DeviceDetailView(device: selectedDevice, store: store)
            } else {
                ContentUnavailableView(
                    "No Device Selected",
                    systemImage: "sensor.tag.radiowaves.forward",
                    description: Text("Select a simulated device or add a new one.")
                )
            }
        }
        .sheet(isPresented: $isPresentingAddDevice) {
            AddDeviceView(usedPorts: Set(devices.map(\.port))) { device in
                modelContext.insert(device)
                do { try modelContext.save() }
                catch { modelContext.delete(device); throw error }
                selectedDeviceID = device.id
                Task { await store.start(device, context: modelContext) }
            }
        }
        .task { await store.restore(devices, context: modelContext) }
        .alert("Device Error", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
    }

    private var selectedDevice: MatterDevice? {
        devices.first { $0.id == selectedDeviceID }
    }

    private func delete(_ device: MatterDevice) {
        if selectedDeviceID == device.id { selectedDeviceID = nil }
        Task { await store.delete(device, context: modelContext) }
    }

    private func delete(offsets: IndexSet) {
        for index in offsets {
            delete(devices[index])
        }
    }
}

private struct DeviceRow: View {
    let device: MatterDevice
    let snapshot: MatterDeviceSnapshot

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
                Text(snapshot.state.rawValue.capitalized)
                    .font(.caption2)
                    .foregroundStyle(snapshot.state == .running ? .green : .secondary)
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
        .environment(SimulationStore())
        .frame(minWidth: 800, minHeight: 500)
}
