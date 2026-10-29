//
//  MatterDeviceNode.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import CryptoKit

struct MatterSecureSession: Sendable {
    let localID: UInt16
    let peerID: UInt16
    let keys: MatterSessionKeys
    let peer: String
    let fabricIndex: UInt8?
    let peerNodeID: UInt64
    let localNodeID: UInt64
    var highestCounter: UInt32?
    var received: Set<UInt32> = []
    var lastActivity = Date()
    mutating func accept(_ counter: UInt32) -> Bool {
        if received.contains(counter) { return false }
        if let highestCounter, counter < highestCounter, highestCounter - counter >= 32 { return false }
        highestCounter = max(highestCounter ?? counter, counter)
        received.insert(counter)
        if let highestCounter { received = received.filter { $0 <= highestCounter && highestCounter - $0 < 32 } }
        lastActivity = Date(); return true
    }
}
struct MatterPASEHandshake {
    let peerID: UInt16
    let localID: UInt16
    let salt: Data
    let context: Data
    let iterations: UInt32
    let verifier: Data?
    var responder: MatterSPAKE2Responder?
    let started = Date()
}
struct MatterCASEHandshake {
    let fabric: MatterFabric
    let localID: UInt16
    let peerID: UInt16
    let initiatorPublicKey: Data
    let responderPublicKey: Data
    let sharedSecret: Data
    let transcript: Data
    let started = Date()
}
struct MatterPendingPacket {
    let data: Data
    let peer: String
    let session: UInt16
    var retryAt: Date
    var attempts: Int = 0
}
struct MatterAttributePath: Sendable, Hashable {
    var endpoint: UInt16?
    var cluster: UInt32?
    var attribute: UInt32?
}
struct MatterSubscription {
    let id: UInt32
    let session: UInt16
    let paths: [MatterAttributePath]
    let minimum: TimeInterval
    let maximum: TimeInterval
    var lastReport: Date
    var dataVersion: UInt32
    var ready = false
}
struct MatterReadTransaction {
    var remaining: [MatterTLVElement]
    var subscription: UInt32?
}

public actor MatterDeviceNode {
    public nonisolated let configuration: MatterDeviceConfiguration
    public nonisolated let snapshots: AsyncStream<MatterDeviceSnapshot>
    let continuation: AsyncStream<MatterDeviceSnapshot>.Continuation
    let storage: any MatterDeviceStorage
    let identity: MatterAttestationIdentity
    let transport = MatterUDPTransport()
    var advertisement: MatterAdvertisement?
    var persistent = MatterPersistentState()
    var snapshot = MatterDeviceSnapshot()
    var ticker: Task<Void, Never>?
    var sessions: [UInt16: MatterSecureSession] = [:]
    var pase: [String: MatterPASEHandshake] = [:]
    var cases: [String: MatterCASEHandshake] = [:]
    var pending: [UInt32: MatterPendingPacket] = [:]
    var responses: [String: [Data]] = [:]
    var responseOrder: [String] = []
    var recordingResponseKey: String?
    var inbound: [(Data, String)] = []
    var processingInbound = false
    var counter: UInt32 = .random(in: 1...0x0fffffff)
    var nextSessionID: UInt16 = .random(in: 1...32000)
    var subscriptions: [UInt32: MatterSubscription] = [:]
    var transactions: [String: MatterReadTransaction] = [:]
    var timedRequests: [String: Date] = [:]
    var pendingRoot: Data?
    var pendingOperationalKey: Data?
    var failSafeDeadline: Date?
    var failSafeBackup: MatterPersistentState?
    var failSafeSession: UInt16?
    var commissioningDeadline: Date?
    var enhancedWindow: MatterEnhancedWindow?
    var breadcrumb: UInt64 = 0
    var identifyUntil: Date?
    var onUntil: Date?
    var offWaitUntil: Date?
    let instanceName = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).uppercased()

    public init(configuration: MatterDeviceConfiguration, storage: any MatterDeviceStorage, identity: MatterAttestationIdentity? = nil) throws {
        try configuration.validate()
        self.configuration = configuration; self.storage = storage
        if let identity { self.identity = identity }
        else {
            guard configuration.vendorID == 0xfff1, configuration.productID == 0x8000 else { throw MatterError.invalidConfiguration("Custom VID/PID values require a matching attestation identity.") }
            self.identity = try .development()
        }
        let pair = AsyncStream<MatterDeviceSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        snapshots = pair.stream; continuation = pair.continuation
    }
    deinit { ticker?.cancel(); transport.stop(); continuation.finish() }

    public func start() async throws {
        guard snapshot.state == .stopped || snapshot.state == .failed else { return }
        snapshot.state = .starting; snapshot.lastError = nil; emit()
        do {
            if let bytes = try await storage.load(deviceID: configuration.id) {
                persistent = try JSONDecoder().decode(MatterPersistentState.self, from: bytes)
                guard persistent.version == 1 else { throw MatterError.storage("Unsupported device state version") }
            }
            try Task.checkCancellation()
            advertisement = await MatterAdvertisement()
            await advertisement?.setFailureHandler { [weak self] message in Task { await self?.networkFailure(message) } }
            try await transport.start(port: configuration.port, receive: { [weak self] data, peer in
                Task { await self?.receive(data, peer: peer) }
            }, failure: { [weak self] message in Task { await self?.networkFailure(message) } })
            snapshot.state = .running; snapshot.addresses = MatterUDPTransport.addresses()
            commissioningDeadline = persistent.fabrics.isEmpty ? Date().addingTimeInterval(900) : nil
            await advertise(); log("Listening on IPv4 UDP \(configuration.port)"); emit()
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
                    await self?.tick()
                }
            }
        } catch {
            transport.stop(); await advertisement?.stop(); snapshot.state = .failed; snapshot.lastError = error.localizedDescription; emit(); throw error
        }
    }
    public func stop() async {
        guard snapshot.state != .stopped else { return }
        snapshot.state = .stopping; emit(); ticker?.cancel(); ticker = nil
        transport.stop(); await advertisement?.stop(); advertisement = nil
        sessions.removeAll(); pending.removeAll(); pase.removeAll(); cases.removeAll(); responses.removeAll(); responseOrder.removeAll()
        subscriptions.removeAll(); transactions.removeAll(); timedRequests.removeAll()
        if let backup = failSafeBackup { persistent = backup }
        failSafeDeadline = nil; failSafeBackup = nil; failSafeSession = nil; pendingRoot = nil; pendingOperationalKey = nil
        commissioningDeadline = nil; enhancedWindow = nil
        do { try await persist() } catch { snapshot.lastError = error.localizedDescription }
        snapshot.state = .stopped; emit()
    }
    public func currentSnapshot() -> MatterDeviceSnapshot { snapshot }
    public func setPower(_ isOn: Bool) async throws {
        guard configuration.kind.supportsPowerControl else { throw MatterError.unsupported("Power control for this device type") }
        onUntil = nil; offWaitUntil = nil
        persistent.state.isOn = isOn; try await changed("Power \(isOn ? "on" : "off")")
    }
    public func setLocked(_ locked: Bool) async throws {
        guard configuration.kind == .lock else { throw MatterError.unsupported("Lock control") }
        persistent.state.isLocked = locked; try await changed(locked ? "Door locked" : "Door unlocked")
    }
    public func toggleSwitch() async throws {
        guard configuration.kind == .switchDevice else { throw MatterError.unsupported("Switch control") }
        persistent.state.isOn.toggle(); try await changed("Switch position changed")
    }
    public func setTemperature(_ value: Double) async throws {
        guard configuration.kind == .sensor || configuration.kind == .thermostat, value.isFinite, (-40...125).contains(value) else { throw MatterError.invalidConfiguration("Temperature must be between -40 and 125 °C.") }
        persistent.state.temperature = value; try await changed("Temperature changed")
    }
    public func openCommissioningWindow(seconds: UInt16 = 900) async throws {
        guard snapshot.state == .running, (180...900).contains(seconds) else { throw MatterError.invalidConfiguration("Start the device and choose a commissioning window of 180 to 900 seconds.") }
        guard commissioningDeadline == nil else { throw MatterError.invalidConfiguration("A commissioning window is already open.") }
        enhancedWindow = nil; commissioningDeadline = Date().addingTimeInterval(Double(seconds)); await advertise(); log("Commissioning window opened"); emit()
    }
    public func factoryReset() async throws {
        await stop(); persistent = MatterPersistentState(); try await storage.remove(deviceID: configuration.id)
        snapshot = MatterDeviceSnapshot(); emit(); try await start()
    }
    func emit() {
        persistent.state.isCommissioned = !(failSafeBackup?.fabrics ?? persistent.fabrics).isEmpty
        snapshot.deviceState = persistent.state; snapshot.fabrics = failSafeBackup?.fabrics ?? persistent.fabrics
        snapshot.commissioningWindowOpen = commissioningDeadline.map { $0 > Date() } ?? false
        snapshot.commissioningDeadline = commissioningDeadline; continuation.yield(snapshot)
    }
    func log(_ message: String) {
        snapshot.recentEvents.append("\(Date().formatted(date: .omitted, time: .standard))  \(message)")
        if snapshot.recentEvents.count > 80 { snapshot.recentEvents.removeFirst(snapshot.recentEvents.count - 80) }
    }
    func persist() async throws {
        // Uncommitted credentials never reach disk; a crashed fail-safe rolls back naturally.
        let value = failSafeBackup ?? persistent
        try await storage.save(JSONEncoder().encode(value), deviceID: configuration.id)
    }
    func changed(_ event: String) async throws {
        persistent.dataVersion &+= 1; try await persist(); log(event); emit()
    }
    func advertise() async {
        var advertisedConfiguration = configuration
        if let enhancedWindow { advertisedConfiguration.discriminator = enhancedWindow.discriminator }
        snapshot.enhancedCommissioningWindow = enhancedWindow != nil
        await advertisement?.update(configuration: advertisedConfiguration, fabrics: persistent.fabrics, commissioning: commissioningDeadline.map { $0 > Date() } ?? false, instanceName: instanceName, enhanced: enhancedWindow != nil)
        emit()
    }
    func networkFailure(_ message: String) async {
        snapshot.lastError = message; log(message); emit()
    }
    func allocateSessionID() throws -> UInt16 {
        guard sessions.count + pase.count + cases.count < 32 else { throw MatterError.unsupported("Session capacity reached") }
        repeat { nextSessionID &+= 1 } while nextSessionID == 0 || sessions[nextSessionID] != nil || pase.values.contains(where: { $0.localID == nextSessionID }) || cases.values.contains(where: { $0.localID == nextSessionID })
        return nextSessionID
    }
    func exchangeKey(peer: String, session: UInt16, exchange: UInt16) -> String { "\(peer)|\(session)|\(exchange)" }
    func receive(_ data: Data, peer: String) async {
        guard snapshot.state == .running, inbound.count < 64 else { return }
        inbound.append((data, peer))
        guard !processingInbound else { return }
        processingInbound = true
        defer { processingInbound = false }
        while !inbound.isEmpty, snapshot.state == .running {
            let (packet, sender) = inbound.removeFirst()
            await processDatagram(packet, peer: sender)
        }
    }
    func processDatagram(_ data: Data, peer: String) async {
        guard snapshot.state == .running else { return }
        do {
            var reader = ByteReader(data); let header = try MatterMessageHeader.decode(&reader)
            let aad = Data(data.prefix(reader.offset)); var body = try reader.read(reader.remaining)
            if header.sessionID != 0 {
                guard let session = sessions[header.sessionID], session.peer == peer,
                      header.sourceNodeID == nil || header.sourceNodeID == session.peerNodeID,
                      header.destinationNodeID == nil || header.destinationNodeID == session.localNodeID else { throw MatterError.authenticationFailed }
                body = try MatterCrypto.open(body, key: session.keys.initiatorToResponder, nonce: header.nonce(source: session.peerNodeID), aad: aad)
            }
            let message = try MatterExchangeMessage.decode(body)
            if let ack = message.acknowledgedCounter, pending[ack]?.peer == peer, pending[ack]?.session == header.sessionID { pending.removeValue(forKey: ack) }
            let key = "\(peer)|\(header.sessionID)|\(header.counter)"
            if let packets = responses[key] { for packet in packets { transport.send(packet, to: peer) }; return }
            if header.sessionID != 0 {
                guard sessions[header.sessionID]?.accept(header.counter) == true else { return }
            }
            if message.protocolID == 0, message.opcode == 0x10 { return }
            recordingResponseKey = key; responses[key] = []; responseOrder.append(key)
            defer { recordingResponseKey = nil }
            if responseOrder.count > 128 { responses.removeValue(forKey: responseOrder.removeFirst()) }
            if message.protocolID == 0 {
                try await secureChannel(message, header: header, peer: peer)
            } else if message.protocolID == 1, header.sessionID != 0 {
                try await interaction(message, header: header, peer: peer)
            } else { throw MatterError.unsupported("Protocol \(message.protocolID)") }
        } catch {
            // Malformed/unauthenticated datagrams never mutate commissioning state.
            log("Rejected datagram: \(error.localizedDescription)"); emit()
        }
    }
    @discardableResult
    func send(_ message: MatterExchangeMessage, sessionID: UInt16 = 0, peer: String) throws -> UInt32 {
        guard snapshot.state == .running else { throw MatterError.network("Device stopped") }
        guard counter < UInt32.max - 1 else { throw MatterError.network("Message counter exhausted; restart the runtime.") }
        counter += 1
        var header = MatterMessageHeader(counter: counter); var body = message.encoded
        if sessionID != 0 {
            guard let session = sessions[sessionID] else { throw MatterError.authenticationFailed }
            header.sessionID = session.peerID
            body = try MatterCrypto.seal(body, key: session.keys.responderToInitiator, nonce: header.nonce(source: session.localNodeID), aad: header.encoded)
        }
        let packet = header.encoded + body
        guard packet.count <= 1280 else { throw MatterError.network("Matter response exceeds the UDP message limit.") }
        transport.send(packet, to: peer)
        if let key = recordingResponseKey { responses[key, default: []].append(packet) }
        if message.needsAcknowledgement {
            guard pending.count < 128 else { throw MatterError.network("Reliable message queue is full.") }
            pending[counter] = MatterPendingPacket(data: packet, peer: peer, session: sessionID, retryAt: Date().addingTimeInterval(0.5))
        }; return counter
    }
    func acknowledge(_ request: MatterExchangeMessage, header: MatterMessageHeader, peer: String) throws {
        guard request.needsAcknowledgement else { return }
        try send(.init(initiator: !request.initiator, needsAcknowledgement: false, opcode: 0x10, exchangeID: request.exchangeID, acknowledgedCounter: header.counter), sessionID: header.sessionID, peer: peer)
    }
    func respond(opcode: UInt8, payload: Data, to request: MatterExchangeMessage, header: MatterMessageHeader, peer: String, protocolID: UInt16? = nil, reliable: Bool = true) throws {
        try send(.init(initiator: !request.initiator, needsAcknowledgement: reliable, opcode: opcode, exchangeID: request.exchangeID, protocolID: protocolID ?? request.protocolID, acknowledgedCounter: request.needsAcknowledgement ? header.counter : nil, payload: payload), sessionID: header.sessionID, peer: peer)
    }
    func secureStatus(_ code: UInt16, request: MatterExchangeMessage, header: MatterMessageHeader, peer: String) throws {
        var payload = Data(); payload.appendLE(UInt16(code == 0 ? 0 : 1)); payload.appendLE(UInt32(0)); payload.appendLE(code)
        try respond(opcode: 0x40, payload: payload, to: request, header: header, peer: peer, protocolID: 0)
    }
    func secureChannel(_ message: MatterExchangeMessage, header: MatterMessageHeader, peer: String) async throws {
        let key = exchangeKey(peer: peer, session: header.sessionID, exchange: message.exchangeID)
        if header.sessionID != 0 { try acknowledge(message, header: header, peer: peer); return }
        switch message.opcode {
        case 0x20:
            guard commissioningDeadline.map({ $0 > Date() }) == true else { try secureStatus(3, request: message, header: header, peer: peer); return }
            let request = try MatterTLV.decode(message.payload), random = try request.requiringData(1)
            guard random.count == 32, try request.requiringUInt(3) == 0, let peerID = UInt16(exactly: try request.requiringUInt(2)), peerID != 0,
                  request[4]?.bool != nil else { throw MatterError.malformed("PBKDF parameters") }
            let local = try allocateSessionID(), salt = try enhancedWindow?.salt ?? MatterCrypto.random(32)
            let iterations = enhancedWindow?.iterations ?? 1000
            var responseFields: [MatterTLVElement] = [.data(1, random), .data(2, try MatterCrypto.random(32)), .uint(3, UInt64(local))]
            if request[4]?.bool == false { responseFields.append(.field(4, .structure([.uint(1, UInt64(iterations)), .data(2, salt)]))) }
            responseFields.append(.field(5, .structure([.uint(1, 500), .uint(2, 300), .uint(3, 4000), .uint(4, 17), .uint(5, 11), .uint(6, 0x01030000), .uint(7, 8)])))
            let response = MatterTLV.encode(.init(.structure(responseFields)))
            let context = MatterCrypto.sha256(Data("CHIP PAKE V1 Commissioning".utf8) + message.payload + response)
            pase[key] = MatterPASEHandshake(peerID: peerID, localID: local, salt: salt, context: context, iterations: iterations, verifier: enhancedWindow?.verifier)
            try respond(opcode: 0x21, payload: response, to: message, header: header, peer: peer); log("PASE parameter exchange")
        case 0x22:
            guard var handshake = pase[key], handshake.responder == nil else { throw MatterError.authenticationFailed }
            let x = try MatterTLV.decode(message.payload).requiringData(1)
            try acknowledge(message, header: header, peer: peer)
            handshake.responder = try MatterSPAKE2Responder(passcode: configuration.passcode, salt: handshake.salt, iterations: handshake.iterations, context: handshake.context, peerPublicKey: x, verifier: handshake.verifier)
            pase[key] = handshake
            let response = MatterTLV.encode(.init(.structure([.data(1, handshake.responder!.publicKey), .data(2, handshake.responder!.confirmation)])))
            try respond(opcode: 0x23, payload: response, to: message, header: header, peer: peer)
        case 0x24:
            guard let handshake = pase.removeValue(forKey: key), let spake = handshake.responder else { throw MatterError.authenticationFailed }
            let confirmation = try MatterTLV.decode(message.payload).requiringData(1)
            guard MatterCrypto.equal(confirmation, spake.expectedConfirmation) else { try secureStatus(1, request: message, header: header, peer: peer); return }
            sessions[handshake.localID] = MatterSecureSession(localID: handshake.localID, peerID: handshake.peerID, keys: .init(secret: spake.sharedSecret), peer: peer, fabricIndex: nil, peerNodeID: 0, localNodeID: 0)
            try secureStatus(0, request: message, header: header, peer: peer); log("PASE session established")
        case 0x30: try beginCASE(message, header: header, peer: peer, key: key)
        case 0x32: try finishCASE(message, header: header, peer: peer, key: key)
        case 0x40: try acknowledge(message, header: header, peer: peer); pase.removeValue(forKey: key); cases.removeValue(forKey: key)
        default: throw MatterError.unsupported("Secure Channel opcode \(message.opcode)")
        }; emit()
    }
    func beginCASE(_ message: MatterExchangeMessage, header: MatterMessageHeader, peer: String, key: String) throws {
        let request = try MatterTLV.decode(message.payload), random = try request.requiringData(1), destination = try request.requiringData(3), initiatorPublicKey = try request.requiringData(4)
        guard random.count == 32, destination.count == 32, initiatorPublicKey.count == 65,
              let peerID = UInt16(exactly: try request.requiringUInt(2)), peerID != 0 else { throw MatterError.malformed("Sigma1 parameters") }
        let fabric = try persistent.fabrics.first { fabric in
            let root = try MatterOperationalCertificate(fabric.rootCertificate)
            var input = random + root.publicKey; input.appendLE(fabric.fabricID); input.appendLE(fabric.nodeID)
            return MatterCrypto.equal(MatterCrypto.hmac(fabric.operationalIPK, input), destination)
        }
        guard let fabric else { try secureStatus(3, request: message, header: header, peer: peer); return }
        let localID = try allocateSessionID(), ephemeral = P256.KeyAgreement.PrivateKey()
        let publicKey = ephemeral.publicKey.x963Representation, responderRandom = try MatterCrypto.random(32)
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: initiatorPublicKey)).withUnsafeBytes { Data($0) }
        let sigmaKey = MatterCrypto.hkdf(secret, salt: fabric.operationalIPK + responderRandom + publicKey + MatterCrypto.sha256(message.payload), info: "Sigma2", count: 16)
        var tbs: [MatterTLVElement] = [.data(1, fabric.operationalCertificate)]
        if !fabric.intermediateCertificate.isEmpty { tbs.append(.data(2, fabric.intermediateCertificate)) }
        tbs += [.data(3, publicKey), .data(4, initiatorPublicKey)]
        let signature = try P256.Signing.PrivateKey(rawRepresentation: fabric.operationalKey).signature(for: MatterTLV.encode(.init(.structure(tbs)))).rawRepresentation
        var tbe: [MatterTLVElement] = [.data(1, fabric.operationalCertificate)]
        if !fabric.intermediateCertificate.isEmpty { tbe.append(.data(2, fabric.intermediateCertificate)) }
        tbe += [.data(3, signature), .data(4, try MatterCrypto.random(16))]
        let encrypted = try MatterCrypto.seal(MatterTLV.encode(.init(.structure(tbe))), key: sigmaKey, nonce: Data("NCASE_Sigma2N".utf8))
        let response = MatterTLV.encode(.init(.structure([.data(1, responderRandom), .uint(2, UInt64(localID)), .data(3, publicKey), .data(4, encrypted), .field(5, .structure([.uint(1, 500), .uint(2, 300), .uint(3, 4000), .uint(4, 17), .uint(5, 11), .uint(6, 0x01030000), .uint(7, 8)]))])))
        cases[key] = MatterCASEHandshake(fabric: fabric, localID: localID, peerID: peerID, initiatorPublicKey: initiatorPublicKey, responderPublicKey: publicKey, sharedSecret: secret, transcript: message.payload + response)
        try respond(opcode: 0x31, payload: response, to: message, header: header, peer: peer)
    }
    func finishCASE(_ message: MatterExchangeMessage, header: MatterMessageHeader, peer: String, key: String) throws {
        guard let handshake = cases.removeValue(forKey: key) else { throw MatterError.authenticationFailed }
        let encrypted = try MatterTLV.decode(message.payload).requiringData(1)
        let sigmaKey = MatterCrypto.hkdf(handshake.sharedSecret, salt: handshake.fabric.operationalIPK + MatterCrypto.sha256(handshake.transcript), info: "Sigma3", count: 16)
        let fields = try MatterTLV.decode(MatterCrypto.open(encrypted, key: sigmaKey, nonce: Data("NCASE_Sigma3N".utf8)))
        let nocData = try fields.requiringData(1), icacData = fields[2]?.data ?? Data()
        let noc = try MatterOperationalCertificate(nocData), root = try MatterOperationalCertificate(handshake.fabric.rootCertificate)
        if !icacData.isEmpty { let icac = try MatterOperationalCertificate(icacData); try icac.verify(issuer: root); try noc.verify(issuer: icac) }
        else { try noc.verify(issuer: root) }
        guard noc.fabricID == handshake.fabric.fabricID, let nodeID = noc.nodeID, nodeID > 0 else { throw MatterError.authenticationFailed }
        var tbs: [MatterTLVElement] = [.data(1, nocData)]
        if !icacData.isEmpty { tbs.append(.data(2, icacData)) }
        tbs += [.data(3, handshake.initiatorPublicKey), .data(4, handshake.responderPublicKey)]
        let publicKey = try P256.Signing.PublicKey(x963Representation: noc.publicKey)
        guard try publicKey.isValidSignature(P256.Signing.ECDSASignature(rawRepresentation: fields.requiringData(3)), for: MatterTLV.encode(.init(.structure(tbs)))) else { throw MatterError.authenticationFailed }
        let salt = handshake.fabric.operationalIPK + MatterCrypto.sha256(handshake.transcript + message.payload)
        sessions[handshake.localID] = MatterSecureSession(localID: handshake.localID, peerID: handshake.peerID, keys: .init(secret: handshake.sharedSecret, salt: salt), peer: peer, fabricIndex: handshake.fabric.index, peerNodeID: nodeID, localNodeID: handshake.fabric.nodeID)
        try secureStatus(0, request: message, header: header, peer: peer); log("CASE session established")
    }
    func tick() async {
        let now = Date()
        if let onUntil, onUntil <= now {
            self.onUntil = nil; persistent.state.isOn = false
            do { try await changed("Timed power off") } catch { snapshot.lastError = error.localizedDescription; emit() }
        }
        for (count, var packet) in pending where packet.retryAt <= now {
            if packet.attempts >= 4 { pending.removeValue(forKey: count); continue }
            transport.send(packet.data, to: packet.peer); packet.attempts += 1
            packet.retryAt = now.addingTimeInterval(0.5 * pow(1.6, Double(packet.attempts))); pending[count] = packet
        }
        pase = pase.filter { now.timeIntervalSince($0.value.started) < 60 }; cases = cases.filter { now.timeIntervalSince($0.value.started) < 60 }
        sessions = sessions.filter { now.timeIntervalSince($0.value.lastActivity) < 3600 }
        timedRequests = timedRequests.filter { $0.value > now }
        if let failSafeDeadline, failSafeDeadline <= now {
            if let backup = failSafeBackup { persistent = backup }
            self.failSafeDeadline = nil; failSafeBackup = nil; pendingRoot = nil; pendingOperationalKey = nil; failSafeSession = nil
            sessions.removeAll(); subscriptions.removeAll(); log("Commissioning fail-safe expired; changes rolled back"); await advertise(); emit()
        }
        if let commissioningDeadline, commissioningDeadline <= now { self.commissioningDeadline = nil; enhancedWindow = nil; pase.removeAll(); await advertise() }
        for (id, var subscription) in subscriptions where subscription.ready {
            guard let session = sessions[subscription.session] else { subscriptions.removeValue(forKey: id); continue }
            let elapsed = now.timeIntervalSince(subscription.lastReport)
            guard elapsed >= subscription.maximum || (elapsed >= subscription.minimum && subscription.dataVersion != persistent.dataVersion) else { continue }
            do {
                let reports = try attributeReports(paths: subscription.paths, session: session, fabricFiltered: true)
                let exchange = UInt16.random(in: 1...UInt16.max)
                try sendReport(reports, subscription: id, request: .init(initiator: false, opcode: 0, exchangeID: exchange, protocolID: 1), header: .init(sessionID: session.localID, counter: 0), peer: session.peer, unsolicited: true)
                subscription.lastReport = now; subscription.dataVersion = persistent.dataVersion; subscriptions[id] = subscription
            } catch { log("Subscription report failed: \(error.localizedDescription)") }
        }
    }
}

extension MatterAdvertisement {
    func setFailureHandler(_ handler: @escaping @Sendable (String) -> Void) { onError = handler }
}

struct MatterEnhancedWindow: Sendable {
    let verifier: Data
    let salt: Data
    let iterations: UInt32
    let discriminator: UInt16
}
