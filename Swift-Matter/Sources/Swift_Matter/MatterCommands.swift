//
//  MatterCommands.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import CryptoKit

extension MatterDeviceNode {
    func invoke(endpoint: UInt64, cluster: UInt64, command: UInt64, fields: MatterTLVElement, session: MatterSecureSession, timed: Bool) async throws -> MatterCommandResult {
        guard let ep = UInt16(exactly: endpoint), let cl = UInt32(exactly: cluster), clusters(endpoint: ep).contains(cl) else { return .status(0x7f) }
        guard acceptedCommands(cluster: cl).contains(command) else { return .status(0x81) }
        guard allowed(session, endpoint: ep, cluster: cl, privilege: [UInt32(0x3e),0x3c,0x3f].contains(cl) ? 5 : 3) else { return .status(0x7e) }
        switch cl {
        case 0x30: return try await commissioningCommand(command, fields: fields, session: session)
        case 0x3e: return try await credentialsCommand(command, fields: fields, session: session)
        case 0x3c:
            guard session.fabricIndex != nil else { return .status(0x7e) }
            if command == 2 {
                commissioningDeadline = nil; enhancedWindow = nil; pase.removeAll(); await advertise(); return .status(0)
            }
            guard let seconds = fields[0]?.uint, (180...900).contains(seconds), commissioningDeadline == nil else { return .status(0x87) }
            if command == 0 {
                let verifier = try fields.requiringData(1), salt = try fields.requiringData(4)
                guard verifier.count == 97, let discriminator = fields[2]?.uint, discriminator < 4096,
                      let iterations = fields[3]?.uint, (1000...100000).contains(iterations), (16...32).contains(salt.count) else { return .status(0x87) }
                _ = try P256.Signing.PublicKey(x963Representation: verifier.suffix(65))
                enhancedWindow = .init(verifier: verifier, salt: salt, iterations: UInt32(iterations), discriminator: UInt16(discriminator))
            } else { enhancedWindow = nil }
            commissioningDeadline = Date().addingTimeInterval(Double(seconds)); await advertise(); return .status(0)
        case 3:
            if command == 0 { identifyUntil = Date().addingTimeInterval(Double(fields[0]?.uint ?? 0)) }
            else { identifyUntil = Date().addingTimeInterval(5) }
            log("Identify requested"); emit(); return .status(0)
        case 6:
            onUntil = nil
            switch command {
            case 0,0x40: persistent.state.isOn = false
            case 1,0x41: persistent.state.isOn = true
            case 0x42:
                guard let control = fields[0]?.uint, let onTime = fields[1]?.uint, let offWait = fields[2]?.uint, onTime <= 65535, offWait <= 65535 else { return .status(0x87) }
                if control & 1 != 0 && !persistent.state.isOn { return .status(0) }
                if !persistent.state.isOn, offWaitUntil.map({ $0 > Date() }) == true { return .status(0) }
                persistent.state.isOn = true
                if onTime < 65535 { onUntil = Date().addingTimeInterval(Double(onTime) / 10) }
                offWaitUntil = Date().addingTimeInterval(Double(onTime + offWait) / 10)
            case 2: persistent.state.isOn.toggle()
            default: return .status(0x81)
            }; try await changed("Power changed by controller"); return .status(0)
        case 0x101:
            guard timed else { return .status(0xc6) }
            persistent.state.isLocked = command == 0; try await changed("Lock changed by controller"); return .status(0)
        case 0x201:
            guard let amount = fields[1]?.int, (-127...127).contains(amount) else { return .status(0x87) }
            persistent.state.heatingSetpoint = min(30, max(7, persistent.state.heatingSetpoint + Double(amount) / 10))
            try await changed("Thermostat setpoint changed"); return .status(0)
        case 4:
            let group = fields[0]?.uint ?? 0
            switch command {
            case 0,2,3: return .response(command, [.uint(0, 0x89), .uint(1, group)] + (command == 2 ? [.text(2, "")] : []))
            case 1: return .response(1, [.uint(0, 0), .field(1, .array([]))])
            default: return .status(0)
            }
        case 0x33: return .status(0)
        case 0x3f:
            guard let fabric = session.fabricIndex else { return .status(0x7e) }
            if command == 4 { return .response(5, [.field(0, .array(persistent.groupKeys.filter { $0.fabricIndex == fabric }.map { .init(.unsigned(UInt64($0.id))) }))]) }
            if command == 0 {
                let set = try fields.requiring(0)
                guard let id = set[0]?.uint.flatMap(UInt16.init(exactly:)), let policy = set[1]?.uint, policy <= 1 else { return .status(0x87) }
                var keys: [Data?] = [], times: [UInt64?] = []
                for i: UInt8 in [2,4,6] {
                    let key = set[i]?.data, time = set[i + 1]?.uint
                    guard (key == nil && time == nil) || (key?.count == 16 && time != nil) else { return .status(0x87) }
                    keys.append(key); times.append(time)
                }
                guard keys[0] != nil, persistent.groupKeys.filter({ $0.fabricIndex == fabric && $0.id != id }).count < 4 else { return .status(0x89) }
                persistent.groupKeys.removeAll { $0.fabricIndex == fabric && $0.id == id }
                persistent.groupKeys.append(.init(fabricIndex: fabric, id: id, policy: UInt8(policy), keys: keys, startTimes: times))
                if id == 0, let position = persistent.fabrics.firstIndex(where: { $0.index == fabric }), let key = keys[0] { persistent.fabrics[position].identityProtectionKey = key }
                try await changed("Group key set updated"); return .status(0)
            }
            guard let id = fields[0]?.uint.flatMap(UInt16.init(exactly:)), let set = persistent.groupKeys.first(where: { $0.fabricIndex == fabric && $0.id == id }) else { return .status(0x8b) }
            if command == 1 {
                var values: [MatterTLVElement] = [.uint(0, UInt64(set.id)), .uint(1, UInt64(set.policy))]
                for (index, tag) in [UInt8(2),4,6].enumerated() {
                    values.append(.field(tag, .null)); values.append(set.startTimes[index].map { .uint(tag + 1, $0) } ?? .field(tag + 1, .null))
                }
                return .response(2, [.field(0, .structure(values))])
            }
            guard id != 0 else { return .status(0x80) }
            persistent.groupKeys.removeAll { $0.fabricIndex == fabric && $0.id == id }; try await changed("Group key set removed"); return .status(0)
        default: return .status(0x81)
        }
    }
    func commissioningCommand(_ command: UInt64, fields: MatterTLVElement, session: MatterSecureSession) async throws -> MatterCommandResult {
        func response(_ code: UInt64) -> MatterCommandResult { .response(command + 1, [.uint(0, code), .text(1, "")]) }
        switch command {
        case 0:
            guard let seconds = fields[0]?.uint, seconds <= 900 else { return response(1) }
            if let failSafeSession, failSafeSession != session.localID { return response(4) }
            breadcrumb = fields[1]?.uint ?? 0
            if seconds == 0 {
                if let backup = failSafeBackup { persistent = backup }
                failSafeDeadline = nil; failSafeBackup = nil; failSafeSession = nil; pendingRoot = nil; pendingOperationalKey = nil
                await advertise(); return response(0)
            }
            if failSafeBackup == nil { failSafeBackup = persistent }
            failSafeSession = session.localID; failSafeDeadline = Date().addingTimeInterval(Double(seconds))
            return response(0)
        case 2:
            guard failSafeDeadline.map({ $0 > Date() }) == true, failSafeSession == session.localID else { return response(3) }
            guard (fields[0]?.uint ?? 3) <= 2, fields[1]?.string?.utf8.count == 2 else { return response(2) }
            breadcrumb = fields[2]?.uint ?? 0; return response(0)
        case 4:
            guard let fabric = session.fabricIndex, persistent.fabrics.contains(where: { $0.index == fabric }),
                  failSafeDeadline.map({ $0 > Date() }) == true else { return response(3) }
            let backup = failSafeBackup
            failSafeDeadline = nil; failSafeBackup = nil; failSafeSession = nil; pendingRoot = nil; pendingOperationalKey = nil; breadcrumb = 0
            do { try await persist() }
            catch { failSafeBackup = backup; throw error }
            commissioningDeadline = nil; enhancedWindow = nil; await advertise(); log("Matter commissioning completed"); emit(); return response(0)
        default: return .status(0x81)
        }
    }
    func credentialsCommand(_ command: UInt64, fields: MatterTLVElement, session: MatterSecureSession) async throws -> MatterCommandResult {
        func nocResponse(_ status: UInt64, index: UInt8? = nil) -> MatterCommandResult {
            .response(8, [.uint(0, status), index.map { .uint(1, UInt64($0)) } ?? .field(1, .null), .text(2, "")])
        }
        switch command {
        case 0:
            let nonce = try fields.requiringData(0); guard nonce.count == 32 else { return .status(0x87) }
            let elements = MatterTLV.encode(.init(.structure([.data(1, identity.certificationDeclaration), .data(2, nonce), .uint(3, 0)])))
            return try .response(1, [.data(0, elements), .data(1, identity.signature(elements + session.keys.attestationChallenge))])
        case 2:
            guard let type = fields[0]?.uint, type == 1 || type == 2 else { return .status(0x87) }
            return .response(3, [.data(0, type == 1 ? identity.deviceCertificate : identity.intermediateCertificate)])
        case 4:
            guard failSafeDeadline.map({ $0 > Date() }) == true, failSafeSession == session.localID, fields[1]?.bool != true else { return .status(0xca) }
            let nonce = try fields.requiringData(0); guard nonce.count == 32 else { return .status(0x87) }
            let key = P256.Signing.PrivateKey(); pendingOperationalKey = key.rawRepresentation
            let elements = try MatterTLV.encode(.init(.structure([.data(1, MatterDER.csr(key: key)), .data(2, nonce)])))
            return try .response(5, [.data(0, elements), .data(1, identity.signature(elements + session.keys.attestationChallenge))])
        case 11:
            guard failSafeDeadline.map({ $0 > Date() }) == true, failSafeSession == session.localID else { return .status(0xca) }
            let data = try fields.requiringData(0), root = try MatterOperationalCertificate(data)
            try root.verify(issuer: root); pendingRoot = data; return .status(0)
        case 6:
            guard failSafeDeadline.map({ $0 > Date() }) == true, failSafeSession == session.localID,
                  let rootData = pendingRoot, let keyData = pendingOperationalKey else { return nocResponse(4) }
            guard persistent.fabrics.count < 5 else { return nocResponse(5) }
            let nocData = try fields.requiringData(0), icacData = fields[1]?.data ?? Data(), ipk = try fields.requiringData(2)
            guard ipk.count == 16, let administrator = fields[3]?.uint, administrator > 0,
                  let vendor = fields[4]?.uint.flatMap(UInt16.init(exactly:)) else { return nocResponse(3) }
            let root = try MatterOperationalCertificate(rootData), noc = try MatterOperationalCertificate(nocData)
            if !icacData.isEmpty { let icac = try MatterOperationalCertificate(icacData); try icac.verify(issuer: root); try noc.verify(issuer: icac) }
            else { try noc.verify(issuer: root) }
            let key = try P256.Signing.PrivateKey(rawRepresentation: keyData)
            guard MatterCrypto.equal(noc.publicKey, key.publicKey.x963Representation), !noc.isCA,
                  let node = noc.nodeID, node > 0, node < 0xfffffff000000000, let fabricID = noc.fabricID, fabricID > 0 else { return nocResponse(1) }
            guard !persistent.fabrics.contains(where: { $0.fabricID == fabricID && $0.rootCertificate == rootData }) else { return nocResponse(9) }
            guard let index = (UInt8(1)...5).first(where: { n in !persistent.fabrics.contains(where: { $0.index == n }) }) else { return nocResponse(5) }
            persistent.fabrics.append(.init(index: index, nodeID: node, fabricID: fabricID, rootCertificate: rootData, operationalCertificate: nocData, intermediateCertificate: icacData, operationalKey: keyData, identityProtectionKey: ipk, administratorNodeID: administrator, administratorVendorID: vendor, label: ""))
            persistent.acl.append(.init(privilege: 5, subjects: [administrator], fabricIndex: index))
            persistent.groupKeys.append(.init(fabricIndex: index, id: 0, policy: 0, keys: [ipk,nil,nil], startTimes: [0,nil,nil]))
            pendingRoot = nil; pendingOperationalKey = nil; persistent.dataVersion &+= 1
            // Operational discovery is needed for CASE before CommissioningComplete.
            await advertisement?.update(configuration: configuration, fabrics: persistent.fabrics, commissioning: true, instanceName: instanceName)
            log("Operational credentials staged; waiting for CASE and CommissioningComplete"); emit(); return nocResponse(0, index: index)
        case 9:
            guard let index = session.fabricIndex, let label = fields[0]?.string, label.utf8.count <= 32,
                  let position = persistent.fabrics.firstIndex(where: { $0.index == index }) else { return nocResponse(11) }
            guard !persistent.fabrics.contains(where: { $0.index != index && $0.label == label && !label.isEmpty }) else { return nocResponse(10) }
            persistent.fabrics[position].label = label; try await changed("Fabric label updated"); return nocResponse(0, index: index)
        case 10:
            guard let index = fields[0]?.uint.flatMap(UInt8.init(exactly:)), session.fabricIndex != nil,
                  persistent.fabrics.contains(where: { $0.index == index }) else { return nocResponse(11) }
            persistent.fabrics.removeAll { $0.index == index }; persistent.acl.removeAll { $0.fabricIndex == index }
            persistent.groupKeys.removeAll { $0.fabricIndex == index }
            try await changed("Fabric removed"); await advertise()
            // Retain the invoking session briefly so the response can be delivered.
            for (id, value) in sessions where value.fabricIndex == index && id != session.localID { sessions.removeValue(forKey: id) }
            return nocResponse(0, index: index)
        default: return .status(0x81)
        }
    }
}
