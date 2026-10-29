//
//  MatterRuntimeTests.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import Testing
import CryptoKit
import SwiftECC
import BigInt
import Darwin
@testable import Swift_Matter

// A separate socket peer exercises actual encoded/encrypted datagrams through the listener.
private final class TestCommissioner {
    let socketFD: Int32
    var counter: UInt32 = 10
    var exchangeID: UInt16 = 1
    var serverSessionID: UInt16 = 0
    var clientSessionID: UInt16 = 100
    var keys: MatterSessionKeys?
    var localNodeID: UInt64 = 0
    var remoteNodeID: UInt64 = 0
    init(port: UInt16) throws {
        socketFD = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socketFD >= 0 else { throw MatterError.network("Test socket creation failed") }
        var address = sockaddr_in(); address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian; address.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)
        let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard connected == 0 else { close(socketFD); throw MatterError.network("Test socket connect failed") }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(socketFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }
    deinit { close(socketFD) }
    func transmit(_ message: MatterExchangeMessage, secure: Bool) throws {
        counter += 1; let header = MatterMessageHeader(sessionID: secure ? serverSessionID : 0, counter: counter)
        var body = message.encoded
        if secure { body = try MatterCrypto.seal(body, key: keys!.initiatorToResponder, nonce: header.nonce(source: localNodeID), aad: header.encoded) }
        let packet = header.encoded + body
        let count = packet.withUnsafeBytes { Darwin.send(socketFD, $0.baseAddress, packet.count, 0) }
        guard count == packet.count else { throw MatterError.network("Test socket send failed") }
    }
    func request(opcode: UInt8, fields: MatterTLVElement, responseOpcode: UInt8, protocolID: UInt16 = 0, secure: Bool = false, newExchange: Bool = false) throws -> MatterExchangeMessage {
        if newExchange { exchangeID += 1 }
        try transmit(.init(initiator: true, opcode: opcode, exchangeID: exchangeID, protocolID: protocolID, payload: MatterTLV.encode(fields)), secure: secure)
        return try receiveExpected(opcode: responseOpcode, protocolID: protocolID, exchange: exchangeID)
    }
    func receiveExpected(opcode: UInt8, protocolID: UInt16, exchange: UInt16? = nil) throws -> MatterExchangeMessage {
        for _ in 0..<20 {
            var buffer = [UInt8](repeating: 0, count: 2048)
            let count = recv(socketFD, &buffer, buffer.count, 0)
            guard count > 0 else { throw MatterError.network("Timed out waiting for opcode \(opcode)") }
            let packet = Data(buffer.prefix(count)); var reader = ByteReader(packet)
            let header = try MatterMessageHeader.decode(&reader), aad = Data(packet.prefix(reader.offset))
            var body = try reader.read(reader.remaining)
            if header.sessionID != 0 {
                guard header.sessionID == clientSessionID, let keys else { continue }
                body = try MatterCrypto.open(body, key: keys.responderToInitiator, nonce: header.nonce(source: remoteNodeID), aad: aad)
            }
            let response = try MatterExchangeMessage.decode(body)
            if response.needsAcknowledgement {
                try transmit(.init(initiator: !response.initiator, needsAcknowledgement: false, opcode: 0x10, exchangeID: response.exchangeID, acknowledgedCounter: header.counter), secure: header.sessionID != 0)
            }
            if response.opcode == opcode, response.protocolID == protocolID, exchange == nil || response.exchangeID == exchange { return response }
        }
        throw MatterError.network("Unexpected responses")
    }
    func invoke(cluster: UInt64, command: UInt64, fields: [MatterTLVElement], endpoint: UInt64 = 0) throws -> MatterTLVElement {
        let request = MatterTLVElement(.structure([.bool(0, false), .bool(1, false), .field(2, .array([.init(.structure([.field(0, .list([.uint(0, endpoint), .uint(1, cluster), .uint(2, command)])), .field(1, .structure(fields))]))])), .uint(255, 13)]))
        return try MatterTLV.decode(self.request(opcode: 8, fields: request, responseOpcode: 9, protocolID: 1, secure: true, newExchange: true).payload)
    }
    func pase(passcode: UInt32) throws {
        let random = try MatterCrypto.random(32)
        let request = MatterTLVElement(.structure([.data(1, random), .uint(2, UInt64(clientSessionID)), .uint(3, 0), .bool(4, false)]))
        let response = try self.request(opcode: 0x20, fields: request, responseOpcode: 0x21)
        let params = try MatterTLV.decode(response.payload)
        serverSessionID = UInt16(try params.requiringUInt(3))
        let salt = try params.requiring(4).requiringData(2), rounds = UInt32(try params.requiring(4).requiringUInt(1))
        var pin = Data(); pin.appendLE(passcode)
        let ws = try MatterCrypto.pbkdf(pin, salt: salt, rounds: rounds, count: 80)
        let domain = Domain.instance(curve: .EC256r1)
        let w0 = BInt(magnitude: Array(ws.prefix(40))).mod(domain.order), w1 = BInt(magnitude: Array(ws.suffix(40))).mod(domain.order)
        let scalar = BInt(magnitude: Array(P256.Signing.PrivateKey().rawRepresentation))
        let m = try domain.decodePoint(Array(MatterSPAKE2Responder.m)), n = try domain.decodePoint(Array(MatterSPAKE2Responder.n))
        let x = try domain.addPoints(domain.multiplyPoint(domain.g, scalar), domain.multiplyPoint(m, w0)), xBytes = Data(try domain.encodePoint(x))
        let round2 = try self.request(opcode: 0x22, fields: .init(.structure([.data(1, xBytes)])), responseOpcode: 0x23)
        let round2Fields = try MatterTLV.decode(round2.payload), yBytes = try round2Fields.requiringData(1)
        let y = try domain.decodePoint(Array(yBytes)), base = try domain.subtractPoints(y, domain.multiplyPoint(n, w0))
        let z = try domain.multiplyPoint(base, scalar), v = try domain.multiplyPoint(base, w1)
        let context = MatterCrypto.sha256(Data("CHIP PAKE V1 Commissioning".utf8) + MatterTLV.encode(request) + response.payload)
        let wBytes = w0.asMagnitudeBytes(); let padded = Data(repeating: 0, count: 32 - wBytes.count) + Data(wBytes)
        var transcript = Data()
        for field in [context, Data(), Data(), MatterSPAKE2Responder.m, MatterSPAKE2Responder.n, xBytes, yBytes, Data(try domain.encodePoint(z)), Data(try domain.encodePoint(v)), padded] { transcript.appendLE(UInt64(field.count)); transcript.append(field) }
        let digest = MatterCrypto.sha256(transcript), confirmations = MatterCrypto.hkdf(Data(digest.prefix(16)), info: "ConfirmationKeys", count: 32)
        guard MatterCrypto.equal(MatterCrypto.hmac(Data(confirmations.suffix(16)), xBytes), try round2Fields.requiringData(2)) else { throw MatterError.authenticationFailed }
        let round3 = try self.request(opcode: 0x24, fields: .init(.structure([.data(1, MatterCrypto.hmac(Data(confirmations.prefix(16)), yBytes))])), responseOpcode: 0x40)
        guard round3.payload == Data(repeating: 0, count: 8) else { throw MatterError.authenticationFailed }
        keys = .init(secret: Data(digest.suffix(16)))
    }
    func establishCASE(rootKey: P256.Signing.PrivateKey, root: Data, nodeNOC: Data, fabricID: UInt64, nodeID: UInt64, controllerNodeID: UInt64, ipk: Data) throws {
        let controllerKey = P256.Signing.PrivateKey()
        let controllerNOC = try testCertificate(publicKey: controllerKey.publicKey.x963Representation, issuerKey: rootKey, root: root, nodeID: controllerNodeID, fabricID: fabricID)
        let ephemeral = P256.KeyAgreement.PrivateKey(), random = try MatterCrypto.random(32)
        var fabricSalt = Data(); fabricSalt.appendLE(fabricID.bigEndian)
        let compressed = MatterCrypto.hkdf(Data(rootKey.publicKey.x963Representation.dropFirst()), salt: fabricSalt, info: "CompressedFabric", count: 8)
        let opIPK = MatterCrypto.hkdf(ipk, salt: compressed, info: "GroupKey v1.0", count: 16)
        var destination = random + rootKey.publicKey.x963Representation; destination.appendLE(fabricID); destination.appendLE(nodeID)
        clientSessionID = 200
        let sigma1 = MatterTLVElement(.structure([.data(1, random), .uint(2, UInt64(clientSessionID)), .data(3, MatterCrypto.hmac(opIPK, destination)), .data(4, ephemeral.publicKey.x963Representation)]))
        let sigma2 = try request(opcode: 0x30, fields: sigma1, responseOpcode: 0x31, newExchange: true)
        let parsed = try MatterTLV.decode(sigma2.payload), responderPublicKey = try parsed.requiringData(3)
        serverSessionID = UInt16(try parsed.requiringUInt(2))
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: responderPublicKey)).withUnsafeBytes { Data($0) }
        let sigma2Key = try MatterCrypto.hkdf(shared, salt: opIPK + parsed.requiringData(1) + responderPublicKey + MatterCrypto.sha256(MatterTLV.encode(sigma1)), info: "Sigma2", count: 16)
        let decrypted = try MatterTLV.decode(MatterCrypto.open(parsed.requiringData(4), key: sigma2Key, nonce: Data("NCASE_Sigma2N".utf8)))
        #expect(decrypted[1]?.data == nodeNOC)
        let serverPublicKey = try MatterOperationalCertificate(nodeNOC).publicKey
        let signatureData = MatterTLV.encode(.init(.structure([.data(1, nodeNOC), .data(3, responderPublicKey), .data(4, ephemeral.publicKey.x963Representation)])))
        #expect(try P256.Signing.PublicKey(x963Representation: serverPublicKey).isValidSignature(P256.Signing.ECDSASignature(rawRepresentation: decrypted.requiringData(3)), for: signatureData))
        let transcript = MatterTLV.encode(sigma1) + sigma2.payload
        let sigma3Key = MatterCrypto.hkdf(shared, salt: opIPK + MatterCrypto.sha256(transcript), info: "Sigma3", count: 16)
        let tbs = MatterTLV.encode(.init(.structure([.data(1, controllerNOC), .data(3, ephemeral.publicKey.x963Representation), .data(4, responderPublicKey)])))
        let tbe = try MatterTLV.encode(.init(.structure([.data(1, controllerNOC), .data(3, controllerKey.signature(for: tbs).rawRepresentation)])))
        let sigma3 = try MatterTLVElement(.structure([.data(1, MatterCrypto.seal(tbe, key: sigma3Key, nonce: Data("NCASE_Sigma3N".utf8)))]))
        let status = try request(opcode: 0x32, fields: sigma3, responseOpcode: 0x40)
        #expect(status.payload == Data(repeating: 0, count: 8))
        keys = .init(secret: shared, salt: opIPK + MatterCrypto.sha256(transcript + MatterTLV.encode(sigma3)))
        localNodeID = controllerNodeID; remoteNodeID = nodeID
    }
}

private func testCertificate(publicKey: Data, issuerKey: P256.Signing.PrivateKey, root: Data? = nil, nodeID: UInt64? = nil, fabricID: UInt64? = nil) throws -> Data {
    let issuerDN = MatterTLVValue.list([.uint(20, 1)])
    let subjectDN = nodeID.map { MatterTLVValue.list([.uint(17, $0), .uint(21, fabricID!)]) } ?? issuerDN
    let subjectKeyID = Data(Insecure.SHA1.hash(data: publicKey))
    let authorityKeyID = Data(Insecure.SHA1.hash(data: issuerKey.publicKey.x963Representation))
    var extensions: [MatterTLVElement] = [.field(1, .structure([.bool(1, root == nil)])), .uint(2, root == nil ? 0x60 : 1)]
    if root != nil { extensions.append(.field(3, .array([.init(.unsigned(1)), .init(.unsigned(2))]))) }
    extensions += [.data(4, subjectKeyID), .data(5, authorityKeyID)]
    var fields: [MatterTLVElement] = [.data(1, Data([1])), .uint(2, 1), .field(3, issuerDN), .uint(4, 1), .uint(5, 0), .field(6, subjectDN), .uint(7, 1), .uint(8, 1), .data(9, publicKey), .field(10, .list(extensions)), .data(11, Data(repeating: 0, count: 64))]
    let unsigned = try MatterOperationalCertificate(MatterTLV.encode(.init(.structure(fields))))
    fields[fields.count - 1] = try .data(11, issuerKey.signature(for: unsigned.tbs()).rawRepresentation)
    return MatterTLV.encode(.init(.structure(fields)))
}

private func expectIPv6CommissioningRejected(port: UInt16) throws {
    let socketFD = socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP)
    guard socketFD >= 0 else { throw MatterError.network("IPv6 rejection test socket creation failed") }
    defer { close(socketFD) }
    var address = sockaddr_in6()
    address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
    address.sin6_family = sa_family_t(AF_INET6)
    address.sin6_port = port.bigEndian
    address.sin6_addr = in6addr_loopback
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
        }
    }
    guard connected == 0 else { throw MatterError.network("IPv6 rejection test socket connect failed") }
    var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
    guard setsockopt(socketFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
        throw MatterError.network("IPv6 rejection test socket timeout setup failed")
    }
    let payload = MatterTLV.encode(.init(.structure([.data(1, Data(repeating: 7, count: 32)), .uint(2, 101), .uint(3, 0), .bool(4, false)])))
    let packet = MatterMessageHeader(counter: 1).encoded + MatterExchangeMessage(initiator: true, opcode: 0x20, exchangeID: 1, payload: payload).encoded
    let sent = packet.withUnsafeBytes { Darwin.send(socketFD, $0.baseAddress, packet.count, 0) }
    guard sent == packet.count else { throw MatterError.network("IPv6 rejection test socket send failed") }
    var response = [UInt8](repeating: 0, count: 2048)
    let received = recv(socketFD, &response, response.count, 0)
    let receiveError = errno
    #expect(received < 0, "The IPv4-only listener must not answer a valid IPv6 commissioning request.")
    if received < 0 { #expect([EAGAIN, EWOULDBLOCK, ECONNREFUSED].contains(receiveError)) }
}

@Suite(.serialized)
struct MatterRuntimeTests {
    @Test(.timeLimit(.minutes(1))) func fullCommissioningAndControlOverUDP() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = MatterDeviceConfiguration(name: "UDP Test Light", port: UInt16.random(in: 30000...45000), discriminator: 3840, passcode: 20202021)
        let storage = MatterFileStorage(directory: directory)
        let node = try MatterDeviceNode(configuration: configuration, storage: storage)
        try await node.start()
        do {
            try expectIPv6CommissioningRejected(port: configuration.port)
            let peer = try TestCommissioner(port: configuration.port)
            try peer.pase(passcode: configuration.passcode)
            let armed = try peer.invoke(cluster: 0x30, command: 0, fields: [.uint(0, 60), .uint(1, 0)])
            #expect(armed[1]?.children.first?[0]?[1]?[0]?.uint == 0)
            let csrResponse = try peer.invoke(cluster: 0x3e, command: 4, fields: [.data(0, Data(repeating: 9, count: 32)), .bool(1, false)])
            let elements = try #require(csrResponse[1]?.children.first?[0]?[1]?[0]?.data)
            let csr = try MatterTLV.decode(elements).requiringData(1)
            let marker = Data([0x03,0x42,0,4]); let range = try #require(csr.range(of: marker))
            let start = csr.distance(from: csr.startIndex, to: range.lowerBound) + 3
            let devicePublicKey = csr.subdata(in: start..<(start + 65))
            let rootKey = P256.Signing.PrivateKey(), root = try testCertificate(publicKey: rootKey.publicKey.x963Representation, issuerKey: rootKey)
            let noc = try testCertificate(publicKey: devicePublicKey, issuerKey: rootKey, root: root, nodeID: 1, fabricID: 1)
            _ = try peer.invoke(cluster: 0x3e, command: 11, fields: [.data(0, root)])
            let ipk = Data(repeating: 0x51, count: 16)
            let added = try peer.invoke(cluster: 0x3e, command: 6, fields: [.data(0, noc), .data(1, Data()), .data(2, ipk), .uint(3, 1234), .uint(4, 0xfff1)])
            #expect(added[1]?.children.first?[0]?[1]?[0]?.uint == 0)
            #expect(!(await node.currentSnapshot()).deviceState.isCommissioned)
            try peer.establishCASE(rootKey: rootKey, root: root, nodeNOC: noc, fabricID: 1, nodeID: 1, controllerNodeID: 1234, ipk: ipk)
            _ = try peer.invoke(cluster: 0x30, command: 4, fields: [])
            #expect((await node.currentSnapshot()).deviceState.isCommissioned)
            var all = try peer.request(opcode: 2, fields: .init(.structure([.field(0, .array([.init(.list([]))])), .bool(3, true), .uint(255, 13)])), responseOpcode: 5, protocolID: 1, secure: true, newExchange: true)
            var reportCount = 0
            while true {
                let chunk = try MatterTLV.decode(all.payload)
                reportCount += chunk[1]?.children.count ?? 0
                if chunk[3]?.bool != true { break }
                all = try peer.request(opcode: 1, fields: .init(.structure([.uint(0, 0), .uint(255, 13)])), responseOpcode: 5, protocolID: 1, secure: true)
            }
            #expect(reportCount > 100)
            _ = try peer.invoke(cluster: 6, command: 1, fields: [], endpoint: 1)
            #expect((await node.currentSnapshot()).deviceState.isOn)
            let read = try peer.request(opcode: 2, fields: .init(.structure([.field(0, .array([.init(.list([.uint(2, 1), .uint(3, 6), .uint(4, 0)]))])), .bool(3, true), .uint(255, 13)])), responseOpcode: 5, protocolID: 1, secure: true, newExchange: true)
            #expect(try MatterTLV.decode(read.payload)[1]?.children.first?[1]?[2]?.bool == true)
            let subscribe = try peer.request(opcode: 3, fields: .init(.structure([.bool(0, false), .uint(1, 0), .uint(2, 1), .field(3, .array([.init(.list([.uint(2, 1), .uint(3, 6), .uint(4, 0)]))])), .bool(7, true), .uint(255, 13)])), responseOpcode: 5, protocolID: 1, secure: true, newExchange: true)
            let subscriptionID = try MatterTLV.decode(subscribe.payload).requiringUInt(0)
            let subscribed = try peer.request(opcode: 1, fields: .init(.structure([.uint(0, 0), .uint(255, 13)])), responseOpcode: 4, protocolID: 1, secure: true)
            #expect(try MatterTLV.decode(subscribed.payload)[0]?.uint == subscriptionID)
            #expect(try MatterTLV.decode(subscribed.payload)[2]?.uint == 1)
            try await node.setPower(false)
            let report = try peer.receiveExpected(opcode: 5, protocolID: 1)
            #expect(try MatterTLV.decode(report.payload)[1]?.children.first?[1]?[2]?.bool == false)
            try await node.setPower(true)
            await node.stop()
            let restored = try MatterDeviceNode(configuration: configuration, storage: storage)
            try await restored.start()
            #expect((await restored.currentSnapshot()).deviceState.isCommissioned)
            #expect((await restored.currentSnapshot()).deviceState.isOn)
            await restored.stop()
        } catch { await node.stop(); throw error }
    }

    @Test func uncommittedCredentialsRollBackOnStop() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let node = try MatterDeviceNode(configuration: .init(name: "Fail-safe Test", port: .random(in: 46000...55000)), storage: MatterFileStorage(directory: directory))
        try await node.start()
        let peer = try TestCommissioner(port: node.configuration.port)
        do {
            try peer.pase(passcode: node.configuration.passcode)
            _ = try peer.invoke(cluster: 0x30, command: 0, fields: [.uint(0, 60)])
            await node.stop()
            #expect((await node.currentSnapshot()).fabrics.isEmpty)
        } catch { await node.stop(); throw error }
    }
}


@Test(.enabled(if: ProcessInfo.processInfo.environment["MATTER_INTEROP_DIRECTORY"] != nil), .timeLimit(.minutes(3)))
func independentControllerServer() async throws {
    let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MATTER_INTEROP_DIRECTORY"]))
    let config = MatterDeviceConfiguration(name: "Swift Interoperability Light", port: 55540, discriminator: 3840, passcode: 20202021)
    let node = try MatterDeviceNode(configuration: config, storage: MatterFileStorage(directory: root.appendingPathComponent("device-state")))
    try await node.start()
    do {
        let info = try JSONSerialization.data(withJSONObject: ["port": Int(config.port), "passcode": Int(config.passcode), "discriminator": Int(config.discriminator), "qrCode": config.setupPayload().qrCode])
        try info.write(to: root.appendingPathComponent("ready.json"), options: .atomic)
        for _ in 0..<120 {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("done").path) { break }
            try await Task.sleep(for: .seconds(1))
        }
        let snapshot = await node.currentSnapshot()
        try JSONEncoder().encode(snapshot.deviceState).write(to: root.appendingPathComponent("state.json"))
        try snapshot.recentEvents.joined(separator: "\n").write(to: root.appendingPathComponent("events.log"), atomically: true, encoding: .utf8)
        await node.stop()
    } catch { await node.stop(); throw error }
}
