import Darwin
import Foundation

/// Serializes document operations and recovers prepared multi-file imports.
enum StoreAccess {
    struct Update: Codable, Equatable {
        let path: String
        let before: Data?
        let after: Data
    }
    struct Journal: Codable {
        let version: Int
        let updates: [Update]
    }

    static func root(for file: URL) -> URL {
        let parent = file.deletingLastPathComponent()
        return parent.lastPathComponent == "Studies" ? parent.deletingLastPathComponent() : parent
    }

    static func locked<T>(_ root: URL, _ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return try withFileLock(root.appendingPathComponent(".store.lock")) {
            try recoverUnlocked(root)
            return try body()
        }
    }

    static func withFileLock<T>(_ path: URL, _ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(path.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw error() }
        defer { _ = close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw error() }
        return try body()
    }

    static func read(_ file: URL, limit: Int) throws -> Data? {
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if descriptor < 0, errno == ENOENT { return nil }
        guard descriptor >= 0 else { throw error() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw error() }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else { throw StudyStoreError.invalid }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit, data.count == info.st_size else { throw StudyStoreError.invalid }
        return data
    }

    static func atomicWrite(_ data: Data, to file: URL) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent("." + UUID().uuidString)
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw error() }
        defer { _ = unlink(temporary.path) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard rename(temporary.path, file.path) == 0 else { throw error() }
        try syncDirectory(directory)
    }

    static func validPath(_ path: String) -> Bool {
        if path == "Patients.json" { return true }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0] == "Studies" && parts[1].hasSuffix(".json") &&
            StudyStore.validFingerprint(String(parts[1].dropLast(5)))
    }

    /// Caller holds the root lock. Validate everything before preparing the journal.
    static func commitUnlocked(_ updates: [Update], at root: URL) throws {
        guard !updates.isEmpty else { return }
        guard valid(updates) else { throw StudyStoreError.invalid }
        try visit(updates, at: root, phase: .prepare)
        let data = try JSONEncoder().encode(Journal(version: 1, updates: updates))
        guard data.count <= 192 * 1024 * 1024 else { throw StudyStoreError.invalid }
        let journal = root.appendingPathComponent(".PendingImport.json")
        try atomicWrite(data, to: journal)
        try finish(updates, at: root, journal: journal)
    }

    private static func recoverUnlocked(_ root: URL) throws {
        let file = root.appendingPathComponent(".PendingImport.json")
        guard let data = try read(file, limit: 192 * 1024 * 1024) else { return }
        let journal = try JSONDecoder().decode(Journal.self, from: data)
        guard journal.version == 1, valid(journal.updates) else { throw StudyStoreError.invalid }
        // Reject a conflict anywhere in the journal before resuming any writes.
        try visit(journal.updates, at: root, phase: .checkRecovery)
        try finish(journal.updates, at: root, journal: file)
    }

    private static func finish(_ updates: [Update], at root: URL, journal: URL) throws {
        try visit(updates, at: root, phase: .apply)
        guard unlink(journal.path) == 0 else { throw error() }
        try syncDirectory(root)
    }

    private enum Phase { case prepare, checkRecovery, apply }

    // The root lock spans validation, journal preparation, all writes and cleanup.
    // Acquire only one legacy document lock at a time. Recheck under that lock
    // before each replacement so a legacy writer cannot be overwritten silently.
    private static func visit(_ updates: [Update], at root: URL, phase: Phase) throws {
        for update in updates {
            let file = root.appendingPathComponent(update.path)
            try withFileLock(file.appendingPathExtension("lock")) {
                let current = try read(file, limit: 16 * 1024 * 1024)
                guard current == update.before || (phase != .prepare && current == update.after) else {
                    throw StudyStoreError.changed
                }
                // Replay the write even if the bytes match. A crash could have
                // interrupted the directory sync after the previous rename.
                if phase == .apply {
                    try atomicWrite(update.after, to: file)
                }
            }
        }
    }

    private static func valid(_ updates: [Update]) -> Bool {
        !updates.isEmpty && updates.count <= 4097 && Set(updates.map(\.path)).count == updates.count &&
            updates.allSatisfy { validPath($0.path) && $0.after.count <= 16 * 1024 * 1024 &&
                ($0.before?.count ?? 0) <= 16 * 1024 * 1024 } &&
            updates.reduce(0) { $0 + $1.after.count + ($1.before?.count ?? 0) } <= 128 * 1024 * 1024
    }

    private static func syncDirectory(_ directory: URL) throws {
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw error() }
        defer { _ = close(descriptor) }
        guard fsync(descriptor) == 0 else { throw error() }
    }

    private static func error() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
