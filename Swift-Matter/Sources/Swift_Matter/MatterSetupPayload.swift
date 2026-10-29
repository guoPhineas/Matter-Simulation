//
//  MatterSetupPayload.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation

public struct MatterSetupPayload: Codable, Equatable, Sendable {
    public let vendorID: UInt16
    public let productID: UInt16
    public let discriminator: UInt16
    public let passcode: UInt32
    public init(vendorID: UInt16 = 0xfff1, productID: UInt16 = 0x8000, discriminator: UInt16, passcode: UInt32) throws {
        guard discriminator < 4096 else { throw MatterError.invalidConfiguration("The discriminator must be between 0 and 4095.") }
        guard Self.isValidPasscode(passcode) else { throw MatterError.invalidConfiguration("The setup PIN is outside the Matter range or is a prohibited value.") }
        self.vendorID = vendorID; self.productID = productID; self.discriminator = discriminator; self.passcode = passcode
    }
    public static func isValidPasscode(_ n: UInt32) -> Bool {
        n >= 1 && n <= 99_999_998 && ![11_111_111, 22_222_222, 33_333_333, 44_444_444, 55_555_555, 66_666_666, 77_777_777, 88_888_888, 12_345_678, 87_654_321].contains(n)
    }
    public static func randomPasscode() -> UInt32 {
        var pin: UInt32
        repeat { pin = .random(in: 1...99_999_998) } while !isValidPasscode(pin)
        return pin
    }
    public var qrCode: String {
        var bits = [UInt8](repeating: 0, count: 11); var offset = 0
        func put(_ value: UInt64, _ count: Int) {
            for bit in 0..<count {
                if value & (UInt64(1) << bit) != 0 { bits[offset / 8] |= 1 << (offset % 8) }; offset += 1
            }
        }
        put(0, 3); put(UInt64(vendorID), 16); put(UInt64(productID), 16)
        put(0, 2); put(4, 8); put(UInt64(discriminator), 12); put(UInt64(passcode), 27); put(0, 4)
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-.")
        var result = "MT:"
        for start in stride(from: 0, to: bits.count, by: 3) {
            let count = min(3, bits.count - start)
            var number = (0..<count).reduce(UInt32(0)) { $0 | UInt32(bits[start + $1]) << ($1 * 8) }
            for _ in 0..<(count == 3 ? 5 : count == 2 ? 4 : 2) { result.append(alphabet[Int(number % 38)]); number /= 38 }
        }; return result
    }
    public var manualCode: String {
        let short = UInt32(discriminator >> 8)
        let digits = String(format: "%01u%05u%04u", short >> 2, ((short & 3) << 14) | (passcode & 0x3fff), passcode >> 14)
        return digits + String(Self.checkDigit(digits))
    }
    public static func checkDigit(_ input: String) -> Int {
        let d = [[0,1,2,3,4,5,6,7,8,9],[1,2,3,4,0,6,7,8,9,5],[2,3,4,0,1,7,8,9,5,6],[3,4,0,1,2,8,9,5,6,7],[4,0,1,2,3,9,5,6,7,8],[5,9,8,7,6,0,4,3,2,1],[6,5,9,8,7,1,0,4,3,2],[7,6,5,9,8,2,1,0,4,3],[8,7,6,5,9,3,2,1,0,4],[9,8,7,6,5,4,3,2,1,0]]
        let p = [[0,1,2,3,4,5,6,7,8,9],[1,5,7,6,2,8,3,0,9,4],[5,8,0,3,7,9,6,1,4,2],[8,9,1,6,0,4,3,5,2,7],[9,4,5,3,1,2,6,8,7,0],[4,2,8,6,5,7,3,9,0,1],[2,7,9,3,8,0,6,4,1,5],[7,0,4,6,9,1,3,2,5,8]]
        var c = 0
        for (i, digit) in input.reversed().enumerated() { guard let n = digit.wholeNumberValue else { return -1 }; c = d[c][p[(i + 1) % 8][n]] }
        return [0,4,3,2,1,5,6,7,8,9][c]
    }
}
