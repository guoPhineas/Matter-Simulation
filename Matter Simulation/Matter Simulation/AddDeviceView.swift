//
//  AddDeviceView.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import SwiftUI
import Swift_Matter

struct AddDeviceView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind: MatterDeviceKind = .light
    @State private var port: Int
    @State private var discriminator = Int.random(in: 0...4095)
    @State private var setupPIN = Int(MatterSetupPayload.randomPasscode())
    @State private var validationMessage: String?
    let usedPorts: Set<Int>
    let onCreate: (MatterDevice) throws -> Void

    init(usedPorts: Set<Int>, onCreate: @escaping (MatterDevice) throws -> Void) {
        self.usedPorts = usedPorts; self.onCreate = onCreate
        var available = 5540
        while usedPorts.contains(available) && available < 65535 { available += 1 }
        _port = State(initialValue: available)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Device") {
                    TextField("Name", text: $name)
                    Picker("Category", selection: $kind) {
                        ForEach(MatterDeviceKind.allCases) { kind in
                            Label(kind.displayName, systemImage: kind.systemImage).tag(kind)
                        }
                    }
                }
                Section("Network") {
                    TextField("UDP Port", value: $port, format: .number.grouping(.never))
                    Text("Each device uses the Mac’s network interface and a separate UDP port.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Commissioning") {
                    TextField("Discriminator", value: $discriminator, format: .number.grouping(.never))
                    TextField("Setup PIN", value: $setupPIN, format: .number.grouping(.never))
                    Button("Generate New Setup PIN") { setupPIN = Int(MatterSetupPayload.randomPasscode()) }
                    Text("The QR code, manual pairing code, and device UUID are generated automatically.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Development Identity") {
                    LabeledContent("Vendor ID", value: "0xFFF1")
                    LabeledContent("Product ID", value: "0x8000")
                    Text("Uses the Matter SDK’s public development attestation credentials.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let validationMessage {
                    Section { Text(validationMessage).foregroundStyle(.red) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Matter Device")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: createDevice)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .frame(width: 460, height: 560)
    }
    private func createDevice() {
        do {
            guard !usedPorts.contains(port) else { throw MatterError.invalidConfiguration("This UDP port is already assigned to another device.") }
            let device = MatterDevice(name: name.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind, port: port, discriminator: discriminator, setupPIN: setupPIN)
            _ = try device.configuration()
            try onCreate(device); dismiss()
        } catch { validationMessage = error.localizedDescription }
    }
}
