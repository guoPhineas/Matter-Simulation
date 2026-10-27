//
//  DeviceDetailView.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/27.
//

import SwiftUI
import Swift_Matter

struct DeviceDetailView: View {
    @Bindable var device: MatterDevice
    @Binding var simulator: MatterDeviceSimulator
    let networkService: MatterNetworkService
    @State private var pairingCode = ""
    @State private var commissioningMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                stateSection
                networkSection
                commissioningSection
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(32)
        }
        .navigationTitle(device.name)
        .onAppear {
            pairingCode = device.pairingCode
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: device.kind.systemImage)
                .font(.system(size: 30))
                .foregroundStyle(.tint)
                .frame(width: 64, height: 64)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))

            VStack(alignment: .leading, spacing: 4) {
                Text(device.name)
                    .font(.largeTitle.bold())
                Text(device.kind.displayName)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Label(
                device.isCommissioned ? "Commissioned" : "Ready to commission",
                systemImage: device.isCommissioned ? "checkmark.seal.fill" : "circle.dashed"
            )
            .foregroundStyle(device.isCommissioned ? .green : .secondary)
        }
    }

    private var stateSection: some View {
        GroupBox("Current State") {
            VStack(alignment: .leading, spacing: 16) {
                if device.kind.supportsPowerControl {
                    HStack {
                        Label("Power", systemImage: device.isOn ? "lightbulb.fill" : "lightbulb")
                        Spacer()
                        Toggle("Power", isOn: Binding(
                            get: { device.isOn },
                            set: { _ in
                                let state = simulator.togglePower(for: device.id)
                                device.isOn = state.isOn
                                networkService.setPower(state.isOn, for: device.id)
                            }
                        ))
                        .labelsHidden()
                    }
                } else {
                    Label("This device category exposes status only.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var networkSection: some View {
        GroupBox("Network Endpoint") {
            VStack(alignment: .leading, spacing: 10) {
                DetailRow(label: "Device UUID", value: device.id.uuidString)
                DetailRow(label: "IP address", value: device.ipAddress)
                DetailRow(label: "Port", value: String(device.port))
                Label(
                    networkService.isRunning ? "UDP network service is running" : "UDP network service is stopped",
                    systemImage: networkService.isRunning ? "network" : "network.slash"
                )
                .foregroundStyle(networkService.isRunning ? .green : .secondary)
                if let lastError = networkService.lastError {
                    Text(lastError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var commissioningSection: some View {
        GroupBox("Add This Device to Matter") {
            VStack(alignment: .leading, spacing: 14) {
                Text("Scan the QR code or enter this pairing code from another Matter controller on the local network.")
                    .foregroundStyle(.secondary)

                HStack {
                    Image(systemName: "qrcode")
                        .font(.system(size: 50))
                        .frame(width: 72, height: 72)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pairing code")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(pairingCode)
                            .font(.title2.monospaced().bold())
                            .textSelection(.enabled)
                    }

                    Spacer()
                }

                HStack {
                    TextField("Enter pairing code", text: $pairingCode)
                        .textFieldStyle(.roundedBorder)
                    Button("Commission") {
                        commissionDevice()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(pairingCode != device.pairingCode || device.isCommissioned)
                }

                if let commissioningMessage {
                    Label(commissioningMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func commissionDevice() {
        guard networkService.commission(
            deviceID: device.id,
            pairingCode: pairingCode
        ) else {
            commissioningMessage = "The pairing code is invalid."
            return
        }
        let state = simulator.commission(deviceID: device.id)
        device.isCommissioned = state.isCommissioned
        commissioningMessage = "The device is now available to Matter controllers on the simulated network."
    }
}

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.body.monospaced())
                .textSelection(.enabled)
        }
    }
}
