//
//  Swift_MatterTests.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import Testing
import CryptoKit
@testable import Swift_Matter

@Test func tlvWireFormatAndRoundTrip() throws {
    let element = MatterTLVElement(.structure([.uint(0, 42), .bool(1, true), .field(2, .signed(-128)), .text(3, "Matter"), .field(4, .array([.init(.unsigned(UInt64.max)), .init(.null)]))]))
    let data = MatterTLV.encode(element)
    #expect(data.prefix(8) == Data([0x15,0x24,0,42,0x29,1,0x20,2]))
    #expect(try MatterTLV.decode(data) == element)
    for n in [Int64.min,-32769,-32768,-129,-128,-1,0,127,128,32767,32768,Int64.max] {
        let value = MatterTLVElement(.signed(n)); #expect(try MatterTLV.decode(MatterTLV.encode(value)) == value)
    }
    let tags: [MatterTLVTag] = [.common(1),.common(0x12345678),.implicit(42),.implicit(0x10000),.qualified(vendor: 0xfff1, profile: 3, number: 9),.qualified(vendor: 1, profile: 2, number: 0x10000)]
    for tag in tags { let value = MatterTLVElement(tag, .bytes(Data([0,255]))); #expect(try MatterTLV.decode(MatterTLV.encode(value)) == value) }
}

@Test func malformedTLVIsRejected() throws {
    for bytes: [UInt8] in [[],[0x15],[0x18],[0x10,255],[0x13,255,255,255,255,255,255,255,255],[0x0c,1,255],[0x14,0]] {
        #expect(throws: (any Error).self) { try MatterTLV.decode(Data(bytes)) }
    }
    #expect(throws: (any Error).self) { try MatterTLV.decode(Data(repeating: 0x15, count: 40) + Data(repeating: 0x18, count: 40)) }
}

@Test func commissioningCodesMatchKnownManualCode() throws {
    let payload = try MatterSetupPayload(discriminator: 3840, passcode: 20202021)
    #expect(payload.manualCode == "34970112332")
    #expect(payload.qrCode.hasPrefix("MT:"))
    #expect(payload.qrCode.count == 22)
    #expect(throws: MatterError.self) { try MatterSetupPayload(discriminator: 4096, passcode: 20202021) }
    for pin: UInt32 in [0,11111111,12345678,87654321,99999999,100000000] { #expect(!MatterSetupPayload.isValidPasscode(pin)) }
    for _ in 0..<100 { #expect(MatterSetupPayload.isValidPasscode(MatterSetupPayload.randomPasscode())) }
}

@Test func ccmMatchesOfficialVectorsAndRejectsTampering() throws {
    #expect(ccmVectors.count >= 3)
    for vector in ccmVectors {
        let plain = Data(hex: vector.plaintext)!, key = Data(hex: vector.key)!, nonce = Data(hex: vector.nonce)!, aad = Data(hex: vector.aad)!
        let expected = Data(hex: vector.ciphertext + vector.tag)!
        let encrypted = try MatterCrypto.seal(plain, key: key, nonce: nonce, aad: aad, tagLength: vector.tagLength)
        #expect(encrypted == expected)
        #expect(try MatterCrypto.open(expected, key: key, nonce: nonce, aad: aad, tagLength: vector.tagLength) == plain)
        var modified = expected; modified[modified.count - 1] ^= 1
        #expect(throws: MatterError.authenticationFailed) { try MatterCrypto.open(modified, key: key, nonce: nonce, aad: aad, tagLength: vector.tagLength) }
    }
}

@Test func spakeMatchesIndependentRFCVector() throws {
    let responder = try MatterSPAKE2Responder(passcode: 0, salt: Data(), iterations: 1000,
        context: Data("SPAKE2+-P256-SHA256-HKDF draft-01".utf8), peerPublicKey: SPAKEVector.x,
        random: SPAKEVector.y, verifier: SPAKEVector.w0 + SPAKEVector.l)
    #expect(responder.publicKey == SPAKEVector.expectedY)
    #expect(responder.sharedSecret == SPAKEVector.secret)
    #expect(responder.confirmation == SPAKEVector.confirmation)
    #expect(responder.expectedConfirmation == SPAKEVector.expectedConfirmation)
    #expect(throws: (any Error).self) {
        try MatterSPAKE2Responder(passcode: 20202021, salt: Data(repeating: 0, count: 16), iterations: 1000, context: Data(), peerPublicKey: Data(repeating: 0, count: 65))
    }
}

@Test func messageEncodingAndAuthentication() throws {
    let header = MatterMessageHeader(sessionID: 12, counter: 0x12345678, sourceNodeID: 0x1122334455667788, destinationNodeID: 9)
    var reader = ByteReader(header.encoded)
    #expect(try MatterMessageHeader.decode(&reader) == header)
    let message = MatterExchangeMessage(initiator: true, opcode: 8, exchangeID: 321, protocolID: 1, acknowledgedCounter: 19, payload: Data([1,2,3]))
    #expect(try MatterExchangeMessage.decode(message.encoded) == message)
    let keys = MatterSessionKeys(secret: Data(repeating: 7, count: 16))
    #expect(keys.initiatorToResponder != keys.responderToInitiator)
    let encrypted = try MatterCrypto.seal(message.encoded, key: keys.initiatorToResponder, nonce: header.nonce(source: 4), aad: header.encoded)
    #expect(try MatterCrypto.open(encrypted, key: keys.initiatorToResponder, nonce: header.nonce(source: 4), aad: header.encoded) == message.encoded)
    #expect(throws: MatterError.authenticationFailed) { try MatterCrypto.open(encrypted, key: keys.initiatorToResponder, nonce: header.nonce(source: 5), aad: header.encoded) }
}

@Test func replayWindowRejectsDuplicateAndStaleCounters() {
    var session = MatterSecureSession(localID: 1, peerID: 2, keys: .init(secret: Data(repeating: 1, count: 16)), peer: "test", fabricIndex: nil, peerNodeID: 0, localNodeID: 0)
    let results = [session.accept(100), session.accept(100), session.accept(99), session.accept(68), session.accept(132), session.accept(99)]
    #expect(results == [true,false,true,false,true,false])
}

@Test func developmentIdentityAndCSR() throws {
    let identity = try MatterAttestationIdentity.development()
    #expect(!identity.deviceCertificate.isEmpty && !identity.intermediateCertificate.isEmpty && !identity.certificationDeclaration.isEmpty)
    let message = Data("attestation".utf8), key = try P256.Signing.PrivateKey(rawRepresentation: identity.privateKey)
    #expect(try key.publicKey.isValidSignature(P256.Signing.ECDSASignature(rawRepresentation: identity.signature(message)), for: message))
    let csr = try MatterDER.csr(key: key)
    #expect(csr.first == 0x30 && csr.count > 150)
}

@Test func storageIsIndependentAtomicAndPrivate() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = MatterFileStorage(directory: root), first = UUID(), second = UUID()
    try await storage.save(Data([1,2,3]), deviceID: first); try await storage.save(Data([4]), deviceID: second)
    #expect(try await storage.load(deviceID: first) == Data([1,2,3]))
    try await storage.save(Data([5]), deviceID: first)
    #expect(try await storage.load(deviceID: first) == Data([5]))
    let attrs = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(first.uuidString).appendingPathExtension("json").path)
    #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    try await storage.remove(deviceID: first)
    #expect(try await storage.load(deviceID: first) == nil)
    #expect(try await storage.load(deviceID: second) == Data([4]))
}

@Test func officialOperationalCertificatesVerify() throws {
    let root = try MatterOperationalCertificate(sTestCert_Root01_Chip)
    let intermediate = try MatterOperationalCertificate(sTestCert_ICA01_Chip)
    let node = try MatterOperationalCertificate(sTestCert_Node01_01_Chip)
    try root.verify(issuer: root)
    try intermediate.verify(issuer: root)
    try node.verify(issuer: intermediate)
    #expect(node.nodeID != nil && node.fabricID != nil)
    for (certificate, der) in [(root,sTestCert_Root01_DER),(intermediate,sTestCert_ICA01_DER),(node,sTestCert_Node01_01_DER)] {
        let signed = MatterDER.sequence([try certificate.tbs(), MatterDER.signatureAlgorithm, MatterDER.value(3, Data([0]) + (try P256.Signing.ECDSASignature(rawRepresentation: certificate.signature).derRepresentation))])
        #expect(signed == der)
    }
}
