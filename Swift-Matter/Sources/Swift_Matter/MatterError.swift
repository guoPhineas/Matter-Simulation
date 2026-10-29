//
//  MatterError.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation

public enum MatterError: LocalizedError, Sendable, Equatable {
    case malformed(String), invalidConfiguration(String), unsupported(String), storage(String), network(String)
    case authenticationFailed
    public var errorDescription: String? {
        switch self {
        case .malformed(let message): "Invalid Matter message: \(message)"
        case .invalidConfiguration(let message): message
        case .authenticationFailed: "Matter authentication failed."
        case .unsupported(let message): "Unsupported Matter operation: \(message)"
        case .storage(let message): "Device storage failed: \(message)"
        case .network(let message): "Network error: \(message)"
        }
    }
}
struct ByteReader {
    let bytes: [UInt8]
    var offset = 0
    init(_ data: Data) { bytes = Array(data) }
    var remaining: Int { bytes.count - offset }
    mutating func read(_ count: Int) throws -> Data {
        guard count >= 0, count <= remaining else { throw MatterError.malformed("Truncated payload") }
        defer { offset += count }
        return Data(bytes[offset..<(offset + count)])
    }
    mutating func byte() throws -> UInt8 { try read(1).first! }
    mutating func integer<T: FixedWidthInteger>(_ type: T.Type = T.self) throws -> T {
        let data = try read(MemoryLayout<T>.size)
        return data.enumerated().reduce(T.zero) { $0 | (T($1.element) << ($1.offset * 8)) }
    }
}
extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
    init?(hex: String) {
        guard hex.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []; var index = hex.startIndex
        while index < hex.endIndex {
            let end = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<end], radix: 16) else { return nil }
            bytes.append(byte); index = end
        }
        self.init(bytes)
    }
    var hex: String { map { String(format: "%02X", $0) }.joined() }
}
