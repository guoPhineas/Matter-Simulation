//
//  MatterCredentials.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import CryptoKit

public struct MatterAttestationIdentity: Codable, Sendable {
    public let deviceCertificate: Data
    public let intermediateCertificate: Data
    public let certificationDeclaration: Data
    public let privateKey: Data
    public init(deviceCertificate: Data, intermediateCertificate: Data, certificationDeclaration: Data, privateKey: Data) {
        self.deviceCertificate = deviceCertificate; self.intermediateCertificate = intermediateCertificate
        self.certificationDeclaration = certificationDeclaration; self.privateKey = privateKey
    }
    public static func development() throws -> Self {
        func resource(_ name: String) throws -> Data {
            guard let url = Bundle.module.url(forResource: name, withExtension: "der") else { throw MatterError.storage("Missing development credential \(name)") }
            return try Data(contentsOf: url)
        }
        let key = try P256.Signing.PrivateKey(derRepresentation: resource("development-key"))
        return try .init(deviceCertificate: resource("development-dac"), intermediateCertificate: resource("development-pai"), certificationDeclaration: resource("development-cd"), privateKey: key.rawRepresentation)
    }
    func signature(_ message: Data) throws -> Data { try P256.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: message).rawRepresentation }
}

public struct MatterFabric: Codable, Identifiable, Sendable, Equatable {
    public var id: UInt8 { index }
    public let index: UInt8
    public let nodeID: UInt64
    public let fabricID: UInt64
    public let rootCertificate: Data
    public let operationalCertificate: Data
    public let intermediateCertificate: Data
    public let operationalKey: Data
    public var identityProtectionKey: Data
    public let administratorNodeID: UInt64
    public let administratorVendorID: UInt16
    public var label: String
    public var compressedID: Data {
        guard let root = try? MatterOperationalCertificate(rootCertificate) else { return Data() }
        var salt = Data(); salt.append(contentsOf: withUnsafeBytes(of: fabricID.bigEndian, Array.init))
        return MatterCrypto.hkdf(Data(root.publicKey.dropFirst()), salt: salt, info: "CompressedFabric", count: 8)
    }
    var operationalIPK: Data { MatterCrypto.hkdf(identityProtectionKey, salt: compressedID, info: "GroupKey v1.0", count: 16) }
}

enum MatterDER {
    static func value(_ tag: UInt8, _ content: Data) -> Data {
        var result = Data([tag])
        if content.count < 128 { result.append(UInt8(content.count)) }
        else { let bytes = content.count <= 255 ? [UInt8(content.count)] : [UInt8(content.count >> 8), UInt8(content.count & 255)]; result.append(0x80 | UInt8(bytes.count)); result.append(contentsOf: bytes) }
        result.append(content); return result
    }
    static func sequence(_ values: [Data]) -> Data { value(0x30, values.reduce(Data(), +)) }
    static func integer(_ bytes: Data) -> Data {
        var v = Data(bytes.drop(while: { $0 == 0 })); if v.isEmpty { v = Data([0]) }; if v.first! & 0x80 != 0 { v.insert(0, at: 0) }; return value(2, v)
    }
    static func oid(_ string: String) -> Data {
        let numbers = string.split(separator: ".").compactMap { UInt64($0) }
        var bytes = Data()
        for number in [numbers[0] * 40 + numbers[1]] + Array(numbers.dropFirst(2)) {
            var n = number; var digits = [UInt8(n & 127)]; n >>= 7
            while n > 0 { digits.insert(UInt8(n & 127) | 128, at: 0); n >>= 7 }; bytes.append(contentsOf: digits)
        }; return value(6, bytes)
    }
    static let signatureAlgorithm = sequence([oid("1.2.840.10045.4.3.2")])
    static func publicKey(_ key: Data) -> Data {
        sequence([sequence([oid("1.2.840.10045.2.1"), oid("1.2.840.10045.3.1.7")]), value(3, Data([0]) + key)])
    }
    static func csr(key: P256.Signing.PrivateKey) throws -> Data {
        let subject = sequence([value(0x31, sequence([oid("2.5.4.3"), value(12, Data("MatterCSR".utf8))]))])
        let info = sequence([integer(Data([0])), subject, publicKey(key.publicKey.x963Representation), value(0xa0, Data())])
        return sequence([info, signatureAlgorithm, value(3, Data([0]) + (try key.signature(for: info).derRepresentation))])
    }
}

struct MatterOperationalCertificate {
    let tlv: MatterTLVElement
    let publicKey: Data
    let nodeID: UInt64?
    let fabricID: UInt64?
    let signature: Data
    init(_ data: Data) throws {
        tlv = try MatterTLV.decode(data); publicKey = try tlv.requiringData(9); signature = try tlv.requiringData(11)
        guard publicKey.count == 65, signature.count == 64, tlv[2]?.uint == 1, tlv[7]?.uint == 1, tlv[8]?.uint == 1,
              let serial = tlv[1]?.data, !serial.isEmpty, serial.count <= 20 else { throw MatterError.malformed("Operational certificate key, algorithm, or signature") }
        guard Set(tlv.children.compactMap { field -> UInt8? in if case .context(let tag) = field.tag { tag } else { nil } }).count == tlv.children.count else { throw MatterError.malformed("Duplicate certificate fields") }
        nodeID = tlv[6]?[17]?.uint; fabricID = tlv[6]?[21]?.uint
    }
    var isCA: Bool { tlv[10]?[1]?[1]?.bool == true }
    var subjectKeyID: Data? { tlv[10]?[4]?.data }
    var authorityKeyID: Data? { tlv[10]?[5]?.data }
    func verify(issuer: Self) throws {
        guard issuer.isCA, (issuer.tlv[10]?[2]?.uint ?? 0) & 0x20 != 0, authorityKeyID?.count == 20, subjectKeyID?.count == 20,
              authorityKeyID == issuer.subjectKeyID, tlv[3]?.children == issuer.tlv[6]?.children else { throw MatterError.authenticationFailed }
        let key = try P256.Signing.PublicKey(x963Representation: issuer.publicKey)
        guard try key.isValidSignature(P256.Signing.ECDSASignature(rawRepresentation: signature), for: tbs()) else { throw MatterError.authenticationFailed }
    }
    func tbs() throws -> Data {
        let fields = try [MatterDER.value(0xa0, MatterDER.integer(Data([2]))), MatterDER.integer(tlv.requiringData(1)), MatterDER.signatureAlgorithm,
                          distinguishedName(tlv.requiring(3)), MatterDER.sequence([time(tlv.requiringUInt(4)), time(tlv.requiringUInt(5), isEnd: true)]),
                          distinguishedName(tlv.requiring(6)), MatterDER.publicKey(publicKey), extensions()]
        return MatterDER.sequence(fields)
    }
    private func distinguishedName(_ dn: MatterTLVElement) throws -> Data {
        let conventional = [1:"2.5.4.3",2:"2.5.4.4",3:"2.5.4.5",4:"2.5.4.6",5:"2.5.4.7",6:"2.5.4.8",7:"2.5.4.10",8:"2.5.4.11",9:"2.5.4.12",10:"2.5.4.41",11:"2.5.4.42",12:"2.5.4.43",13:"2.5.4.44",14:"2.5.4.46",15:"2.5.4.65",16:"0.9.2342.19200300.100.1.25"]
        return MatterDER.sequence(try dn.children.map { field in
            guard case .context(let raw) = field.tag else { throw MatterError.malformed("Certificate DN tag") }
            let tag = Int(raw & 127); let oid: String; let text: String; let stringTag: UInt8
            if (17...22).contains(tag) {
                oid = "1.3.6.1.4.1.37244.1.\(tag - 16)"; text = String(format: tag == 22 ? "%08llX" : "%016llX", field.uint ?? 0); stringTag = 12
            } else {
                guard let known = conventional[tag], let value = field.string else { throw MatterError.unsupported("Certificate DN attribute") }
                oid = known; text = value; stringTag = tag == 16 ? 22 : raw & 128 != 0 ? 19 : 12
            }
            return MatterDER.value(0x31, MatterDER.sequence([MatterDER.oid(oid), MatterDER.value(stringTag, Data(text.utf8))]))
        })
    }
    private func time(_ seconds: UInt64, isEnd: Bool = false) -> Data {
        let date = seconds == 0 && isEnd ? Date(timeIntervalSince1970: 253402300799) : Date(timeIntervalSince1970: 946684800 + Double(seconds))
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let year = Calendar(identifier: .gregorian).component(.year, from: date)
        formatter.dateFormat = year >= 2050 ? "yyyyMMddHHmmss'Z'" : "yyMMddHHmmss'Z'"
        return MatterDER.value(year >= 2050 ? 24 : 23, Data(formatter.string(from: date).utf8))
    }
    private func extensions() throws -> Data {
        let values: [Data] = try (tlv[10]?.children ?? []).map { field in
            guard case .context(let tag) = field.tag else { throw MatterError.malformed("Certificate extension tag") }
            let oid: String; let body: Data; var critical = false
            switch tag {
            case 1:
                oid = "2.5.29.19"; critical = true
                var fields: [Data] = []; if field[1]?.bool == true { fields.append(MatterDER.value(1, Data([255]))) }
                if let path = field[2]?.uint { fields.append(MatterDER.integer(Data([UInt8(path)]))) }; body = MatterDER.sequence(fields)
            case 2:
                oid = "2.5.29.15"; critical = true
                let bits = UInt16(field.uint ?? 0); var bytes = [UInt8](repeating: 0, count: bits > 255 ? 2 : 1)
                for i in 0..<9 where bits & (1 << i) != 0 { bytes[i / 8] |= 0x80 >> (i % 8) }
                let unused = bytes.last == 0 ? 0 : bytes.last!.trailingZeroBitCount
                body = MatterDER.value(3, Data([UInt8(unused)]) + Data(bytes))
            case 3:
                oid = "2.5.29.37"; critical = true
                body = MatterDER.sequence(field.children.map { MatterDER.oid("1.3.6.1.5.5.7.3.\($0.uint ?? 0)") })
            case 4: oid = "2.5.29.14"; body = MatterDER.value(4, field.data ?? Data())
            case 5: oid = "2.5.29.35"; body = MatterDER.sequence([MatterDER.value(0x80, field.data ?? Data())])
            case 6: return field.data ?? Data()
            default: throw MatterError.unsupported("Certificate extension")
            }
            return MatterDER.sequence([MatterDER.oid(oid)] + (critical ? [MatterDER.value(1, Data([255]))] : []) + [MatterDER.value(4, body)])
        }
        return MatterDER.value(0xa3, MatterDER.sequence(values))
    }
}
