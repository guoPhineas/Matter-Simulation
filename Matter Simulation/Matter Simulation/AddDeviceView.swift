//
//  AddDeviceView.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/27.
//

import SwiftUI
import Swift_Matter
import AppKit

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
                    HStack(spacing: 12) {
                        Image(systemName: "externaldrive")
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(diskImagePath.isEmpty ? "No disk image selected" : URL(fileURLWithPath: diskImagePath).lastPathComponent)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            if !diskImagePath.isEmpty {
                                Text(diskImagePath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }

                        Spacer()

                        Button("Choose…") {
                            chooseDiskImage()
                        }
                    }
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
        guard FileManager.default.fileExists(atPath: trimmedDiskImagePath) else {
            validationMessage = "The selected Linux disk image could not be found."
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

    private func chooseDiskImage() {
        let panel = NSOpenPanel()
        panel.title = "Choose Linux Disk Image"
        panel.message = "Select a bootable Linux guest disk image."
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        diskImagePath = url.path
        validationMessage = nil
    }
}
