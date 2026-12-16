import Darwin
import Foundation

public enum PrivateFileError: LocalizedError, Sendable {
    case openFailed(Int32)
    case writeFailed(Int32)
    case renameFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let code):
            return "Could not create private file (errno \(code))."
        case .writeFailed(let code):
            return "Could not write private file (errno \(code))."
        case .renameFailed(let code):
            return "Could not replace private file (errno \(code))."
        }
    }
}

public enum DictateStoragePaths {
    public static var applicationSupportDirectory: URL {
        let base =
            FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Dictate", isDirectory: true)
    }
}

public enum PrivateFileWriter {
    /// Creates `directory` if needed and enforces `0700` owner-only permissions.
    public static func ensurePrivateDirectory(at directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: directory.path(percentEncoded: false)
        )
    }

    /// Writes `data` atomically to `fileURL` without a world-readable TOCTOU window:
    /// the sibling temporary file is created directly with `0600` and `O_NOFOLLOW`, then renamed into place.
    public static func writeAtomically(_ data: Data, to fileURL: URL) throws {
        let directory = fileURL.deletingLastPathComponent()
        try ensurePrivateDirectory(at: directory)

        let tempURL = directory.appendingPathComponent(
            ".\(fileURL.lastPathComponent).\(UUID().uuidString).tmp",
            isDirectory: false
        )
        let tempPath = tempURL.path(percentEncoded: false)
        let targetPath = fileURL.path(percentEncoded: false)

        let fd = Darwin.open(tempPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else {
            throw PrivateFileError.openFailed(errno)
        }

        var succeeded = false
        defer {
            _ = Darwin.close(fd)
            if !succeeded {
                _ = Darwin.unlink(tempPath)
            }
        }

        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return
            }
            var totalWritten = 0
            while totalWritten < rawBuffer.count {
                let written = Darwin.write(
                    fd,
                    baseAddress.advanced(by: totalWritten),
                    rawBuffer.count - totalWritten
                )
                if written < 0 {
                    if errno == EINTR {
                        continue
                    }
                    throw PrivateFileError.writeFailed(errno)
                }
                totalWritten += written
            }
        }

        guard Darwin.rename(tempPath, targetPath) == 0 else {
            throw PrivateFileError.renameFailed(errno)
        }
        succeeded = true
    }
}

public enum SecureMemory {
    /// Overwrites an audio sample buffer with zeros before releasing it.
    public static func zero(_ samples: inout [Float]) {
        guard !samples.isEmpty else {
            return
        }
        samples.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress, buffer.count > 0 else {
                return
            }
            _ = memset_s(baseAddress, buffer.count, 0, buffer.count)
        }
        samples.removeAll(keepingCapacity: false)
    }
}
