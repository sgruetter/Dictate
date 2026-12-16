import Foundation

public struct ModelStorageLayout: Sendable {
    public let rootDirectory: URL

    public init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            self.rootDirectory = DictateStoragePaths.applicationSupportDirectory
                .appendingPathComponent("Models", isDirectory: true)
        }
    }

    public var parakeetRootDirectory: URL {
        rootDirectory.appendingPathComponent("parakeet", isDirectory: true)
    }

    public var whisperRootDirectory: URL {
        rootDirectory.appendingPathComponent("whisper", isDirectory: true)
    }

    public func parakeetModelDirectory(for variant: ParakeetModelVariant) -> URL {
        switch variant {
        case .v3:
            return parakeetRootDirectory.appendingPathComponent("parakeet-tdt-0.6b-v3-coreml", isDirectory: true)
        case .v2:
            return parakeetRootDirectory.appendingPathComponent("parakeet-tdt-0.6b-v2-coreml", isDirectory: true)
        }
    }

    /// Returns `true` only for safe single-component Whisper variant identifiers.
    public static func isValidVariantName(_ variant: String) -> Bool {
        guard !variant.isEmpty, !variant.hasPrefix("."), !variant.contains("..") else {
            return false
        }
        for scalar in variant.unicodeScalars {
            let isASCIIAlphaNum =
                (scalar >= "a" && scalar <= "z")
                || (scalar >= "A" && scalar <= "Z")
                || (scalar >= "0" && scalar <= "9")
            let isSafePunctuation = scalar == "." || scalar == "_" || scalar == "-"
            guard isASCIIAlphaNum || isSafePunctuation else {
                return false
            }
        }
        return true
    }

    public func whisperModelFolder(for variant: String) -> URL? {
        guard Self.isValidVariantName(variant) else {
            return nil
        }
        return
            whisperRootDirectory
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("argmaxinc", isDirectory: true)
            .appendingPathComponent("whisperkit-coreml", isDirectory: true)
            .appendingPathComponent("openai_whisper-\(variant)", isDirectory: true)
    }

    /// Verifies that `directory` is strictly inside `rootDirectory` after resolving symlinks
    /// and that neither `directory` nor its parent directories inside `rootDirectory` are symlinks.
    public func isContainedModelDirectory(_ directory: URL) -> Bool {
        let canonicalRoot = rootDirectory.resolvingSymlinksInPath().standardizedFileURL
        let canonicalTarget = directory.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = canonicalRoot.path(percentEncoded: false)
        let targetPath = canonicalTarget.path(percentEncoded: false)
        let requiredPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard targetPath.hasPrefix(requiredPrefix), targetPath.count > requiredPrefix.count else {
            return false
        }

        // Reject symlinks on the target or any intermediate component below rootDirectory.
        var cursor = directory.standardizedFileURL
        let rawRootPath = rootDirectory.standardizedFileURL.path(percentEncoded: false)
        while cursor.path(percentEncoded: false) != rawRootPath {
            if let values = try? cursor.resourceValues(forKeys: [.isSymbolicLinkKey]),
                values.isSymbolicLink == true
            {
                return false
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path(percentEncoded: false) == cursor.path(percentEncoded: false) {
                break
            }
            cursor = parent
        }
        return true
    }
}
