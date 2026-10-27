//
//  AddDeviceView.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/27.
//

import SwiftUI
import Swift_Matter

struct AddDeviceView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind: MatterDeviceKind = .light
    @State private var ipAddress = "192.168.1.100"
    @State private var port = "5540"
    @State private var validationMessage: String?

    let onCreate: (MatterDevice) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Device") {
                    TextField("Name", text: $name)
                    Picker("Category", selection: $kind) {
                        ForEach(MatterDeviceKind.allCases) { kind in
                            Label(kind.displayName, systemImage: kind.systemImage)
                                .tag(kind)
                        }
                    }
                }

                Section("Network Endpoint") {
                    TextField("IP address", text: $ipAddress)
                        .textContentType(.URL)
                    TextField("Port", text: $port)
                        .onChange(of: port) { _, value in
                            port = value.filter(\.isNumber)
                        }
                }

                Section {
                    Label(
                        "A pairing code and device UUID will be generated automatically.",
                        systemImage: "wand.and.stars"
                    )
                    .foregroundStyle(.secondary)
                }

                if let validationMessage {
                    Section {
                        Text(validationMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Matter Device")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        createDevice()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .frame(width: 460, height: 430)
    }

    private func createDevice() {
        guard let parsedPort = Int(port), (1...65535).contains(parsedPort) else {
            validationMessage = "Enter a valid port between 1 and 65535."
            return
        }

        let trimmedIP = ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty, !trimmedIP.contains(" ") else {
            validationMessage = "Enter a valid local network IP address."
            return
        }

        let device = MatterDevice(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            ipAddress: trimmedIP,
            port: parsedPort
        )
        onCreate(device)
        dismiss()
    }
}
