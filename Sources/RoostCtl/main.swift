import Foundation

let args = Array(CommandLine.arguments.dropFirst())
guard !args.isEmpty else {
    fputs("Usage: roostctl <command> [args...]\nExamples:\n  roostctl workspace 2\n  roostctl cyclelayout\n  roostctl togglespecialworkspace\n  roostctl windows\n  roostctl workspaces\n", stderr)
    exit(1)
}

let socketPath = "/tmp/roost.sock"
let fd = socket(AF_UNIX, SOCK_STREAM, 0)
guard fd >= 0 else { fputs("roostctl: could not create socket\n", stderr); exit(1) }
defer { close(fd) }

var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
let pathBytes = socketPath.utf8CString
withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
    ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dest in
        for i in 0..<min(pathBytes.count, 103) { dest[i] = pathBytes[i] }
    }
}
let len = socklen_t(MemoryLayout<sockaddr_un>.size)
guard withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, len) } }) == 0 else {
    fputs("roostctl: Roost is not running (could not connect to \(socketPath))\n", stderr)
    exit(1)
}

let payload = args.joined(separator: " ") + "\n"
_ = payload.withCString { write(fd, $0, strlen($0)) }
var buf = [UInt8](repeating: 0, count: 65536)
let n = read(fd, &buf, buf.count)
if n > 0, let reply = String(bytes: buf[0..<n], encoding: .utf8) {
    print(reply, terminator: "")
}
