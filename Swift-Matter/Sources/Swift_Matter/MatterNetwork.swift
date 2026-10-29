//
//  MatterNetwork.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import Foundation
import Network
import Darwin

// All mutable socket state is confined to queue, including cancellation and callbacks.
final class MatterUDPTransport: @unchecked Sendable {
    private let queue = DispatchQueue(label: "zone.phg.swift-matter.udp")
    private var listener: NWListener?
    private var connections: [String: NWConnection] = [:]
    private var stopped = true
    private var startContinuation: CheckedContinuation<Void, Error>?
    func start(port: UInt16, receive: @escaping @Sendable (Data, String) -> Void, failure: @escaping @Sendable (String) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let parameters = NWParameters.udp
                    guard let ipOptions = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options else {
                        throw MatterError.network("IPv4 protocol options are unavailable.")
                    }
                    ipOptions.version = .v4
                    parameters.allowLocalEndpointReuse = false
                    let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
                    self.listener = listener; self.stopped = false; self.startContinuation = continuation
                    listener.stateUpdateHandler = { state in
                        guard self.listener === listener else { return }
                        switch state {
                        case .ready:
                            self.startContinuation?.resume(); self.startContinuation = nil
                        case .failed(let error):
                            if let completion = self.startContinuation { self.startContinuation = nil; completion.resume(throwing: MatterError.network(error.localizedDescription)) }
                            else { failure(error.localizedDescription) }
                        case .cancelled:
                            self.startContinuation?.resume(throwing: CancellationError()); self.startContinuation = nil
                        default: break
                        }
                    }
                    listener.newConnectionHandler = { connection in
                        let peer = String(describing: connection.endpoint)
                        self.connections[peer]?.cancel(); self.connections[peer] = connection
                        connection.stateUpdateHandler = { state in
                            if case .failed = state { self.connections.removeValue(forKey: peer); connection.cancel() }
                            if case .cancelled = state { self.connections.removeValue(forKey: peer) }
                        }
                        connection.start(queue: self.queue)
                        self.read(connection, peer: peer, receive: receive)
                    }
                    listener.start(queue: self.queue)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    private func read(_ connection: NWConnection, peer: String, receive: @escaping @Sendable (Data, String) -> Void) {
        connection.receiveMessage { data, _, _, error in
            if let data, !data.isEmpty, data.count <= 1280 { receive(data, peer) }
            if error == nil, !self.stopped { self.read(connection, peer: peer, receive: receive) }
        }
    }
    func send(_ data: Data, to peer: String) {
        queue.async { self.connections[peer]?.send(content: data, completion: .contentProcessed { _ in }) }
    }
    func stop() {
        queue.async {
            self.startContinuation?.resume(throwing: CancellationError()); self.startContinuation = nil
            self.stopped = true; self.listener?.cancel(); self.listener = nil
            for connection in self.connections.values { connection.cancel() }; self.connections.removeAll()
        }
    }
    static func addresses() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }; defer { freeifaddrs(head) }
        var result: [String] = []; var current = head
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 { result.append(String(decoding: host.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)) }
        }; return result.sorted()
    }
}

@MainActor
final class MatterAdvertisement: NSObject, @preconcurrency NetServiceDelegate {
    private var services: [NetService] = []
    var onError: (@Sendable (String) -> Void)?
    func update(configuration: MatterDeviceConfiguration, fabrics: [MatterFabric], commissioning: Bool, instanceName: String, enhanced: Bool = false) {
        stop()
        if commissioning {
            let type = "_matterc._udp,_L\(configuration.discriminator),_S\(configuration.discriminator >> 8),_V\(configuration.vendorID)"
            publish(name: instanceName, type: type, port: configuration.port, txt: ["D":"\(configuration.discriminator)", "CM":enhanced ? "2" : "1", "VP":"\(configuration.vendorID)+\(configuration.productID)", "DT":"\(configuration.kind.deviceTypeID)", "DN":configuration.name, "SII":"500", "SAI":"300", "SAT":"4000", "PH":"33", "PI":""])
        }
        for fabric in fabrics {
            let name = fabric.compressedID.hex + "-" + String(format: "%016llX", fabric.nodeID)
            publish(name: name, type: "_matter._tcp,_I\(fabric.compressedID.hex)", port: configuration.port, txt: ["SII":"500", "SAI":"300", "SAT":"4000", "T":"0"])
        }
    }
    private func publish(name: String, type: String, port: UInt16, txt: [String: String]) {
        let service = NetService(domain: "local.", type: type, name: name, port: Int32(port))
        service.delegate = self
        service.setTXTRecord(NetService.data(fromTXTRecord: txt.mapValues { Data($0.utf8) }))
        service.publish(); services.append(service)
    }
    func stop() { for service in services { service.stop() }; services.removeAll() }
    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) { onError?("Bonjour publication failed: \(errorDict)") }
}
