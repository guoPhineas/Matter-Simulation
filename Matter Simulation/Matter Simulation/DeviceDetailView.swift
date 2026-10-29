//
//  DeviceDetailView.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import SwiftUI
import SwiftData
import Swift_Matter
import CoreImage.CIFilterBuiltins
import AppKit

struct DeviceDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var device: MatterDevice
    let store: SimulationStore
    @State private var showingReset = false
    var body: some View {
        let snapshot = store.snapshot(for: device.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                DeviceHeader(name: device.name, kind: device.kind, commissioned: snapshot.deviceState.isCommissioned)
                DeviceStateSection(device: device, snapshot: snapshot, store: store)
                DeviceNetworkSection(device: device, snapshot: snapshot, store: store, start: { Task { await store.start(device, context: modelContext) } })
                DeviceCommissioningSection(device: device, snapshot: snapshot, store: store)
                if !snapshot.fabrics.isEmpty { DeviceFabricsSection(fabrics: snapshot.fabrics) }
                if !snapshot.recentEvents.isEmpty { DeviceEventsSection(events: snapshot.recentEvents) }
                Button("Factory Reset…", role: .destructive) { showingReset = true }
                    .disabled(snapshot.state != .running)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(32)
        }
        .navigationTitle(device.name)
        .confirmationDialog("Factory Reset This Device?", isPresented: $showingReset, titleVisibility: .visible) {
            Button("Factory Reset", role: .destructive) { Task { await store.reset(device) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the device’s Matter fabrics, credentials, and current state. Remove the old accessory from your controllers before adding it again.") }
    }
}

private struct DeviceHeader: View {
    let name: String
    let kind: MatterDeviceKind
    let commissioned: Bool
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: kind.systemImage)
                .font(.system(size: 30)).foregroundStyle(.tint).frame(width: 64, height: 64)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.largeTitle.bold())
                Text(kind.displayName).foregroundStyle(.secondary)
            }
            Spacer()
            Label(commissioned ? "Commissioned" : "Not commissioned", systemImage: commissioned ? "checkmark.seal.fill" : "circle.dashed")
                .foregroundStyle(commissioned ? .green : .secondary)
        }
    }
}
private struct DeviceStateSection: View {
    let device: MatterDevice
    let snapshot: MatterDeviceSnapshot
    let store: SimulationStore
    var body: some View {
        GroupBox("Current State") {
            VStack(alignment: .leading, spacing: 16) {
                if device.kind.supportsPowerControl {
                    Toggle("Power", isOn: Binding(get: { snapshot.deviceState.isOn }, set: { value in Task { await store.setPower(device, value: value) } }))
                } else if device.kind == .lock {
                    Toggle("Locked", isOn: Binding(get: { snapshot.deviceState.isLocked }, set: { value in Task { await store.setLocked(device, value: value) } }))
                } else if device.kind == .sensor || device.kind == .thermostat {
                    LabeledContent("Temperature", value: snapshot.deviceState.temperature.formatted(.number.precision(.fractionLength(1))) + " °C")
                    Slider(value: Binding(get: { snapshot.deviceState.temperature }, set: { value in Task { await store.setTemperature(device, value: value) } }), in: -20...50, step: 0.5)
                        .accessibilityLabel("Simulated temperature")
                    if device.kind == .thermostat {
                        LabeledContent("Heating Setpoint", value: snapshot.deviceState.heatingSetpoint.formatted(.number.precision(.fractionLength(1))) + " °C")
                    }
                } else {
                    LabeledContent("Position", value: snapshot.deviceState.isOn ? "1" : "0")
                    Button("Toggle Switch") { Task { await store.toggleSwitch(device) } }
                }
            }
            .disabled(snapshot.state != .running)
            .padding(.vertical, 4)
        }
    }
}
private struct DeviceNetworkSection: View {
    let device: MatterDevice
    let snapshot: MatterDeviceSnapshot
    let store: SimulationStore
    let start: () -> Void
    var body: some View {
        GroupBox("Network Endpoint") {
            VStack(alignment: .leading, spacing: 10) {
                DetailRow(label: "Device UUID", value: device.id.uuidString)
                DetailRow(label: "UDP Port", value: String(device.port))
                DetailRow(label: "Transport", value: "Native IPv6 / UDP")
                ForEach(snapshot.addresses, id: \.self) { address in
                    DetailRow(label: "Host Address", value: address)
                }
                Label(snapshot.state.rawValue.capitalized, systemImage: snapshot.state == .running ? "network" : "network.slash")
                    .foregroundStyle(snapshot.state == .running ? .green : .secondary)
                if let error = snapshot.lastError { Text(error).font(.caption).foregroundStyle(.red) }
                Button(snapshot.state == .running ? "Stop Device" : "Start Device") {
                    if snapshot.state == .running { Task { await store.stop(device) } } else { start() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(snapshot.state == .starting || snapshot.state == .stopping)
            }
            .padding(.vertical, 4)
        }
    }
}
private struct DeviceCommissioningSection: View {
    let device: MatterDevice
    let snapshot: MatterDeviceSnapshot
    let store: SimulationStore
    var body: some View {
        GroupBox("Add This Device to Matter") {
            VStack(alignment: .leading, spacing: 14) {
                Text("Scan this QR code or enter the manual pairing code in a Matter controller on the same local network.")
                    .foregroundStyle(.secondary)
                if snapshot.enhancedCommissioningWindow {
                    Text("Use the pairing code provided by the controller that opened this commissioning window.")
                        .foregroundStyle(.secondary)
                } else if let payload = try? device.configuration().setupPayload() {
                    HStack(spacing: 20) {
                        MatterQRCode(payload: payload.qrCode)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Manual Pairing Code").font(.caption).foregroundStyle(.secondary)
                            Text(payload.manualCode).font(.title2.monospaced().bold()).textSelection(.enabled)
                            Button("Copy Code") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(payload.manualCode, forType: .string) }
                        }
                    }
                    DisclosureGroup("Setup Payload") { Text(payload.qrCode).font(.caption.monospaced()).textSelection(.enabled) }
                }
                if snapshot.commissioningWindowOpen, let deadline = snapshot.commissioningDeadline {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Label("Commissioning window: \(max(0, Int(deadline.timeIntervalSince(context.date)))) seconds remaining", systemImage: "qrcode.viewfinder")
                            .foregroundStyle(.green)
                    }
                } else {
                    Button("Open Commissioning Window") { Task { await store.openWindow(device) } }
                        .buttonStyle(.borderedProminent).disabled(snapshot.state != .running)
                }
            }
            .padding(.vertical, 4)
        }
    }
}
private struct MatterQRCode: View {
    let payload: String
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).interpolation(.none).resizable().scaledToFit() }
            else { ProgressView() }
        }
        .frame(width: 136, height: 136).padding(12).background(.white, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel("Matter commissioning QR code")
        .task(id: payload) {
            let filter = CIFilter.qrCodeGenerator(); filter.message = Data(payload.utf8); filter.correctionLevel = "M"
            if let output = filter.outputImage, let cgImage = CIContext().createCGImage(output.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), from: output.extent.applying(CGAffineTransform(scaleX: 8, y: 8))) {
                image = NSImage(cgImage: cgImage, size: .zero)
            }
        }
    }
}
private struct DeviceFabricsSection: View {
    let fabrics: [MatterFabric]
    var body: some View {
        GroupBox("Matter Fabrics") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(fabrics) { fabric in
                    DetailRow(label: fabric.label.isEmpty ? "Fabric \(fabric.index)" : fabric.label, value: String(format: "%016llX", fabric.fabricID))
                }
            }
            .padding(.vertical, 4)
        }
    }
}
private struct DeviceEventsSection: View {
    let events: [String]
    var body: some View {
        DisclosureGroup("Recent Activity") {
            Text(events.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
private struct DetailRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.body.monospaced()).textSelection(.enabled).multilineTextAlignment(.trailing)
        }
    }
}
