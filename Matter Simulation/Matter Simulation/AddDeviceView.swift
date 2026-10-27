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
    @State private var diskImagePath = ""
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

                Section("Linux Guest") {
                    TextField("Bootable Linux disk image path", text: $diskImagePath)
                        .textContentType(.URL)
                    Text(
                        "The guest must contain a Matter device agent configured to use DHCP. Its bridged network interface will request an address from the physical router."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Section {
                    Label(
                        "A pairing code and device UUID will be generated automatically. The device receives its LAN address inside the Linux guest.",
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
        let trimmedDiskImagePath = diskImagePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDiskImagePath.isEmpty else {
            validationMessage = "Choose a bootable Linux disk image before creating the device."
            return
        }

        let device = MatterDevice(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            diskImagePath: trimmedDiskImagePath
        )
        onCreate(device)
        dismiss()
    }
}
