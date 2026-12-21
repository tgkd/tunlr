import Foundation

enum KnownHostsStoreError: Error, Equatable, LocalizedError {
    case storeUnreadable
    case storeUnwritable

    var errorDescription: String? {
        switch self {
        case .storeUnreadable:
            return "The known hosts file could not be read. Host verification is blocked until it is repaired or removed."
        case .storeUnwritable:
            return "The known hosts file could not be saved. Your change was not applied."
        }
    }
}

actor KnownHostsStore {
    private let fileURL: URL

    init(directory: URL? = nil) throws {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("DivineMarssh", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("known_hosts.json")
        self.fileURL = url
        Self.excludeFromBackup(url: url)
    }

    private static func loadFromDisk(url: URL) -> Result<[SSHHostKey], Error> {
        do {
            let data = try Data(contentsOf: url)
            return .success(try JSONDecoder().decode([SSHHostKey].self, from: data))
        } catch {
            return isFileMissing(error) ? .success([]) : .failure(error)
        }
    }

    private static func isFileMissing(_ error: Error) -> Bool {
        let nsError = error as NSError
        switch nsError.domain {
        case NSCocoaErrorDomain:
            return nsError.code == NSFileNoSuchFileError || nsError.code == NSFileReadNoSuchFileError
        case NSPOSIXErrorDomain:
            return nsError.code == Int(ENOENT)
        default:
            return false
        }
    }

    private func loadFromDisk() throws -> [SSHHostKey] {
        switch Self.loadFromDisk(url: fileURL) {
        case .success(let keys):
            return keys
        case .failure:
            throw KnownHostsStoreError.storeUnreadable
        }
    }

    private func saveToDisk(_ keys: [SSHHostKey]) throws {
        do {
            let data = try JSONEncoder().encode(keys)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw KnownHostsStoreError.storeUnwritable
        }
        Self.excludeFromBackup(url: fileURL)
    }

    private static func excludeFromBackup(url: URL) {
        var resourceURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? resourceURL.setResourceValues(values)
    }

    static func canonicalHostname(_ hostname: String) -> String {
        var canonical = hostname.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while canonical.hasSuffix(".") {
            canonical.removeLast()
        }
        if canonical.hasPrefix("["), canonical.hasSuffix("]") {
            canonical = String(canonical.dropFirst().dropLast())
        }
        return canonical
    }

    // MARK: - Query

    func lookup(hostname: String, port: UInt16, keyType: String) throws -> SSHHostKey? {
        let hostKeys = try loadFromDisk()
        let target = Self.canonicalHostname(hostname)
        return hostKeys.first {
            Self.canonicalHostname($0.hostname) == target && $0.port == port && $0.keyType == keyType
        }
    }

    /// All pinned keys for a host/port, across every key type. Used to pin per
    /// host rather than per (host, type), so a server presenting a different
    /// host-key algorithm than the one stored cannot bypass verification.
    func lookupAll(hostname: String, port: UInt16) throws -> [SSHHostKey] {
        let hostKeys = try loadFromDisk()
        let target = Self.canonicalHostname(hostname)
        return hostKeys.filter { Self.canonicalHostname($0.hostname) == target && $0.port == port }
    }

    func allHostKeys() throws -> [SSHHostKey] {
        try loadFromDisk()
    }

    // MARK: - Mutate

    func trust(hostKey: SSHHostKey) throws {
        let hostKeys = try loadFromDisk()
        let canonical = SSHHostKey(
            hostname: Self.canonicalHostname(hostKey.hostname),
            port: hostKey.port,
            keyType: hostKey.keyType,
            publicKeyData: hostKey.publicKeyData,
            fingerprint: hostKey.fingerprint,
            firstSeenDate: hostKey.firstSeenDate
        )
        var updated = hostKeys
        updated.removeAll {
            Self.canonicalHostname($0.hostname) == canonical.hostname
                && $0.port == canonical.port
                && $0.keyType == canonical.keyType
        }
        updated.append(canonical)
        try saveToDisk(updated)
    }

    func revoke(hostname: String, port: UInt16) throws {
        let hostKeys = try loadFromDisk()
        let target = Self.canonicalHostname(hostname)
        var updated = hostKeys
        updated.removeAll { Self.canonicalHostname($0.hostname) == target && $0.port == port }
        try saveToDisk(updated)
    }
}
