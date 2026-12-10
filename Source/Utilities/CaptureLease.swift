import Darwin
import Foundation

final class CaptureLease {
    private let descriptor: Int32

    init(database: URL) throws {
        let folder = database.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("capture.lock").path
        let opened = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard opened >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

        var file = stat()
        guard fstat(opened, &file) == 0, file.st_mode & S_IFMT == S_IFREG, file.st_uid == geteuid() else {
            close(opened)
            throw POSIXError(.EACCES)
        }
        guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            close(opened)
            throw POSIXError(error)
        }
        descriptor = opened
    }

    deinit { close(descriptor) }
}

struct RunningMonitorCopy {
    let pid: pid_t
    let bundle: Bundle

    static func currentUserCopies(matching identifier: String) -> [Self] {
        let filter = UInt32(PROC_UID_ONLY)
        let user = UInt32(geteuid())
        let estimate = proc_listpids(filter, user, nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) / MemoryLayout<pid_t>.stride + 128)
        let copied = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(filter, user, buffer.baseAddress, Int32(buffer.count))
        }
        guard copied > 0 else { return [] }
        let count = min(pids.count, Int(copied) / MemoryLayout<pid_t>.stride)
        var bytes = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var found: [Self] = []
        for pid in pids.prefix(count) where pid > 0 && pid != getpid() {
            let length = bytes.withUnsafeMutableBytes {
                proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
            }
            guard length > 0 else { continue }
            let path = String(cString: bytes)
            // Match the stable bundle identifier and the declared binary, including older product names.
            let executable = URL(fileURLWithPath: path)
            let executableFolder = executable.deletingLastPathComponent()
            let contents = executableFolder.deletingLastPathComponent()
            guard executableFolder.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents",
                  contents.deletingLastPathComponent().pathExtension.lowercased() == "app",
                  let bundle = Bundle(url: contents.deletingLastPathComponent()),
                  bundle.bundleIdentifier == identifier,
                  bundle.executableURL?.resolvingSymlinksInPath() == executable.resolvingSymlinksInPath() else { continue }
            found.append(Self(pid: pid, bundle: bundle))
        }
        return found
    }
}
