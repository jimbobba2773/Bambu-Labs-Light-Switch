import Compression
import CryptoKit
import Foundation
import Network
import Security

enum PrintFileError: LocalizedError {
    case message(String)
    case notOnPrinter, unreadable

    var errorDescription: String? {
        switch self {
        case .message(let m): m
        case .notOnPrinter: "The print file isn’t on the printer’s storage."
        case .unreadable: "The print file couldn’t be read."
        }
    }
}

/// curl's exit code, for example 28 when it took too long.
struct CurlError: LocalizedError {
    let code: Int32
    var isMissingFile: Bool { [9, 19, 78].contains(code) }      // folder or file refused by the server
    var errorDescription: String? { "The print file couldn’t be downloaded (curl \(code))." }
}

/// Reads one entry out of a zip archive (a .3mf file is a zip).
struct ZipArchive {
    struct Entry { let name: String; let method: UInt16; let packed: Int; let offset: Int }
    private let data: Data
    let entries: [Entry]

    /// Lists the archive from its central directory. Returns nil if it isn't a readable zip. Zip64 is not supported.
    init?(_ data: Data) {
        let data = data.startIndex == 0 ? data : Data(data)
        self.data = data
        guard data.count >= 22 else { return nil }
        guard let end = Swift.stride(from: data.count - 22, through: max(0, data.count - 22 - 65_535), by: -1)
            .first(where: { Self.u32(data, $0) == 0x0605_4b50 }) else { return nil }
        var at = Int(Self.u32(data, end + 16) ?? 0), list: [Entry] = []
        for _ in 0..<Int(Self.u16(data, end + 10) ?? 0) {
            guard Self.u32(data, at) == 0x0201_4b50,
                  let method = Self.u16(data, at + 10), let packed = Self.u32(data, at + 20), let offset = Self.u32(data, at + 42),
                  let n = Self.u16(data, at + 28), let x = Self.u16(data, at + 30), let c = Self.u16(data, at + 32),
                  at + 46 + Int(n) <= data.count else { return nil }
            list.append(Entry(name: String(decoding: data[(at + 46)..<(at + 46 + Int(n))], as: UTF8.self),
                              method: method, packed: Int(packed), offset: Int(offset)))
            at += 46 + Int(n) + Int(x) + Int(c)
        }
        entries = list
    }

    /// Unpacks an entry piece by piece, so large files never sit in memory whole. Stops with false on damaged data,
    /// or past `limit` unpacked bytes.
    func read(_ e: Entry, limit: Int = 2 << 30, _ body: (UnsafeRawBufferPointer) -> Void) -> Bool {
        guard Self.u32(data, e.offset) == 0x0403_4b50, let n = Self.u16(data, e.offset + 26), let x = Self.u16(data, e.offset + 28) else { return false }
        let start = e.offset + 30 + Int(n) + Int(x)
        guard start + e.packed <= data.count else { return false }
        return data.withUnsafeBytes { all in
            let packed = UnsafeRawBufferPointer(rebasing: all[start..<(start + e.packed)])
            if e.method == 0 { body(packed); return true }
            guard e.method == 8, let source = packed.bindMemory(to: UInt8.self).baseAddress else { return false }
            let size = 1 << 18
            let out = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
            defer { out.deallocate() }
            var s = compression_stream(dst_ptr: out, dst_size: size, src_ptr: source, src_size: packed.count, state: nil)
            guard compression_stream_init(&s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return false }
            defer { compression_stream_destroy(&s) }
            s.src_ptr = source; s.src_size = packed.count
            var total = 0
            while true {
                s.dst_ptr = out; s.dst_size = size
                let status = compression_stream_process(&s, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let got = size - s.dst_size
                total += got
                if got > 0 { body(UnsafeRawBufferPointer(start: out, count: got)) }
                if status == COMPRESSION_STATUS_END { return true }
                if status != COMPRESSION_STATUS_OK || got == 0 || total > limit { return false }
            }
        }
    }

    private static func u16(_ d: Data, _ i: Int) -> UInt16? {
        i >= 0 && i + 2 <= d.count ? UInt16(d[i]) | UInt16(d[i + 1]) << 8 : nil
    }
    private static func u32(_ d: Data, _ i: Int) -> UInt32? {
        guard let lo = u16(d, i), let hi = u16(d, i + 2) else { return nil }
        return UInt32(lo) | UInt32(hi) << 16
    }
}

/// Fetches the file being printed from the printer's own storage (FTPS on port 990, LAN only) and turns it into outlines.
enum PrintFile {
    static let maxBytes = 250 * 1024 * 1024
    nonisolated(unsafe) static var port: UInt16 = 990       // changed only when testing against a local server

    struct Job: Equatable {
        var host: String
        var serial: String
        var accessCode: String
        var name: String            // subtask_name
        var file: String            // gcode_file
    }

    static func load(_ job: Job, port: UInt16 = PrintFile.port) async throws -> PrintModel {
        let key = try await pinnedKey(host: job.host, port: port, serial: job.serial)
        let base = "ftps://\(job.host.contains(":") ? "[\(job.host)]" : job.host):\(port)"
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("BambuLight-\(UUID().uuidString).3mf")
        defer { try? FileManager.default.removeItem(at: temp) }
        /// False when the printer has no such file.
        func download(_ file: String) async throws -> Bool {
            let path = file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file
            do {
                // Slow is fine while printing; a minute without any data is not.
                _ = try await curl(["url": base + path, "output": temp.path, "max-time": "1800", "speed-limit": "1", "speed-time": "60", "max-filesize": "\(maxBytes)"], job, key)
                return true
            } catch let e as CurlError where e.isMissingFile { return false }
        }

        // A P1 can take a minute to list a full folder, so ask for the usual names first.
        var got = false
        for file in likelyFiles(name: job.name, file: job.file) where !got {
            try Task.checkCancellation()
            got = try await download(file)
        }
        if !got {
            var found: String?
            var reached = false
            for folder in ["/cache/", "/", "/model/"] {
                let listing: Data
                do { listing = try await curl(["url": base + folder, "list-only": nil, "max-time": "180"], job, key) }
                catch {
                    try Task.checkCancellation()
                    Log.app.info("Listing \(folder, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                    continue
                }
                reached = true
                let names = String(decoding: listing, as: UTF8.self).split(whereSeparator: \.isNewline).map { String($0) }
                if let n = bestMatch(names, name: job.name, file: job.file) { found = folder + n; break }
            }
            guard reached else { throw PrintFileError.message("The printer’s storage couldn’t be read.") }
            guard let found, try await download(found) else { throw PrintFileError.notOnPrinter }
        }
        try Task.checkCancellation()
        guard let data = try? Data(contentsOf: temp, options: .mappedIfSafe), let model = outlines(in: data, plate: plate(in: job.file)) else {
            throw PrintFileError.unreadable
        }
        return model
    }

    /// Where Bambu Studio and the cloud usually put the file, going by what the printer reports.
    static func likelyFiles(name: String, file: String) -> [String] {
        var names: [String] = []
        let reported = (file as NSString).lastPathComponent
        if reported.lowercased().hasSuffix(".3mf") { names.append(reported) }
        if !name.isEmpty, !name.contains("/") {
            names += name.lowercased().hasSuffix(".3mf") ? [name] : [name + ".gcode.3mf", name + ".3mf"]
        }
        var seen = Set<String>()
        return ["/cache/", "/"].flatMap { folder in names.map { folder + $0 } }.filter { seen.insert($0).inserted }
    }

    /// Plate number from paths like "/data/Metadata/plate_2.gcode".
    static func plate(in file: String) -> Int? {
        guard let r = file.range(of: "plate_", options: .backwards) else { return nil }
        return Int(file[r.upperBound...].prefix { $0.isNumber })
    }

    static func outlines(in data: Data, plate: Int?) -> PrintModel? {
        guard let zip = ZipArchive(data) else { return nil }
        let gcode = zip.entries.filter { $0.name.hasPrefix("Metadata/plate_") && $0.name.hasSuffix(".gcode") }
        guard let entry = gcode.first(where: { $0.name == "Metadata/plate_\(plate ?? 1).gcode" }) ?? (gcode.count == 1 ? gcode[0] : nil) else { return nil }
        var parser = GCodeOutlines()
        guard zip.read(entry, { parser.feed($0) }) else { return nil }
        return parser.finish()
    }

    /// The printer reports the job's name, not always its file name, so compare them without extensions and punctuation.
    static func bestMatch(_ names: [String], name: String, file: String) -> String? {
        func plain(_ s: String) -> String {
            var t = (s as NSString).lastPathComponent.lowercased()
            for ext in [".3mf", ".gcode"] where t.hasSuffix(ext) { t.removeLast(ext.count) }
            return t.filter { $0.isLetter || $0.isNumber }
        }
        let files = names.map { ($0 as NSString).lastPathComponent }.filter { $0.lowercased().hasSuffix(".3mf") }
        let reported = (file as NSString).lastPathComponent
        if let exact = files.first(where: { $0 == reported || $0 == name }) { return exact }
        let wanted = plain(name)
        return wanted.isEmpty ? nil : files.first { plain($0) == wanted }
    }

    // MARK: Transport

    /// State of one certificate check, only touched on its queue.
    private final class Once: @unchecked Sendable { var key: String?; var finished = false }

    /// Connects once to check the printer's pinned certificate, and returns its public key hash. curl is then told to accept
    /// only that key, so the access code is never sent to anything else.
    private static func pinnedKey(host: String, port: UInt16, serial: String) async throws -> String {
        let queue = DispatchQueue(label: "ftps-pin")
        return try await withCheckedThrowingContinuation { done in
            let once = Once()
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
                let t = sec_trust_copy_ref(trust).takeRetainedValue()
                guard let leaf = (SecTrustCopyCertificateChain(t) as? [SecCertificate])?.first else { complete(false); return }
                let der = SecCertificateCopyData(leaf) as Data
                let print = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
                guard CertPins.check(serial, print), let spki = publicKeyInfo(der) else { complete(false); return }
                once.key = Data(SHA256.hash(data: spki)).base64EncodedString()
                complete(true)
            }, queue)
            let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: tls))
            @Sendable func finish(_ r: Result<String, Error>) {
                guard !once.finished else { return }
                once.finished = true; c.cancel(); done.resume(with: r)
            }
            let failed = PrintFileError.message("The printer’s storage couldn’t be reached.")
            c.stateUpdateHandler = { s in
                switch s {
                case .ready: finish(once.key.map { .success($0) } ?? .failure(failed))
                case .failed, .waiting, .cancelled: finish(.failure(failed))
                default: break
                }
            }
            c.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 10) { finish(.failure(failed)) }
        }
    }

    /// The SubjectPublicKeyInfo bytes of an X.509 certificate.
    static func publicKeyInfo(_ der: Data) -> Data? {
        let d = [UInt8](der)
        /// Header at `i`: where the content starts and where the element ends.
        func element(_ i: Int) -> (body: Int, end: Int)? {
            guard i >= 0, i + 2 <= d.count else { return nil }
            var length = Int(d[i + 1]), body = i + 2
            if length & 0x80 != 0 {
                let n = length & 0x7F
                guard n >= 1, n <= 4, body + n <= d.count else { return nil }
                length = d[body..<(body + n)].reduce(0) { $0 << 8 | Int($1) }
                body += n
            }
            return body + length <= d.count ? (body, body + length) : nil
        }
        guard let certificate = element(0), let tbs = element(certificate.body) else { return nil }
        var i = tbs.body
        if i < d.count, d[i] == 0xA0 { guard let version = element(i) else { return nil }; i = version.end }
        for _ in 0..<5 { guard let e = element(i) else { return nil }; i = e.end }     // serial, algorithm, issuer, validity, subject
        guard let key = element(i), d[i] == 0x30 else { return nil }
        return Data(d[i..<key.end])
    }

    /// Runs the system's curl. Options go through standard input, so the access code never shows in the process list.
    private static func curl(_ options: [String: String?], _ job: Job, _ key: String) async throws -> Data {
        func quoted(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .filter { !$0.isNewline } + "\""
        }
        var all = options
        all["user"] = "bblp:" + job.accessCode
        all["pinnedpubkey"] = "sha256//" + key
        let flags = ["insecure", "silent", "fail", "ssl-reqd", "globoff"]      // "insecure" skips the CA check only; the key above is still enforced
        let config = flags.joined(separator: "\n") + "\n" + all.map { k, v in v.map { "\(k) = \(quoted($0))" } ?? k }.joined(separator: "\n") + "\n"

        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-q", "--connect-timeout", "30", "-K", "-"]
        p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data, Error>) in
                DispatchQueue.global(qos: .utility).async {
                    do {
                        try p.run()
                        input.fileHandleForWriting.write(Data(config.utf8))
                        try? input.fileHandleForWriting.close()
                        let data = output.fileHandleForReading.readDataToEndOfFile()
                        p.waitUntilExit()
                        if p.terminationStatus == 0 { done.resume(returning: data) }
                        else { done.resume(throwing: CurlError(code: p.terminationStatus)) }
                    } catch { done.resume(throwing: error) }
                }
            }
        } onCancel: { if p.isRunning { p.terminate() } }
    }
}
