//
//  MatterGuestControlClient.swift
//  Swift-Matter
//
//  Created by Phineas Guo on 2026/10/27.
//

import Foundation
import Darwin

public enum MatterGuestControlError: LocalizedError, Sendable {
    case invalidAddress
    case timeout
    case invalidResponse
    case deviceNotFound

    public var errorDescription: String? {
        switch self {
        case .invalidAddress:
            "The Linux guest address is invalid."
        case .timeout:
            "The Linux guest did not respond before the request timed out."
        case .invalidResponse:
            "The Linux guest returned an invalid control response."
        case .deviceNotFound:
            "The Matter device was not found on the local network."
        }
    }
}

public actor MatterGuestControlClient {
    public let port: UInt16
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(port: UInt16 = 5540) {
        self.port = port
    }

    public func discover(
        deviceID: UUID,
        timeout: Duration = .seconds(3)
    ) async throws -> (address: String, state: MatterDeviceState) {
        let response = try await exchange(
            MatterControlMessage(kind: .getState, deviceID: deviceID),
            address: nil,
            timeout: timeout
        )
        guard let address = response.address else {
            throw MatterGuestControlError.deviceNotFound
        }
        return (address, response.state)
    }

    public func send(
        _ message: MatterControlMessage,
        to address: String,
        timeout: Duration = .seconds(3)
    ) async throws -> MatterDeviceState {
        try await exchange(message, address: address, timeout: timeout).state
    }

    private func exchange(
        _ message: MatterControlMessage,
        address: String?,
        timeout: Duration
    ) async throws -> (address: String?, state: MatterDeviceState) {
        let data = try encoder.encode(message)
        let port = UInt16(self.port)

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let socketFD = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
                    guard socketFD >= 0 else {
                        throw POSIXError(.init(rawValue: errno) ?? .EIO)
                    }
                    defer { close(socketFD) }

                    var broadcast = Int32(1)
                    guard setsockopt(
                        socketFD,
                        SOL_SOCKET,
                        SO_BROADCAST,
                        &broadcast,
                        socklen_t(MemoryLayout<Int32>.size)
                    ) == 0 else {
                        throw POSIXError(.init(rawValue: errno) ?? .EIO)
                    }

                    var receiveTimeout = timeval(
                        tv_sec: Int(timeout.components.seconds),
                        tv_usec: Int32(timeout.components.attoseconds / 1_000_000_000_000)
                    )
                    setsockopt(
                        socketFD,
                        SOL_SOCKET,
                        SO_RCVTIMEO,
                        &receiveTimeout,
                        socklen_t(MemoryLayout<timeval>.size)
                    )

                    var destination = sockaddr_in()
                    destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                    destination.sin_family = sa_family_t(AF_INET)
                    destination.sin_port = port.bigEndian
                    let destinationAddress = address ?? "255.255.255.255"
                    guard inet_pton(AF_INET, destinationAddress, &destination.sin_addr) == 1 else {
                        throw MatterGuestControlError.invalidAddress
                    }
                    let sent = withUnsafePointer(to: &destination) { destinationPointer in
                        destinationPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                            data.withUnsafeBytes { bytes in
                                sendto(
                                    socketFD,
                                    bytes.baseAddress,
                                    data.count,
                                    0,
                                    socketAddress,
                                    socklen_t(MemoryLayout<sockaddr_in>.size)
                                )
                            }
                        }
                    }
                    guard sent == data.count else {
                        throw POSIXError(.init(rawValue: errno) ?? .EIO)
                    }

                    var buffer = [UInt8](repeating: 0, count: 65535)
                    var source = sockaddr_in()
                    var sourceLength = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let received = withUnsafeMutablePointer(to: &source) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            recvfrom(socketFD, &buffer, buffer.count, 0, $0, &sourceLength)
                        }
                    }
                    guard received > 0 else {
                        if errno == EAGAIN || errno == EWOULDBLOCK {
                            throw MatterGuestControlError.timeout
                        }
                        throw POSIXError(.init(rawValue: errno) ?? .EIO)
                    }

                    let response = try self.decoder.decode(
                        MatterControlMessage.self,
                        from: Data(buffer.prefix(received))
                    )
                    guard response.kind == .state, let state = response.state else {
                        throw MatterGuestControlError.invalidResponse
                    }

                    var addressBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    let sourceAddress = inet_ntop(
                        AF_INET,
                        &source.sin_addr,
                        &addressBuffer,
                        socklen_t(addressBuffer.count)
                    )
                    let resolvedAddress = sourceAddress.map { String(cString: $0) }
                    continuation.resume(returning: (resolvedAddress, state))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
