import Foundation

/// Lightweight Unix domain socket server so `roostctl` can query and dispatch commands.
final class IPCServer {
    static let socketPath = "/tmp/roost.sock"

    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let handler: (String) -> String

    init(handler: @escaping (String) -> String) {
        self.handler = handler
    }

    func start() {
        unlink(Self.socketPath)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Self.socketPath.utf8CString
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dest in
                for i in 0..<min(pathBytes.count, 103) { dest[i] = pathBytes[i] }
            }
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        guard withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) } }) == 0,
              listen(fd, 8) == 0 else {
            close(fd); fd = -1; return
        }

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        src.setEventHandler { [weak self] in self?.acceptClient() }
        src.resume()
        source = src
    }

    func stop() {
        source?.cancel()
        source = nil
        if fd >= 0 { close(fd); fd = -1 }
        unlink(Self.socketPath)
    }

    private func acceptClient() {
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }
        defer { close(client) }
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(client, &buf, buf.count)
        guard n > 0, let command = String(bytes: buf[0..<n], encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        let reply = handler(command) + "\n"
        _ = reply.withCString { write(client, $0, strlen($0)) }
    }
}
