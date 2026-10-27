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
    let virtualMachineManager: MatterVirtualMachineManager
    let guestControlClient: MatterGuestControlClient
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
                            set: { newValue in
                                Task {
                                    await setPower(newValue)
                                }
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
                DetailRow(
                    label: "Guest DHCP address",
                    value: device.guestIPAddress ?? "Waiting for Linux guest"
                )
                DetailRow(
                    label: "Guest MAC address",
                    value: device.guestMACAddress ?? "Assigned by Virtualization.framework"
                )
                DetailRow(label: "Linux disk image", value: device.diskImagePath)
                Label(
                    vmStatusText,
                    systemImage: vmStatusSymbol
                )
                .foregroundStyle(device.vmState == .running ? .green : .secondary)
                if let lastError = virtualMachineManager.statuses[device.id]?.errorMessage {
                    Text(lastError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                HStack {
                    Button(device.vmState == .running ? "Stop Linux guest" : "Start Linux guest") {
                        toggleVirtualMachine()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(device.vmState == .starting || device.vmState == .stopping)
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
        guard pairingCode == device.pairingCode else {
            commissioningMessage = "The pairing code is invalid."
            return
        }
        Task {
            do {
                let state = try await guestControlClient.send(
                    MatterControlMessage(
                        kind: .commission,
                        deviceID: device.id,
                        pairingCode: pairingCode
                    ),
                    to: try guestAddress()
                )
                device.isCommissioned = state.isCommissioned
                device.isOn = state.isOn
                commissioningMessage = "The Linux guest accepted the commissioning request."
            } catch {
                commissioningMessage = error.localizedDescription
            }
        }
    }

    private func setPower(_ value: Bool) async {
        do {
            let state = try await guestControlClient.send(
                MatterControlMessage(
                    kind: .setPower,
                    deviceID: device.id,
                    requestedPower: value
                ),
                to: try guestAddress()
            )
            device.isOn = state.isOn
            device.isCommissioned = state.isCommissioned
        } catch {
            commissioningMessage = error.localizedDescription
        }
    }

    private func guestAddress() throws -> String {
        guard let address = device.guestIPAddress, !address.isEmpty else {
            throw MatterGuestControlError.deviceNotFound
        }
        return address
    }

    private var vmStatusText: String {
        switch device.vmState {
        case .running:
            "Linux guest is running with bridged networking"
        case .starting:
            "Starting Linux guest"
        case .stopping:
            "Stopping Linux guest"
        case .failed:
            "Linux guest failed to start"
        case .stopped:
            "Linux guest is stopped"
        }
    }

    private var vmStatusSymbol: String {
        device.vmState == .running ? "network" : "network.slash"
    }

    private func toggleVirtualMachine() {
        Task {
            if device.vmState == .running {
                await virtualMachineManager.stop(deviceID: device.id)
            } else {
                await virtualMachineManager.start(
                    deviceID: device.id,
                    guest: device.guestConfiguration
                )
            }
            if let status = virtualMachineManager.statuses[device.id] {
                device.vmState = status.state
                device.guestIPAddress = status.ipAddress
                device.guestMACAddress = status.macAddress
            }
        }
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
