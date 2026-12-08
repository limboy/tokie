import Foundation
import TokieCore

/// `helper.sock` server: 0600 permissions, same-UID peers only, versioned JSON lines (§5.7.2).
public final class ControlSocketServer: @unchecked Sendable {
    public typealias Handler = @Sendable (ControlRequest) -> ControlResponse

    let path: String
    let handler: Handler
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "com.tokie.helper.control", attributes: .concurrent)

    public init(path: String = TokiePaths.socketURL.path, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    public func start() throws {
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlError.io("socket() failed") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let old = umask(0o077)
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) } }
        umask(old)
        guard rc == 0 else { close(fd); throw ControlError.io("bind() failed: \(String(cString: strerror(errno)))") }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else { close(fd); throw ControlError.io("listen() failed") }
        listenFD = fd

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.accept() }
        src.resume()
        source = src
    }

    public func stop() {
        source?.cancel()
        if listenFD >= 0 { close(listenFD) }
        unlink(path)
    }

    private func accept() {
        let client = Darwin.accept(listenFD, nil, nil)
        guard client >= 0 else { return }
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else { close(client); return }
        var one: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        queue.async { [handler] in
            defer { close(client) }
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 16 * 1024)
            while buffer.count < 1_000_000 {
                let n = read(client, &chunk, chunk.count)
                if n <= 0 { break }
                buffer.append(chunk, count: n)
                if chunk[n - 1] == 0x0A { break }
            }
            let response: ControlResponse
            if let req = try? JSONDecoder().decode(ControlRequest.self, from: buffer) {
                response = req.v > ControlProtocol.version ? .failure("Protocol v\(req.v) is newer than this helper (v\(ControlProtocol.version)).") : handler(req)
            } else {
                response = .failure("Malformed request")
            }
            var out = (try? JSONEncoder().encode(response)) ?? Data()
            out.append(0x0A)
            _ = out.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
        }
    }
}
