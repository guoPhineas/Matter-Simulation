//
//  MatterMessage.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation

public struct MatterMessageHeader: Sendable, Equatable {
    public var sessionID: UInt16 = 0
    public var securityFlags: UInt8 = 0
    public var counter: UInt32
    public var sourceNodeID: UInt64?
    public var destinationNodeID: UInt64?
    public init(sessionID: UInt16 = 0, counter: UInt32, sourceNodeID: UInt64? = nil, destinationNodeID: UInt64? = nil) {
        self.sessionID = sessionID; self.counter = counter; self.sourceNodeID = sourceNodeID; self.destinationNodeID = destinationNodeID
    }
    public var encoded: Data {
        var data = Data([(sourceNodeID == nil ? 0 : 4) | (destinationNodeID == nil ? 0 : 1)])
        data.appendLE(sessionID); data.append(securityFlags); data.appendLE(counter)
        if let sourceNodeID { data.appendLE(sourceNodeID) }; if let destinationNodeID { data.appendLE(destinationNodeID) }; return data
    }
    static func decode(_ reader: inout ByteReader) throws -> Self {
        let flags = try reader.byte()
        guard flags >> 4 == 0, flags & 3 <= 1, flags & 8 == 0 else { throw MatterError.unsupported("Message header flags") }
        let session = try reader.integer(UInt16.self), security = try reader.byte(), count = try reader.integer(UInt32.self)
        guard security == 0 else { throw MatterError.unsupported("Group sessions and private headers") }
        let source: UInt64? = flags & 4 == 0 ? nil : try reader.integer(UInt64.self)
        let destination: UInt64? = flags & 3 == 0 ? nil : try reader.integer(UInt64.self)
        return .init(sessionID: session, counter: count, sourceNodeID: source, destinationNodeID: destination)
    }
    func nonce(source: UInt64) -> Data { var d = Data([securityFlags]); d.appendLE(counter); d.appendLE(source); return d }
}
public struct MatterExchangeMessage: Sendable, Equatable {
    public var initiator: Bool
    public var needsAcknowledgement: Bool
    public var opcode: UInt8
    public var exchangeID: UInt16
    public var protocolID: UInt16
    public var acknowledgedCounter: UInt32?
    public var payload: Data
    public init(initiator: Bool = false, needsAcknowledgement: Bool = true, opcode: UInt8, exchangeID: UInt16, protocolID: UInt16 = 0, acknowledgedCounter: UInt32? = nil, payload: Data = Data()) {
        self.initiator = initiator; self.needsAcknowledgement = needsAcknowledgement; self.opcode = opcode
        self.exchangeID = exchangeID; self.protocolID = protocolID; self.acknowledgedCounter = acknowledgedCounter; self.payload = payload
    }
    public var encoded: Data {
        var data = Data([(initiator ? 1 : 0) | (needsAcknowledgement ? 4 : 0) | (acknowledgedCounter == nil ? 0 : 2), opcode])
        data.appendLE(exchangeID); data.appendLE(protocolID)
        if let acknowledgedCounter { data.appendLE(acknowledgedCounter) }; data.append(payload); return data
    }
    public static func decode(_ data: Data) throws -> Self {
        var reader = ByteReader(data); let flags = try reader.byte(), opcode = try reader.byte()
        guard flags & 0xe8 == 0 else { throw MatterError.unsupported("Exchange extensions") }
        let exchange = try reader.integer(UInt16.self)
        if flags & 0x10 != 0 { guard try reader.integer(UInt16.self) == 0 else { throw MatterError.unsupported("Vendor protocol") } }
        let proto = try reader.integer(UInt16.self)
        let ack: UInt32? = flags & 2 == 0 ? nil : try reader.integer(UInt32.self)
        return .init(initiator: flags & 1 != 0, needsAcknowledgement: flags & 4 != 0, opcode: opcode, exchangeID: exchange, protocolID: proto, acknowledgedCounter: ack, payload: try reader.read(reader.remaining))
    }
}
