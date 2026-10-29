//
//  MatterTLV.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation

public enum MatterTLVTag: Sendable, Equatable {
    case anonymous, context(UInt8), common(UInt32), implicit(UInt32)
    case qualified(vendor: UInt16, profile: UInt16, number: UInt32)
}
public indirect enum MatterTLVValue: Sendable, Equatable {
    case unsigned(UInt64), signed(Int64), boolean(Bool), float(Float), double(Double), string(String), bytes(Data), null
    case structure([MatterTLVElement]), array([MatterTLVElement]), list([MatterTLVElement])
}
public struct MatterTLVElement: Sendable, Equatable {
    public var tag: MatterTLVTag
    public var value: MatterTLVValue
    public init(_ tag: MatterTLVTag, _ value: MatterTLVValue) { self.tag = tag; self.value = value }
    public init(_ value: MatterTLVValue) { self.tag = .anonymous; self.value = value }
    public static func field(_ tag: UInt8, _ value: MatterTLVValue) -> Self { .init(.context(tag), value) }
    public static func uint(_ tag: UInt8, _ value: UInt64) -> Self { .field(tag, .unsigned(value)) }
    public static func data(_ tag: UInt8, _ value: Data) -> Self { .field(tag, .bytes(value)) }
    public static func bool(_ tag: UInt8, _ value: Bool) -> Self { .field(tag, .boolean(value)) }
    public static func text(_ tag: UInt8, _ value: String) -> Self { .field(tag, .string(value)) }
    public var children: [Self] { switch value { case .structure(let v), .array(let v), .list(let v): v; default: [] } }
    public subscript(_ tag: UInt8) -> Self? { children.first { $0.tag == .context(tag) } }
    public var uint: UInt64? { if case .unsigned(let n) = value { n } else { nil } }
    public var int: Int64? { if case .signed(let n) = value { n } else { uint.flatMap(Int64.init(exactly:)) } }
    public var data: Data? { if case .bytes(let d) = value { d } else { nil } }
    public var string: String? { if case .string(let s) = value { s } else { nil } }
    public var bool: Bool? { if case .boolean(let b) = value { b } else { nil } }
    public func requiring(_ tag: UInt8) throws -> Self {
        guard let element = self[tag] else { throw MatterError.malformed("Missing TLV field \(tag)") }; return element
    }
    public func requiringData(_ tag: UInt8) throws -> Data {
        guard let value = self[tag]?.data else { throw MatterError.malformed("Missing byte field \(tag)") }; return value
    }
    public func requiringUInt(_ tag: UInt8) throws -> UInt64 {
        guard let value = self[tag]?.uint else { throw MatterError.malformed("Missing integer field \(tag)") }; return value
    }
}
public enum MatterTLV {
    public static func encode(_ element: MatterTLVElement) -> Data { var data = Data(); write(element, into: &data); return data }
    public static func decode(_ data: Data) throws -> MatterTLVElement {
        guard data.count <= 65_535 else { throw MatterError.malformed("TLV payload too large") }
        var reader = ByteReader(data); let element = try read(&reader, depth: 0)
        guard reader.remaining == 0 else { throw MatterError.malformed("Trailing TLV bytes") }; return element
    }
    private static func write(_ element: MatterTLVElement, into data: inout Data) {
        var payload = Data(); let type: UInt8
        func width(_ n: UInt64) -> Int { n <= 0xff ? 1 : n <= 0xffff ? 2 : n <= 0xffffffff ? 4 : 8 }
        func emit(_ n: UInt64, count: Int) { for i in 0..<count { payload.append(UInt8(truncatingIfNeeded: n >> (8 * i))) } }
        switch element.value {
        case .unsigned(let n): let size = width(n); type = 4 + UInt8(size.trailingZeroBitCount); emit(n, count: size)
        case .signed(let n):
            let size = n >= -128 && n <= 127 ? 1 : n >= -32768 && n <= 32767 ? 2 : n >= Int64(Int32.min) && n <= Int64(Int32.max) ? 4 : 8
            type = UInt8(size.trailingZeroBitCount); emit(UInt64(bitPattern: n), count: size)
        case .boolean(let b): type = b ? 9 : 8
        case .float(let n): type = 10; payload.appendLE(n.bitPattern)
        case .double(let n): type = 11; payload.appendLE(n.bitPattern)
        case .string(let string):
            let bytes = Data(string.utf8); let size = width(UInt64(bytes.count)); type = 12 + UInt8(size.trailingZeroBitCount)
            emit(UInt64(bytes.count), count: size); payload.append(bytes)
        case .bytes(let bytes):
            let size = width(UInt64(bytes.count)); type = 16 + UInt8(size.trailingZeroBitCount)
            emit(UInt64(bytes.count), count: size); payload.append(bytes)
        case .null: type = 20
        case .structure(let children), .array(let children), .list(let children):
            switch element.value { case .structure: type = 21; case .array: type = 22; default: type = 23 }
            for child in children { write(child, into: &payload) }; payload.append(24)
        }
        switch element.tag {
        case .anonymous: data.append(type)
        case .context(let n): data.append(0x20 | type); data.append(n)
        case .common(let n): data.append((n <= 0xffff ? 0x40 : 0x60) | type); if n <= 0xffff { data.appendLE(UInt16(n)) } else { data.appendLE(n) }
        case .implicit(let n): data.append((n <= 0xffff ? 0x80 : 0xa0) | type); if n <= 0xffff { data.appendLE(UInt16(n)) } else { data.appendLE(n) }
        case .qualified(let vendor, let profile, let n):
            data.append((n <= 0xffff ? 0xc0 : 0xe0) | type); data.appendLE(vendor); data.appendLE(profile)
            if n <= 0xffff { data.appendLE(UInt16(n)) } else { data.appendLE(n) }
        }; data.append(payload)
    }
    private static func read(_ reader: inout ByteReader, depth: Int) throws -> MatterTLVElement {
        guard depth < 32 else { throw MatterError.malformed("TLV nesting limit exceeded") }
        let control = try reader.byte(); let type = control & 31; let tag: MatterTLVTag
        switch control >> 5 {
        case 0: tag = .anonymous
        case 1: tag = .context(try reader.byte())
        case 2: tag = .common(UInt32(try reader.integer(UInt16.self)))
        case 3: tag = .common(try reader.integer(UInt32.self))
        case 4: tag = .implicit(UInt32(try reader.integer(UInt16.self)))
        case 5: tag = .implicit(try reader.integer(UInt32.self))
        default:
            let vendor = try reader.integer(UInt16.self), profile = try reader.integer(UInt16.self)
            let number: UInt32 = control >> 5 == 6 ? UInt32(try reader.integer(UInt16.self)) : try reader.integer(UInt32.self)
            tag = .qualified(vendor: vendor, profile: profile, number: number)
        }
        func unsigned(_ size: Int, _ reader: inout ByteReader) throws -> UInt64 { try reader.read(size).enumerated().reduce(0) { $0 | (UInt64($1.element) << ($1.offset * 8)) } }
        let value: MatterTLVValue
        switch type {
        case 0...3:
            let bits = 8 << Int(type); let raw = try unsigned(bits / 8, &reader)
            value = .signed(Int64(bitPattern: raw << (64 - bits)) >> (64 - bits))
        case 4...7: value = .unsigned(try unsigned(1 << Int(type - 4), &reader))
        case 8, 9: value = .boolean(type == 9)
        case 10: value = .float(Float(bitPattern: try reader.integer(UInt32.self)))
        case 11: value = .double(Double(bitPattern: try reader.integer(UInt64.self)))
        case 12...19:
            let length = try unsigned(1 << Int((type - 12) % 4), &reader)
            guard length <= UInt64(reader.remaining) else { throw MatterError.malformed("TLV string length") }
            let bytes = try reader.read(Int(length))
            if type < 16 {
                guard let string = String(data: bytes, encoding: .utf8) else { throw MatterError.malformed("Invalid UTF-8") }; value = .string(string)
            } else { value = .bytes(bytes) }
        case 20: value = .null
        case 21...23:
            var children: [MatterTLVElement] = []
            while true {
                guard reader.remaining > 0 else { throw MatterError.malformed("Unterminated TLV container") }
                if reader.bytes[reader.offset] == 24 { reader.offset += 1; break }
                children.append(try read(&reader, depth: depth + 1))
            }; value = type == 21 ? .structure(children) : type == 22 ? .array(children) : .list(children)
        default: throw MatterError.malformed("Reserved TLV element")
        }; return .init(tag, value)
    }
}
