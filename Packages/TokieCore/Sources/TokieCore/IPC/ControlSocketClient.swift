import Foundation

/// Client for `helper.sock`. Blocking; call from a background task.
public struct ControlSocketClient: Sendable {
    public let path: String
    public var timeout: TimeInterval

    public init(path: String = TokiePaths.socketURL.path, timeout: TimeInterval = 3) {
        self.path = path
        self.timeout = timeout
    }

    public func send(_ request: ControlRequest) throws -> ControlResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlError.io("socket() failed") }
        defer { close(fd) }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw ControlError.io("Socket path too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, len) }
        }
        guard rc == 0 else { throw ControlError.notRunning }

        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A)
        let written = payload.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard written == payload.count else { throw ControlError.io("write failed") }

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(chunk, count: n)
            if chunk[n - 1] == 0x0A { break }
        }
        guard !buffer.isEmpty else { throw ControlError.io("No reply from TokieHelper") }
        return try JSONDecoder().decode(ControlResponse.self, from: buffer)
    }

    public func call<T: Decodable>(_ cmd: String, _ args: [String: String] = [:], as: T.Type) throws -> T {
        try send(ControlRequest(cmd, args)).decode(T.self)
    }

    public func status() throws -> HelperStatus { try call("ping", as: HelperStatus.self) }

    /// Async wrapper that runs the blocking call off the caller's executor.
    public func callAsync<T: Decodable & Sendable>(_ cmd: String, _ args: [String: String] = [:], as: T.Type) async throws -> T {
        let client = self
        return try await Task.detached { try client.call(cmd, args, as: T.self) }.value
    }
}
