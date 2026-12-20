import Foundation
import Network
import Security
import CryptoKit

public enum IRCWire {
    public static func isService(_ target: String) -> Bool {
        target.lowercased().split(separator: ",").contains {
            ["nickserv","ns","chanserv","authserv","q","*status"].contains(String($0.split(separator: "@").first ?? ""))
        }
    }

    public static func valid(_ line: String, tls: Bool) -> Bool {
        guard !line.isEmpty, line.utf8.count <= 510,
              !line.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 }),
              let command = IRCMessage.parse(line) else { return false }
        guard command.command.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }) else { return false }
        if !tls {
            if ["PASS", "AUTHENTICATE", "IDENTIFY", "OPER", "NS", "NICKSERV", "LOGIN", "REGISTER", "CHANSERV", "CS", "AUTHSERV", "SASL", "WEBIRC", "VHOST"].contains(command.command) { return false }
            if command.command == "JOIN" && command.parameters.count > 1 { return false }
            if command.command == "MODE" && command.parameters.dropFirst().first?.contains("k") == true { return false }
            if ["PRIVMSG", "NOTICE"].contains(command.command),
               let target = command.parameters.first, isService(target) { return false }
        }
        return true
    }
}

struct IRCBuffer {
    private var bytes = Data()
    // Allow the IRCv3 tag section in addition to the traditional 512-byte message.
    mutating func consume(_ chunk: Data, emit: (String) -> Void) -> Bool {
        for byte in chunk {
            guard bytes.count < 8704, byte != 0 else { return false }
            if byte == 10 {
                if bytes.last == 13 { bytes.removeLast() }
                guard !bytes.contains(13) else { return false }
                if !bytes.isEmpty { emit(String(decoding: bytes, as: UTF8.self)) }
                bytes.removeAll(keepingCapacity: true)
            } else { bytes.append(byte) }
        }
        return true
    }
}

// Main-queue Network callbacks and UI actions share one actor and generation,
// including after cancellation, profile switches and rapid reconnects.
@MainActor
public final class IRCConnection {
    public var onLine: ((String) -> Void)?
    public var onStateChange: ((NWConnection.State) -> Void)?
    public var onUnexpectedClose: (() -> Void)?
    public var onRejected: (() -> Void)?
    private var connection: NWConnection?
    private var tls = false
    private var receiving = false
    private var buffer = IRCBuffer()
    private var generation = UUID()
    public init() {}

    public func connect(host: String, port: Int, useTLS: Bool, fingerprint: String? = nil) {
        disconnect()
        guard (1...65535).contains(port), let port = NWEndpoint.Port(rawValue: UInt16(port)),
              !host.isEmpty, fingerprint == nil || (useTLS && ServerConfiguration.validPin(fingerprint!)) else {
            onStateChange?(.failed(.posix(.EINVAL)))
            return
        }
        tls = useTLS
        let parameters: NWParameters
        if useTLS {
            let options = NWProtocolTLS.Options()
            if let fingerprint {
                sec_protocol_options_set_verify_block(options.securityProtocolOptions, { _, trust, finish in
                    let trust = sec_trust_copy_ref(trust).takeRetainedValue()
                    guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                          let leaf = chain.first else { finish(false); return }
                    let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
                    let policy = SecPolicyCreateBasicX509()
                    guard SecTrustSetPolicies(trust, policy) == errSecSuccess,
                          SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
                          SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
                          SecTrustEvaluateWithError(trust, nil) else { finish(false); return }
                    finish(digest.map { String(format: "%02x", $0) }.joined() == fingerprint)
                }, DispatchQueue.global(qos: .userInitiated))
            }
            parameters = NWParameters(tls: options, tcp: NWProtocolTCP.Options())
        } else { parameters = .tcp }
        let socket = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
        let token = generation
        connection = socket
        socket.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.generation == token else { return }
                self.onStateChange?(state)
                if case .ready = state, self.generation == token, !self.receiving {
                    self.receiving = true
                    self.receive(token)
                }
            }
        }
        socket.start(queue: .main)
    }

    @discardableResult
    public func send(_ line: String) -> Bool {
        guard let connection, IRCWire.valid(line, tls: tls) else { onRejected?(); return false }
        let token = generation
        connection.send(content: Data((line + "\r\n").utf8), completion: .contentProcessed { [weak self] error in
            if error != nil { MainActor.assumeIsolated { self?.closed(token) } }
        })
        return true
    }

    public func disconnect(reason: String = "") {
        generation = UUID()
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        receiving = false
        buffer = IRCBuffer()
        tls = false
    }

    private func closed(_ token: UUID) {
        guard generation == token else { return }
        disconnect()
        onUnexpectedClose?()
    }

    private func receive(_ token: UUID) {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, eof, error in
            MainActor.assumeIsolated {
                guard let self, token == self.generation else { return }
                if let data {
                    var lines = [String]()
                    let valid = self.buffer.consume(data) { lines.append($0) }
                    for line in lines {
                        guard token == self.generation else { return }
                        self.onLine?(line)
                    }
                    if !valid { self.closed(token); return }
                }
                guard token == self.generation else { return }
                if eof || error != nil { self.closed(token) } else { self.receive(token) }
            }
        }
    }
}
