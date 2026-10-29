//
//  MatterDeviceConfiguration.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation

public struct MatterDeviceConfiguration: Codable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var kind: MatterDeviceKind
    public var port: UInt16
    public var discriminator: UInt16
    public var passcode: UInt32
    public var vendorID: UInt16
    public var productID: UInt16
    public init(id: UUID = UUID(), name: String, kind: MatterDeviceKind = .light, port: UInt16 = 5540, discriminator: UInt16 = .random(in: 0...4095), passcode: UInt32 = MatterSetupPayload.randomPasscode(), vendorID: UInt16 = 0xfff1, productID: UInt16 = 0x8000) {
        self.id = id; self.name = name; self.kind = kind; self.port = port; self.discriminator = discriminator
        self.passcode = passcode; self.vendorID = vendorID; self.productID = productID
    }
    public func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 32 else { throw MatterError.invalidConfiguration("Enter a device name of 1 to 32 UTF-8 bytes.") }
        guard port >= 1024 else { throw MatterError.invalidConfiguration("Use a UDP port between 1024 and 65535.") }
        _ = try setupPayload()
    }
    public func setupPayload() throws -> MatterSetupPayload { try .init(vendorID: vendorID, productID: productID, discriminator: discriminator, passcode: passcode) }
}

public enum MatterRuntimeState: String, Codable, Sendable {
    case stopped, starting, running, stopping, failed
}
public struct MatterDeviceSnapshot: Sendable, Equatable {
    public var state: MatterRuntimeState = .stopped
    public var deviceState = MatterDeviceState()
    public var fabrics: [MatterFabric] = []
    public var commissioningWindowOpen = false
    public var enhancedCommissioningWindow = false
    public var commissioningDeadline: Date?
    public var addresses: [String] = []
    public var lastError: String?
    public var recentEvents: [String] = []
    public init() {}
}

public protocol MatterDeviceStorage: Sendable {
    func load(deviceID: UUID) async throws -> Data?
    func save(_ data: Data, deviceID: UUID) async throws
    func remove(deviceID: UUID) async throws
}
public actor MatterFileStorage: MatterDeviceStorage {
    private let directory: URL
    public init(directory: URL) { self.directory = directory }
    public func load(deviceID: UUID) throws -> Data? {
        let url = directory.appendingPathComponent(deviceID.uuidString).appendingPathExtension("json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }; return try Data(contentsOf: url)
    }
    public func save(_ data: Data, deviceID: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent(deviceID.uuidString).appendingPathExtension("json")
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    public func remove(deviceID: UUID) throws {
        let url = directory.appendingPathComponent(deviceID.uuidString).appendingPathExtension("json")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}

struct MatterPersistentState: Codable, Sendable {
    var version = 1
    var state = MatterDeviceState()
    var fabrics: [MatterFabric] = []
    var acl: [MatterACLEntry] = []
    var dataVersion: UInt32 = .random(in: 1...UInt32.max)
    var nodeLabel: String?
    var location = "XX"
    var groupKeys: [MatterGroupKeySet] = []
}
struct MatterGroupKeySet: Codable, Sendable {
    let fabricIndex: UInt8
    let id: UInt16
    let policy: UInt8
    var keys: [Data?]
    var startTimes: [UInt64?]
}
struct MatterACLEntry: Codable, Sendable {
    var privilege: UInt8
    var authenticationMode: UInt8 = 2
    var subjects: [UInt64]
    var targets: [MatterACLTarget] = []
    var fabricIndex: UInt8
}
struct MatterACLTarget: Codable, Sendable {
    var cluster: UInt32?
    var endpoint: UInt16?
    var deviceType: UInt32?
}
