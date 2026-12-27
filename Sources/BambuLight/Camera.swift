import Foundation
import Network
import AppKit

/// P1/A1-series live view: JPEG frames over TLS on port 6000 (needs "LAN mode liveview" enabled on the printer).
enum CameraProtocol {
    static let port: UInt16 = 6000
    static let headerSize = 16
    static let maxFrameSize = 8 * 1024 * 1024

    /// 80-byte login packet: 0x40, 0x3000, 0, 0, then username and access code in 32-byte zero-padded fields.
    static func authPacket(user: String, accessCode: String) -> Data {
        func le(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * UInt32($0))) & 0xFF) } }
        func field(_ s: String) -> [UInt8] { Array((Array(s.utf8) + Array(repeating: 0, count: 32)).prefix(32)) }
        return Data(le(0x40) + le(0x3000) + le(0) + le(0) + field(user) + field(accessCode))
    }
}

/// Splits the camera byte stream into JPEG frames. Each frame is a 16-byte header (payload size as little-endian UInt32 first) plus the JPEG.
struct CameraFrameParser {
    private var buffer = [UInt8]()

    /// Feeds bytes; returns every complete JPEG and whether the stream is corrupt (bad size or not a JPEG).
    mutating func append(_ data: Data) -> (frames: [Data], malformed: Bool) {
        buffer.append(contentsOf: data)
        var frames: [Data] = []
        while buffer.count >= CameraProtocol.headerSize {
            let size = Int(buffer[0]) | Int(buffer[1]) << 8 | Int(buffer[2]) << 16 | Int(buffer[3]) << 24
            guard size >= 4, size <= CameraProtocol.maxFrameSize else { buffer.removeAll(); return (frames, true) }
            let total = CameraProtocol.headerSize + size
            guard buffer.count >= total else { break }
            let jpeg = Array(buffer[CameraProtocol.headerSize..<total])
            guard jpeg[0] == 0xFF, jpeg[1] == 0xD8 else { buffer.removeAll(); return (frames, true) }
            frames.append(Data(jpeg))
            buffer.removeFirst(total)
        }
        return (frames, false)
    }
}

final class CameraClient {
    var onFrame: ((Data) -> Void)?
    var onState: ((String) -> Void)?

    private let queue = DispatchQueue(label: "camera")
    private var conn: NWConnection?
    private var parser = CameraFrameParser()
    private var pinFailed = false

    func start(host: String, accessCode: String, pin: @escaping (String) -> Bool) {
        queue.async {
            self.doStop()
            self.parser = CameraFrameParser()
            self.pinFailed = false
            let tls = TLSSupport.selfSigned(queue: self.queue, pin: pin) { [weak self] in self?.pinFailed = true }
            let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: CameraProtocol.port)!, using: NWParameters(tls: tls))
            self.conn = c
            c.stateUpdateHandler = { [weak self, weak c] state in
                guard let self, let c, c === self.conn else { return }
                switch state {
                case .ready:
                    c.send(content: CameraProtocol.authPacket(user: "bblp", accessCode: accessCode), completion: .contentProcessed { _ in })
                    self.receive(c)
                case .failed(let e):
                    self.onState?(self.pinFailed ? CameraViewModel.pinMessage : "Camera unavailable: \(e.localizedDescription)")
                case .waiting(let e): self.onState?("Camera unreachable: \(e.localizedDescription)")
                default: break
                }
            }
            c.start(queue: self.queue)
        }
    }

    func stop() { queue.async { self.doStop() } }

    private func doStop() {
        let c = conn; conn = nil
        c?.cancel()
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self, weak c] data, _, done, error in
            guard let self, let c, c === self.conn else { return }
            if let data {
                let r = self.parser.append(data)
                if let last = r.frames.last { self.onFrame?(last) }   // only the newest frame matters
                if r.malformed { self.doStop(); self.onState?("Camera stream error"); return }
            }
            if error != nil || done { self.doStop(); self.onState?("Camera disconnected"); return }
            self.receive(c)
        }
    }
}

/// Where to reach the printer on the local network, for the camera and its storage.
struct LocalTarget {
    let host: String, accessCode: String, serial: String
}

/// Keeps the picture coming for as long as it is watched, reconnecting when the stream fails or freezes.
@MainActor
final class CameraViewModel: ObservableObject {
    enum Status: Equatable {
        case connecting, live
        case trouble(String)
    }

    /// The newest frame. It stays up while reconnecting, when `status` says it is no longer live.
    @Published private(set) var image: NSImage?
    @Published private(set) var status = Status.connecting

    private let client = CameraClient()
    private var lastSign = Date()
    private var failure: String?
    nonisolated static let pinMessage = "Certificate changed — printer identity doesn't match"

    init() {
        client.onFrame = { [weak self] data in
            guard let img = NSImage(data: data) else { return }
            Task { @MainActor in
                guard let self, self.watching else { return }
                self.image = img; self.lastSign = Date()
                if self.status != .live { self.status = .live }
            }
        }
        client.onState = { [weak self] s in
            Task { @MainActor in self?.failure = s }
        }
    }

    private var watching = false

    /// Runs until the surrounding task is cancelled.
    func watch(patience: TimeInterval = 15, _ locate: () async throws -> LocalTarget) async {
        watching = true
        status = .connecting
        defer { watching = false; client.stop() }
        var attempt = 0
        while !Task.isCancelled {
            failure = nil
            lastSign = Date()
            do {
                let t = try await locate()
                if Task.isCancelled { return }
                lastSign = Date()
                client.start(host: t.host, accessCode: t.accessCode) { CertPins.check(t.serial, $0) }
            } catch {
                if Task.isCancelled { return }
                failure = error.localizedDescription
            }
            while failure == nil, Date().timeIntervalSince(lastSign) < patience {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
                if status == .live { attempt = 0 }
            }
            client.stop()
            let wasLive = status == .live
            status = .trouble(failure ?? (wasLive ? "The picture stopped" : "No video. Enable LAN mode liveview on the printer (Settings → General)."))
            if failure == Self.pinMessage { return }      // trying again can't help, and shouldn't
            try? await Task.sleep(nanoseconds: UInt64(Self.retryDelay(attempt) * 1_000_000_000))
            attempt += 1
        }
    }

    nonisolated static func retryDelay(_ attempt: Int) -> Double { min(30, 3 * pow(2, Double(min(attempt, 4)))) }
}
