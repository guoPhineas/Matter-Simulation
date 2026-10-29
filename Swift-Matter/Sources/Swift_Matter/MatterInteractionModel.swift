//
//  MatterInteractionModel.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import CryptoKit

extension MatterDeviceNode {
    func interaction(_ message: MatterExchangeMessage, header: MatterMessageHeader, peer: String) async throws {
        guard let session = sessions[header.sessionID] else { throw MatterError.authenticationFailed }
        let request = try MatterTLV.decode(message.payload)
        guard let revision = request[255]?.uint, revision > 0, revision <= 255 else { throw MatterError.unsupported("Interaction Model revision") }
        switch message.opcode {
        case 0x01:
            try acknowledge(message, header: header, peer: peer)
            let key = exchangeKey(peer: peer, session: header.sessionID, exchange: message.exchangeID)
            guard request[0]?.uint == 0, let transaction = transactions.removeValue(forKey: key) else { return }
            if !transaction.remaining.isEmpty {
                try sendReport(transaction.remaining, subscription: transaction.subscription, request: message, header: header, peer: peer)
            } else if let id = transaction.subscription, var subscription = subscriptions[id], !subscription.ready {
                let payload = MatterTLV.encode(.init(.structure([.uint(0, UInt64(id)), .uint(2, UInt64(subscription.maximum)), .uint(255, 11)])))
                try respond(opcode: 0x04, payload: payload, to: message, header: header, peer: peer)
                subscription.ready = true; subscriptions[id] = subscription
            }
        case 0x02:
            let paths = try parsePaths(request[0]); let reports = try attributeReports(paths: paths, session: session, fabricFiltered: request[3]?.bool ?? true)
            try sendReport(reports, subscription: nil, request: message, header: header, peer: peer)
        case 0x03:
            guard let minimum = request[1]?.uint, let maximum = request[2]?.uint, minimum <= maximum, maximum > 0, maximum <= 3600, subscriptions.count < 32 else { try imStatus(0x80, message, header, peer); return }
            if request[0]?.bool == false { subscriptions = subscriptions.filter { sessions[$0.value.session]?.peerNodeID != session.peerNodeID || sessions[$0.value.session]?.fabricIndex != session.fabricIndex } }
            let paths = try parsePaths(request[3]); let id = UInt32.random(in: 1...UInt32.max)
            subscriptions[id] = MatterSubscription(id: id, session: header.sessionID, paths: paths, minimum: Double(minimum), maximum: Double(maximum), lastReport: Date(), dataVersion: persistent.dataVersion)
            let reports = try attributeReports(paths: paths, session: session, fabricFiltered: request[7]?.bool ?? true)
            try sendReport(reports, subscription: id, request: message, header: header, peer: peer)
        case 0x06:
            let timedKey = exchangeKey(peer: peer, session: header.sessionID, exchange: message.exchangeID)
            if request[1]?.bool == true, timedRequests.removeValue(forKey: timedKey).map({ $0 > Date() }) != true { try imStatus(0xc9, message, header, peer); return }
            var results: [MatterTLVElement] = []
            for write in request[2]?.children ?? [] {
                let path = try parsePath(write.requiring(1))
                let status = try await writeAttribute(path, value: write.requiring(2).value, session: session)
                results.append(.init(.structure([.field(0, pathTLV(path).value), .field(1, .structure([.uint(0, UInt64(status))]))])))
            }
            if request[0]?.bool == true { try acknowledge(message, header: header, peer: peer) }
            else { try respond(opcode: 0x07, payload: MatterTLV.encode(.init(.structure([.field(0, .array(results)), .uint(255, 11)]))), to: message, header: header, peer: peer) }
        case 0x08:
            let timedKey = exchangeKey(peer: peer, session: header.sessionID, exchange: message.exchangeID)
            let timed = timedRequests.removeValue(forKey: timedKey).map { $0 > Date() } ?? false
            if request[1]?.bool == true, !timed { try imStatus(0xc9, message, header, peer); return }
            var results: [MatterTLVElement] = []
            guard let commands = request[2]?.children, commands.count <= 16 else { throw MatterError.malformed("Invoke request array") }
            for command in commands {
                let path = try command.requiring(0), endpoint = try path.requiringUInt(0), cluster = try path.requiringUInt(1), commandID = try path.requiringUInt(2)
                let response = try await invoke(endpoint: endpoint, cluster: cluster, command: commandID, fields: command[1] ?? .init(.structure([])), session: session, timed: timed)
                if let responseCommand = response.command {
                    results.append(.init(.structure([.field(0, .structure([.field(0, .list([.uint(0, endpoint), .uint(1, cluster), .uint(2, responseCommand)])), .field(1, response.fields.value)]))])))
                } else {
                    results.append(.init(.structure([.field(1, .structure([.field(0, path.value), .field(1, .structure([.uint(0, UInt64(response.status))]))]))])))
                }
            }
            try respond(opcode: 0x09, payload: MatterTLV.encode(.init(.structure([.bool(0, false), .field(1, .array(results)), .uint(255, 11)]))), to: message, header: header, peer: peer)
        case 0x0a:
            guard let timeout = request[0]?.uint, timeout > 0, timeout <= 65535 else { try imStatus(0x80, message, header, peer); return }
            timedRequests[exchangeKey(peer: peer, session: header.sessionID, exchange: message.exchangeID)] = Date().addingTimeInterval(Double(timeout) / 1000)
            try imStatus(0, message, header, peer)
        default: try imStatus(0x81, message, header, peer)
        }
    }
    func imStatus(_ status: UInt8, _ request: MatterExchangeMessage, _ header: MatterMessageHeader, _ peer: String) throws {
        try respond(opcode: 1, payload: MatterTLV.encode(.init(.structure([.uint(0, UInt64(status)), .uint(255, 11)]))), to: request, header: header, peer: peer)
    }
    func parsePaths(_ array: MatterTLVElement?) throws -> [MatterAttributePath] {
        guard let array else { return [] }
        guard array.children.count <= 64 else { throw MatterError.malformed("Too many attribute paths") }
        return try array.children.map(parsePath)
    }
    func parsePath(_ path: MatterTLVElement) throws -> MatterAttributePath {
        if path[5] != nil { throw MatterError.unsupported("Indexed attribute list operations") }
        let endpoint = path[2]?.uint, cluster = path[3]?.uint, attribute = path[4]?.uint
        guard endpoint.map({ $0 < 65535 }) ?? true, cluster.map({ $0 <= UInt32.max }) ?? true, attribute.map({ $0 <= UInt32.max }) ?? true else { throw MatterError.malformed("Attribute path range") }
        return MatterAttributePath(endpoint: endpoint.map(UInt16.init), cluster: cluster.map(UInt32.init), attribute: attribute.map(UInt32.init))
    }
    func pathTLV(_ path: MatterAttributePath) -> MatterTLVElement {
        var fields: [MatterTLVElement] = []
        if let endpoint = path.endpoint { fields.append(.uint(2, UInt64(endpoint))) }
        if let cluster = path.cluster { fields.append(.uint(3, UInt64(cluster))) }
        if let attribute = path.attribute { fields.append(.uint(4, UInt64(attribute))) }
        return .init(.list(fields))
    }
    func allowed(_ session: MatterSecureSession, endpoint: UInt16, cluster: UInt32, privilege: UInt8) -> Bool {
        // PASE is confined to commissioning clusters on the root endpoint while fail-safe is active.
        guard let fabric = session.fabricIndex else { return endpoint == 0 && [UInt32(0x1d),0x28,0x30,0x31,0x33,0x3c,0x3e].contains(cluster) }
        return persistent.acl.contains { entry in
            entry.fabricIndex == fabric && entry.authenticationMode == 2 && entry.privilege >= privilege &&
            (entry.subjects.isEmpty || entry.subjects.contains(session.peerNodeID)) &&
            (entry.targets.isEmpty || entry.targets.contains { target in
                (target.endpoint == nil || target.endpoint == endpoint) && (target.cluster == nil || target.cluster == cluster) &&
                (target.deviceType == nil || target.deviceType == (endpoint == 0 ? 0x16 : configuration.kind.deviceTypeID))
            })
        }
    }
    func clusters(endpoint: UInt16) -> [UInt32] {
        endpoint == 0 ? [0x1d,0x1f,0x28,0x30,0x31,0x33,0x3c,0x3e,0x3f] : endpoint == 1 ? [0x1d] + configuration.kind.applicationClusters : []
    }
    func attributeIDs(cluster: UInt32) -> [UInt32] {
        let specific: [UInt32]
        switch cluster {
        case 0x1d: specific = [0,1,2,3]
        case 0x1f: specific = [0,1,2,3,4]
        case 0x28: specific = [0,1,2,3,4,5,6,7,8,9,10,11,15,16,17,18,19,21,22]
        case 0x30: specific = [0,1,2,3,4]
        case 0x31: specific = [0,1,4,5,6,7]
        case 0x33: specific = [0,1,2,3,4,5,6,7,8]
        case 0x3c: specific = [0,1,2]
        case 0x3e: specific = [0,1,2,3,4,5]
        case 0x3f: specific = [0,1,2,3]
        case 3: specific = [0,1]
        case 4: specific = [0]
        case 6: specific = [0,0x4000,0x4001,0x4002,0x4003]
        case 0x3b: specific = [0,1]
        case 0x101: specific = [0,1,2,3,0x17,0x25,0x26]
        case 0x201: specific = [0,3,4,0x11,0x12,0x15,0x16,0x1b,0x1c,0x29]
        case 0x402: specific = [0,1,2]
        default: specific = []
        }; return specific + [0xfff8,0xfff9,0xfffa,0xfffb,0xfffc,0xfffd]
    }
    func acceptedCommands(cluster: UInt32) -> [UInt64] {
        switch cluster {
        case 3: [0,0x40]
        case 4: [0,1,2,3,4,5]
        case 6: [0,1,2,0x40,0x41,0x42]
        case 0x30: [0,2,4]
        case 0x3c: [0,1,2]
        case 0x3e: [0,2,4,6,7,9,10,11]
        case 0x101: [0,1]
        case 0x201: [0]
        case 0x33: [0]
        case 0x3f: [0,1,3,4]
        default: []
        }
    }
    func attributeReports(paths: [MatterAttributePath], session: MatterSecureSession, fabricFiltered: Bool) throws -> [MatterTLVElement] {
        var reports: [MatterTLVElement] = []; var seen: Set<MatterAttributePath> = []
        for requested in paths {
            var matched = false
            for endpoint in [UInt16(0),1] where requested.endpoint == nil || requested.endpoint == endpoint {
                for cluster in clusters(endpoint: endpoint) where requested.cluster == nil || requested.cluster == cluster {
                    for attribute in attributeIDs(cluster: cluster) where requested.attribute == nil || requested.attribute == attribute {
                        let path = MatterAttributePath(endpoint: endpoint, cluster: cluster, attribute: attribute)
                        guard seen.insert(path).inserted else { continue }; matched = true
                        guard allowed(session, endpoint: endpoint, cluster: cluster, privilege: cluster == 0x1f ? 5 : 1) else {
                            if requested.attribute != nil { reports.append(attributeStatus(path, status: 0x7e)) }; continue
                        }
                        if let value = try attributeValue(endpoint: endpoint, cluster: cluster, attribute: attribute, session: session, filtered: fabricFiltered) {
                            reports.append(.init(.structure([.field(1, .structure([.uint(0, UInt64(persistent.dataVersion)), .field(1, pathTLV(path).value), .field(2, value)]))])))
                        }
                    }
                }
            }
            if !matched, requested.endpoint != nil, requested.cluster != nil, requested.attribute != nil { reports.append(attributeStatus(requested, status: clusters(endpoint: requested.endpoint!).isEmpty ? 0x7f : 0x86)) }
        }; return reports
    }
    func attributeStatus(_ path: MatterAttributePath, status: UInt8) -> MatterTLVElement {
        .init(.structure([.field(0, .structure([.field(0, pathTLV(path).value), .field(1, .structure([.uint(0, UInt64(status))]))]))]))
    }
    func sendReport(_ reports: [MatterTLVElement], subscription: UInt32?, request: MatterExchangeMessage, header: MatterMessageHeader, peer: String, unsolicited: Bool = false) throws {
        var chunk: [MatterTLVElement] = []; var size = 0
        for report in reports {
            let next = MatterTLV.encode(report).count
            if size + next > 800 && !chunk.isEmpty { break }; chunk.append(report); size += next
        }
        let remaining = Array(reports.dropFirst(chunk.count)), more = !remaining.isEmpty
        var fields: [MatterTLVElement] = []
        if let subscription { fields.append(.uint(0, UInt64(subscription))) }
        fields.append(.field(1, .array(chunk)))
        if more { fields.append(.bool(3, true)) }
        fields += [.bool(4, subscription == nil && !more), .uint(255, 11)]
        let message = MatterExchangeMessage(initiator: unsolicited ? true : !request.initiator, opcode: 5, exchangeID: request.exchangeID, protocolID: 1, acknowledgedCounter: !unsolicited && request.needsAcknowledgement ? header.counter : nil, payload: MatterTLV.encode(.init(.structure(fields))))
        try send(message, sessionID: header.sessionID, peer: peer)
        if more || subscription != nil {
            transactions[exchangeKey(peer: peer, session: header.sessionID, exchange: request.exchangeID)] = MatterReadTransaction(remaining: remaining, subscription: subscription)
        }
    }
    func attributeValue(endpoint: UInt16, cluster: UInt32, attribute: UInt32, session: MatterSecureSession, filtered: Bool) throws -> MatterTLVValue? {
        func unsigned(_ n: UInt64) -> MatterTLVValue { .unsigned(n) }
        func array(_ values: [UInt64]) -> MatterTLVValue { .array(values.map { .init(.unsigned($0)) }) }
        if attribute == 0xfff8 {
            let responses: [UInt64]
            switch cluster { case 0x30: responses = [1,3,5]; case 0x3e: responses = [1,3,5,8]; case 4: responses = [0,1,2,3]; case 0x3f: responses = [2,5]; default: responses = [] }
            return array(responses)
        }
        if attribute == 0xfff9 { return array(acceptedCommands(cluster: cluster)) }
        if attribute == 0xfffa { return array([]) }
        if attribute == 0xfffb { return array(attributeIDs(cluster: cluster).map(UInt64.init)) }
        if attribute == 0xfffc { return unsigned(cluster == 6 && configuration.kind == .light ? 1 : cluster == 0x31 ? 4 : cluster == 0x201 || cluster == 0x3b || cluster == 0x3c ? 1 : 0) }
        if attribute == 0xfffd { return unsigned(cluster == 0x28 ? 2 : cluster == 6 ? 6 : cluster == 0x1d ? 1 : cluster == 0x3e ? 1 : 1) }
        switch cluster {
        case 0x1d:
            switch attribute {
            case 0: return .array([.init(.structure([.uint(0, endpoint == 0 ? 0x16 : UInt64(configuration.kind.deviceTypeID)), .uint(1, 1)]))])
            case 1: return array(clusters(endpoint: endpoint).map(UInt64.init))
            case 2: return array([])
            case 3: return array(endpoint == 0 ? [1] : [])
            default: return nil
            }
        case 0x28:
            switch attribute {
            case 0: return unsigned(17)
            case 1: return .string("Matter Simulation")
            case 2: return unsigned(UInt64(configuration.vendorID))
            case 3: return .string("Virtual \(configuration.kind.displayName)")
            case 4: return unsigned(UInt64(configuration.productID))
            case 5: return .string(persistent.nodeLabel ?? configuration.name)
            case 6: return .string(persistent.location)
            case 7,9: return unsigned(1)
            case 8,10: return .string("1.0")
            case 11: return .string("20261029")
            case 15,18: return .string(configuration.id.uuidString.replacingOccurrences(of: "-", with: ""))
            case 16: return .boolean(false)
            case 17: return .boolean(true)
            case 19: return .structure([.uint(0, 3), .uint(1, 3)])
            case 21: return unsigned(0x01030000)
            case 22: return unsigned(8)
            default: return nil
            }
        case 0x30:
            switch attribute { case 0: return unsigned(breadcrumb); case 1: return .structure([.uint(0, 60), .uint(1, 900)]); case 2,3: return unsigned(0); case 4: return .boolean(false); default: return nil }
        case 0x31:
            switch attribute {
            case 0: return unsigned(1)
            case 1: return .array([.init(.structure([.data(0, Data(configuration.id.uuidString.replacingOccurrences(of: "-", with: "").utf8)), .bool(1, true)]))])
            case 4: return .boolean(true)
            case 5: return unsigned(0)
            case 6: return .bytes(Data(configuration.id.uuidString.replacingOccurrences(of: "-", with: "").utf8))
            case 7: return .null
            default: return nil
            }
        case 0x33:
            switch attribute { case 0: return .array([]); case 1,2,3,4: return unsigned(0); case 5,6,7: return array([]); case 8: return .boolean(false); default: return nil }
        case 0x3c:
            switch attribute { case 0: return unsigned(commissioningDeadline == nil ? 0 : enhancedWindow == nil ? 2 : 1); case 1: return session.fabricIndex.map { unsigned(UInt64($0)) } ?? .null; case 2: return .null; default: return nil }
        case 0x3e:
            let fabrics = persistent.fabrics.filter { !filtered || $0.index == session.fabricIndex }
            switch attribute {
            case 0: return .array(fabrics.map { .init(.structure([.data(1, $0.operationalCertificate), .data(2, $0.intermediateCertificate), .uint(254, UInt64($0.index))])) })
            case 1: return .array(try fabrics.map { fabric in .init(.structure([.data(1, try MatterOperationalCertificate(fabric.rootCertificate).publicKey), .uint(2, UInt64(fabric.administratorVendorID)), .uint(3, fabric.fabricID), .uint(4, fabric.nodeID), .text(5, fabric.label), .uint(254, UInt64(fabric.index))])) })
            case 2: return unsigned(5)
            case 3: return unsigned(UInt64(persistent.fabrics.count))
            case 4: return .array(persistent.fabrics.map { .init(.bytes($0.rootCertificate)) })
            case 5: return unsigned(UInt64(session.fabricIndex ?? 0))
            default: return nil
            }
        case 0x1f:
            if attribute == 0 {
                return .array(persistent.acl.filter { !filtered || $0.fabricIndex == session.fabricIndex }.map { entry in
                    .init(.structure([.uint(1, UInt64(entry.privilege)), .uint(2, UInt64(entry.authenticationMode)), .field(3, array(entry.subjects)), .field(4, .array(entry.targets.map { target in
                        var fields: [MatterTLVElement] = []
                        fields.append(target.cluster.map { .uint(0, UInt64($0)) } ?? .field(0, .null))
                        fields.append(target.endpoint.map { .uint(1, UInt64($0)) } ?? .field(1, .null))
                        fields.append(target.deviceType.map { .uint(2, UInt64($0)) } ?? .field(2, .null))
                        return .init(.structure(fields))
                    })), .uint(254, UInt64(entry.fabricIndex))]))
                })
            }
            if attribute == 1 { return .array([]) }
            if [2,3,4].contains(attribute) { return unsigned(attribute == 4 ? 4 : 8) }
            return nil
        case 0x3f:
            switch attribute { case 0,1: return .array([]); case 2: return unsigned(0); case 3: return unsigned(4); default: return nil }
        case 3:
            if attribute == 0 { return unsigned(UInt64(max(0, Int(identifyUntil?.timeIntervalSinceNow ?? 0)))) }; if attribute == 1 { return unsigned(0) }; return nil
        case 4: return attribute == 0 ? unsigned(0) : nil
        case 6:
            switch attribute { case 0: return .boolean(persistent.state.isOn); case 0x4000: return .boolean(true); case 0x4001: return unsigned(UInt64(max(0, Int((onUntil?.timeIntervalSinceNow ?? 0) * 10)))); case 0x4002: return unsigned(UInt64(max(0, Int((offWaitUntil?.timeIntervalSinceNow ?? 0) * 10)))); case 0x4003: return unsigned(255); default: return nil }
        case 0x3b: return attribute == 0 ? unsigned(2) : attribute == 1 ? unsigned(persistent.state.isOn ? 1 : 0) : nil
        case 0x101:
            switch attribute { case 0: return unsigned(persistent.state.isLocked ? 1 : 2); case 1: return unsigned(0); case 2: return .boolean(true); case 3: return unsigned(0); case 0x17: return unsigned(0); case 0x25: return unsigned(0); case 0x26: return unsigned(1); default: return nil }
        case 0x201:
            switch attribute { case 0: return .signed(Int64(persistent.state.temperature * 100)); case 3: return .signed(-4000); case 4: return .signed(12500); case 0x11,0x12: return .signed(Int64(persistent.state.heatingSetpoint * 100)); case 0x15: return .signed(700); case 0x16: return .signed(3000); case 0x1b: return unsigned(2); case 0x1c: return unsigned(persistent.state.isOn ? 4 : 0); case 0x29: return unsigned(0); default: return nil }
        case 0x402:
            switch attribute { case 0: return .signed(Int64(persistent.state.temperature * 100)); case 1: return .signed(-4000); case 2: return .signed(12500); default: return nil }
        default: return nil
        }
    }
    func writeAttribute(_ path: MatterAttributePath, value: MatterTLVValue, session: MatterSecureSession) async throws -> UInt8 {
        guard let endpoint = path.endpoint, let cluster = path.cluster, let attribute = path.attribute else { return 0x80 }
        guard allowed(session, endpoint: endpoint, cluster: cluster, privilege: cluster == 0x1f ? 5 : 3) else { return 0x7e }
        guard clusters(endpoint: endpoint).contains(cluster) else { return 0xc3 }
        switch (cluster, attribute, value) {
        case (0x28, 5, .string(let label)) where label.utf8.count <= 32: persistent.nodeLabel = label
        case (0x28, 6, .string(let location)) where location.utf8.count == 2: persistent.location = location
        case (0x1f, 0, .array(let entries)):
            guard let fabric = session.fabricIndex, entries.count <= 8 else { return 0x80 }
            var acl: [MatterACLEntry] = []
            for entry in entries {
                guard let privilege = entry[1]?.uint, (1...5).contains(privilege), entry[2]?.uint == 2 else { return 0x87 }
                let subjects = entry[3]?.children.compactMap(\.uint) ?? []
                let targets = entry[4]?.children.map { t in MatterACLTarget(cluster: t[0]?.uint.flatMap(UInt32.init(exactly:)), endpoint: t[1]?.uint.flatMap(UInt16.init(exactly:)), deviceType: t[2]?.uint.flatMap(UInt32.init(exactly:))) } ?? []
                guard subjects.count <= 8, targets.count <= 8 else { return 0x89 }
                acl.append(.init(privilege: UInt8(privilege), subjects: subjects, targets: targets, fabricIndex: fabric))
            }
            persistent.acl.removeAll { $0.fabricIndex == fabric }; persistent.acl += acl
        case (0x30, 0, .unsigned(let n)): breadcrumb = n
        case (0x31, 4, .boolean(true)): break
        case (3, 0, .unsigned(let seconds)) where seconds <= 65535: identifyUntil = Date().addingTimeInterval(Double(seconds))
        case (0x201, 0x12, .signed(let n)) where (700...3000).contains(n): persistent.state.heatingSetpoint = Double(n) / 100
        case (0x201, 0x1c, .unsigned(let n)) where n == 0 || n == 4: persistent.state.isOn = n == 4
        default: return 0x88
        }
        try await changed("Attribute updated by controller"); return 0
    }
}

struct MatterCommandResult: Sendable {
    var status: UInt8 = 0
    var command: UInt64?
    var fields = MatterTLVElement(.structure([]))
    static func status(_ status: UInt8) -> Self { .init(status: status) }
    static func response(_ command: UInt64, _ fields: [MatterTLVElement]) -> Self { .init(command: command, fields: .init(.structure(fields))) }
}
