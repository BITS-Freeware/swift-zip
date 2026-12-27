import Foundation

/// Helpers for extracting ZIP entries safely.
///
/// Extraction refuses absolute paths, `..` components, backslash tricks, and
/// symlinks that point out of the target directory, and reports them rather
/// than writing them.
public enum ZipExtraction {
    /// A name that tries to escape the target directory.
    public enum PathEscapeError: Error, CustomStringConvertible {
        case absolutePath(String)
        case parentReference(String)
        case backslash(String)
        case symlinkOutside(String)

        public var description: String {
            switch self {
            case .absolutePath(let name): return "absolute path: \(name)"
            case .parentReference(let name): return "parent reference: \(name)"
            case .backslash(let name): return "backslash in name: \(name)"
            case .symlinkOutside(let name): return "symlink points outside the target: \(name)"
            }
        }
    }

    /// Check a name for path-escape tricks. Throws `PathEscapeError` when
    /// the name is dangerous.
    public static func checkName(_ name: String) throws {
        // Absolute paths.
        if name.hasPrefix("/") || name.hasPrefix("\\") {
            throw PathEscapeError.absolutePath(name)
        }
        // Backslash tricks: a backslash is a path separator on some systems.
        if name.contains("\\") {
            throw PathEscapeError.backslash(name)
        }
        // Parent references: any component that is "..".
        let components = name.split(separator: Character("/"), omittingEmptySubsequences: true)
        for component in components {
            if component == ".." {
                throw PathEscapeError.parentReference(name)
            }
        }
        // A name that is just "." or empty is also suspicious.
        if name == "." || name.isEmpty {
            throw PathEscapeError.parentReference(name)
        }
    }

    /// Resolve a name against a target directory and check that the result
    /// stays inside. Returns the resolved path.
    public static func resolve(_ name: String, target: URL) throws -> URL {
        try checkName(name)
        let resolved = target.appendingPathComponent(name).standardized
        // Check that the resolved path is still under the target.
        let targetPath = target.standardized.path
        let resolvedPath = resolved.path
        guard resolvedPath.hasPrefix(targetPath) else {
            throw PathEscapeError.symlinkOutside(name)
        }
        return resolved
    }

    /// Check whether an entry is a symlink (Unix mode in the external
    /// attributes' high 16 bits, with the symlink bit 0xA000 set).
    public static func isSymlink(_ entry: ZipEntry) -> Bool {
        let unixMode = entry.externalAttributes >> 16
        return (unixMode & 0xF000) == 0xA000
    }

    /// Check a symlink's target for path-escape tricks. The target is the
    /// symlink's data (the path it points to).
    public static func checkSymlinkTarget(_ target: String, from name: String) throws {
        // A symlink that points outside the target directory.
        if target.hasPrefix("/") || target.hasPrefix("\\") {
            throw PathEscapeError.symlinkOutside(name)
        }
        if target.contains("\\") {
            throw PathEscapeError.symlinkOutside(name)
        }
        let components = target.split(separator: Character("/"), omittingEmptySubsequences: true)
        for component in components {
            if component == ".." {
                throw PathEscapeError.symlinkOutside(name)
            }
        }
    }
}
