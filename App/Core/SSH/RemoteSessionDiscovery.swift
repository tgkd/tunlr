import Foundation

struct RemoteSessionDiscovery: Sendable {
    let backends: [any RemoteSessionBackend]

    let sources: [any RemoteWindowSource]

    init(
        backends: [any RemoteSessionBackend] = RemoteSessionBackends.all,
        sources: [any RemoteWindowSource] = [KittyWindowSource()]
    ) {
        self.backends = backends
        self.sources = sources
    }

    func discover(using runner: any RemoteCommandRunning) async -> [RemoteSessionEntry] {
        async let windows = discoverWindows(using: runner)
        let results = await withTaskGroup(of: (Int, [RemoteSessionEntry]).self) { group in
            for (index, backend) in backends.enumerated() {
                group.addTask {
                    (index, await Self.entries(from: backend, using: runner))
                }
            }
            var collected: [Int: [RemoteSessionEntry]] = [:]
            for await (index, entries) in group {
                collected[index] = entries
            }
            return collected
        }
        let entries = results.keys.sorted().flatMap { index in
            (results[index] ?? []).sorted(by: Self.nameOrder)
        }
        return Self.merge(entries, windows: await windows)
    }

    private func discoverWindows(using runner: any RemoteCommandRunning) async -> [KittyWindow] {
        await withTaskGroup(of: [KittyWindow].self) { group in
            for source in sources {
                group.addTask {
                    guard let result = try? await runner.runCommand(source.listCommand),
                          !result.stdout.isEmpty else { return [] }
                    return source.parse(listOutput: result.standardOutput)
                }
            }
            var windows: [KittyWindow] = []
            for await matches in group {
                windows += matches
            }
            return windows
        }
    }

    private static func merge(_ entries: [RemoteSessionEntry], windows: [KittyWindow]) -> [RemoteSessionEntry] {
        guard !windows.isEmpty else { return entries }
        var joined: Set<String> = []
        var rows: [RemoteSessionEntry] = []
        for window in windows {
            guard let entry = entries.first(where: {
                $0.backend == window.backend && $0.targetID == window.targetID
            }) else { continue }
            joined.insert(entry.id)
            var detail = "\(entry.backend.displayName) \(entry.name)"
            if let session = window.sessionName {
                detail += " · \(session)"
            }
            rows.append(RemoteSessionEntry(
                backend: entry.backend,
                targetID: entry.targetID,
                name: entry.name,
                detail: detail,
                attachCommand: entry.attachCommand,
                kittyWindow: window
            ))
        }
        rows.sort {
            let comparison = $0.displayTitle.localizedStandardCompare($1.displayTitle)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
        return entries.filter { !joined.contains($0.id) } + rows
    }

    private static func entries(from backend: any RemoteSessionBackend, using runner: any RemoteCommandRunning) async -> [RemoteSessionEntry] {
        guard let result = try? await runner.runCommand(backend.listCommand) else { return [] }
        let output = result.standardOutput
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return backend.parse(listOutput: output)
    }

    private static func nameOrder(_ lhs: RemoteSessionEntry, _ rhs: RemoteSessionEntry) -> Bool {
        let comparison = lhs.name.localizedStandardCompare(rhs.name)
        if comparison == .orderedSame {
            return lhs.targetID < rhs.targetID
        }
        return comparison == .orderedAscending
    }
}
