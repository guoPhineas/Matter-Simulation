//
//  MatterCrypto.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import CryptoKit
import Security
import MatterCryptoPrimitives
import SwiftECC
import BigInt

enum MatterCrypto {
    static func random(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { throw MatterError.authenticationFailed }
        return Data(bytes)
    }
    static func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
    static func hmac(_ key: Data, _ data: Data) -> Data { Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key))) }
    static func hkdf(_ secret: Data, salt: Data = Data(), info: String, count: Int) -> Data {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: salt, info: Data(info.utf8), outputByteCount: count)
        return key.withUnsafeBytes { Data($0) }
    }
    static func equal(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
    static func pbkdf(_ password: Data, salt: Data, rounds: UInt32, count: Int) throws -> Data {
        var result = [UInt8](repeating: 0, count: count)
        let status = password.withUnsafeBytes { p in salt.withUnsafeBytes { s in
            matter_pbkdf2(p.bindMemory(to: UInt8.self).baseAddress, password.count, s.bindMemory(to: UInt8.self).baseAddress, salt.count, rounds, &result, count)
        } }
        guard status == 0 else { throw MatterError.authenticationFailed }; return Data(result)
    }
    static func aes(_ input: [UInt8], key: [UInt8]) throws -> [UInt8] {
        guard key.count == 16, input.count == 16 else { throw MatterError.malformed("AES block size") }
        var result = [UInt8](repeating: 0, count: 16)
        guard matter_aes_block(key, input, &result) == 0 else { throw MatterError.authenticationFailed }; return result
    }
    // RFC 3610 CCM over the public system AES primitive. Matter uses a 13-byte nonce.
    static func seal(_ plaintext: Data, key: Data, nonce: Data, aad: Data = Data(), tagLength: Int = 16) throws -> Data {
        guard key.count == 16, nonce.count == 13, plaintext.count <= 65_535, aad.count < 0xff00,
              (4...16).contains(tagLength), tagLength.isMultiple(of: 2) else { throw MatterError.malformed("CCM parameters") }
        let k = Array(key), n = Array(nonce), p = Array(plaintext)
        var blocks = [UInt8((aad.isEmpty ? 0 : 0x40) | (((tagLength - 2) / 2) << 3) | 1)] + n
        blocks += [UInt8(p.count >> 8), UInt8(p.count & 255)]
        if !aad.isEmpty {
            var a = [UInt8(aad.count >> 8), UInt8(aad.count & 255)] + Array(aad)
            while !a.count.isMultiple(of: 16) { a.append(0) }; blocks += a
        }
        blocks += p; while !blocks.count.isMultiple(of: 16) { blocks.append(0) }
        var mac = [UInt8](repeating: 0, count: 16)
        for i in stride(from: 0, to: blocks.count, by: 16) { mac = try aes((0..<16).map { mac[$0] ^ blocks[i + $0] }, key: k) }
        let s0 = try aes([1] + n + [0, 0], key: k)
        var ciphertext = [UInt8](); ciphertext.reserveCapacity(p.count + tagLength)
        for i in stride(from: 0, to: p.count, by: 16) {
            let counter = i / 16 + 1; let s = try aes([1] + n + [UInt8(counter >> 8), UInt8(counter & 255)], key: k)
            for j in 0..<min(16, p.count - i) { ciphertext.append(p[i + j] ^ s[j]) }
        }
        ciphertext += (0..<tagLength).map { mac[$0] ^ s0[$0] }; return Data(ciphertext)
    }
    static func open(_ ciphertext: Data, key: Data, nonce: Data, aad: Data = Data(), tagLength: Int = 16) throws -> Data {
        guard key.count == 16, nonce.count == 13, ciphertext.count >= tagLength else { throw MatterError.authenticationFailed }
        let bytes = Array(ciphertext.dropLast(tagLength)); var plaintext = Data()
        for i in stride(from: 0, to: bytes.count, by: 16) {
            let counter = i / 16 + 1
            let s = try aes([1] + Array(nonce) + [UInt8(counter >> 8), UInt8(counter & 255)], key: Array(key))
            for j in 0..<min(16, bytes.count - i) { plaintext.append(bytes[i + j] ^ s[j]) }
        }
        let expected = try seal(plaintext, key: key, nonce: nonce, aad: aad, tagLength: tagLength)
        guard equal(expected, ciphertext) else { throw MatterError.authenticationFailed }; return plaintext
    }
}

struct MatterSessionKeys: Sendable {
    let initiatorToResponder: Data
    let responderToInitiator: Data
    let attestationChallenge: Data
    init(secret: Data, salt: Data = Data()) {
        let material = MatterCrypto.hkdf(secret, salt: salt, info: "SessionKeys", count: 48)
        initiatorToResponder = material.subdata(in: 0..<16)
        responderToInitiator = material.subdata(in: 16..<32)
        attestationChallenge = material.subdata(in: 32..<48)
    }
}

// SPAKE2+ responder; curve operations are supplied by the SwiftECC dependency.
struct MatterSPAKE2Responder {
    static let m = Data(hex: "04886E2F97ACE46E55BA9DD7242579F2993B64E16EF3DCAB95AFD497333D8FA12F5FF355163E43CE224E0B0E65FF02AC8E5C7BE09419C785E0CA547D55A12E2D20")!
    static let n = Data(hex: "04D8BBD6C639C62937B04D997F38C3770719C629D7014D49A24B4F98BAA1292B4907D60AA6BFADE45008A636337F5168C64D9BD36034808CD564490B1E656EDBE7")!
    let publicKey: Data
    let confirmation: Data
    let expectedConfirmation: Data
    let sharedSecret: Data

    init(passcode: UInt32, salt: Data, iterations: UInt32, context: Data, peerPublicKey: Data, random: Data? = nil, verifier: Data? = nil) throws {
        let domain = Domain.instance(curve: .EC256r1)
        let w0: BInt
        let l: Point
        if let verifier {
            guard verifier.count == 97 else { throw MatterError.malformed("SPAKE verifier length") }
            w0 = BInt(magnitude: Array(verifier.prefix(32)))
            guard w0 > 0, w0 < domain.order else { throw MatterError.authenticationFailed }
            l = try domain.decodePoint(Array(verifier.suffix(65)))
        } else {
            var pin = Data(); pin.appendLE(passcode)
            let ws = try MatterCrypto.pbkdf(pin, salt: salt, rounds: iterations, count: 80)
            w0 = BInt(magnitude: Array(ws.prefix(40))).mod(domain.order)
            let w1 = BInt(magnitude: Array(ws.suffix(40))).mod(domain.order)
            l = try domain.multiplyPoint(domain.g, w1)
        }
        let y: BInt
        if let random { y = BInt(magnitude: Array(random)) }
        else { y = BInt(magnitude: Array(P256.Signing.PrivateKey().rawRepresentation)) }
        guard y > 0, y < domain.order, !l.infinity else { throw MatterError.authenticationFailed }
        let m = try domain.decodePoint(Array(Self.m))
        let n = try domain.decodePoint(Array(Self.n))
        let x = try domain.decodePoint(Array(peerPublicKey))
        guard !x.infinity, domain.contains(x) else { throw MatterError.authenticationFailed }
        let local = try domain.addPoints(domain.multiplyPoint(domain.g, y), domain.multiplyPoint(n, w0))
        let base = try domain.subtractPoints(x, domain.multiplyPoint(m, w0))
        guard !base.infinity else { throw MatterError.authenticationFailed }
        let z = try domain.multiplyPoint(base, y), v = try domain.multiplyPoint(l, y)
        publicKey = Data(try domain.encodePoint(local))
        let w = w0.asMagnitudeBytes(); let paddedW = Data(repeating: 0, count: max(0, 32 - w.count)) + Data(w)
        var transcript = Data()
        for item in [context, Data(), Data(), Self.m, Data(try domain.encodePoint(n)), peerPublicKey, publicKey, Data(try domain.encodePoint(z)), Data(try domain.encodePoint(v)), paddedW] {
            transcript.appendLE(UInt64(item.count)); transcript.append(item)
        }
        let digest = MatterCrypto.sha256(transcript)
        let confirmations = MatterCrypto.hkdf(Data(digest.prefix(16)), info: "ConfirmationKeys", count: 32)
        sharedSecret = Data(digest.suffix(16))
        confirmation = MatterCrypto.hmac(Data(confirmations.suffix(16)), peerPublicKey)
        expectedConfirmation = MatterCrypto.hmac(Data(confirmations.prefix(16)), publicKey)
    }
}
