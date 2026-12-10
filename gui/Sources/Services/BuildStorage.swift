import Darwin
import Foundation
import os

struct BuildStorage {
    enum Problem {
        case unavailable
        case readOnly
        case insufficient
    }

    let availableBytes: Int64?
    let problem: Problem?

    private static let logger = Logger(subsystem: "org.nxnative.launcher", category: "BuildStorage")

    init(_ directory: URL, role: String, requiredBytes: Int64? = nil) {
        let parent = Self.existingDirectory(for: directory)
        var stats = statfs()
        if let parent, statfs(parent.path, &stats) == 0, stats.f_bsize > 0 {
            let bytes = Self.bytes(blocks: stats.f_bavail, blockSize: stats.f_bsize)
            availableBytes = bytes
            if stats.f_flags & UInt32(MNT_RDONLY) != 0 {
                problem = .readOnly
            } else if !FileManager.default.isWritableFile(atPath: parent.path) {
                problem = .unavailable
            } else if let requiredBytes, bytes < requiredBytes {
                problem = .insufficient
            } else {
                problem = nil
            }
        } else {
            availableBytes = nil
            problem = .unavailable
        }

        let type = Self.string(in: stats.f_fstypename)
        let resolved = parent?.path ?? "unavailable"
        let available = availableBytes.map(String.init) ?? "unavailable"
        let required = requiredBytes.map(String.init) ?? "determined by conversion engine"
        let status = problem.map { String(describing: $0) } ?? "ready"
        Self.logger.debug("\(role, privacy: .public) requested=\(directory.path, privacy: .private) resolved=\(resolved, privacy: .private) availableBytes=\(available, privacy: .public) requiredBytes=\(required, privacy: .public) method=statfs type=\(type, privacy: .public) status=\(status, privacy: .public)")
    }

    // Darwin's statvfs ABI has 32-bit block counts even on arm64.
    static func bytes(blocks: UInt64, blockSize: UInt32) -> Int64 {
        let (bytes, overflow) = blocks.multipliedReportingOverflow(by: UInt64(blockSize))
        return overflow ? Int64.max : Int64(clamping: bytes)
    }

    static func isParentVolumeMounted(for directory: URL) -> Bool {
        let components = directory.standardizedFileURL.pathComponents
        guard components.count >= 3, components[1] == "Volumes" else { return true }
        let mount = URL(fileURLWithPath: "/Volumes", isDirectory: true)
            .appendingPathComponent(components[2], isDirectory: true)
        var stats = statfs()
        // An empty mount directory may still exist after the volume goes away.
        return statfs(mount.path, &stats) == 0
            && string(in: stats.f_mntonname) == mount.resolvingSymlinksInPath().path
    }

    private static func existingDirectory(for directory: URL) -> URL? {
        var current = directory.standardizedFileURL
        guard isParentVolumeMounted(for: current) else { return nil }
        var info = stat()
        while stat(current.path, &info) != 0 {
            // Only walk past missing directories. A broken symlink or an inaccessible
            // directory must fail instead of using the free space on its parent.
            guard errno == ENOENT, current.path != "/",
                  lstat(current.path, &info) != 0, errno == ENOENT else { return nil }
            current.deleteLastPathComponent()
        }
        guard info.st_mode & S_IFMT == S_IFDIR else { return nil }
        let resolved = current.resolvingSymlinksInPath()
        return isParentVolumeMounted(for: resolved) ? resolved : nil
    }

    private static func string<T>(in cString: T) -> String {
        withUnsafeBytes(of: cString) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
