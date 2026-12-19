import Foundation

enum ShellQuote {
    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private enum RemoteShell {
    static let pathPrefix = "export PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin\"; "

    static func command(_ body: String) -> String {
        pathPrefix + body
    }

    static func zmxAttach(environment: String = "", executable: String, session: String) -> String {
        let attach = "\(executable) attach \(ShellQuote.quote(session))"
        let detachKey = "printf '\\034'"
        let claimLead = "\(environment)ZMX_MANAGED=tunlr ZMX_MANAGED_CLAIM=1 \(attach) >/dev/null 2>&1"
        return command("\(detachKey) | \(claimLead); \(environment)\(attach)")
    }

    static func lines(_ output: String) -> [Substring] {
        output.split(whereSeparator: \.isNewline)
    }

    static func plural(_ count: Int, _ singular: String) -> String {
        count == 1 ? "1 \(singular)" : "\(count) \(singular)s"
    }
}

struct TmuxSessionBackend: RemoteSessionBackend {
    let kind = SessionBackendKind.tmux
    let listCommand = RemoteShell.command(
        "tmux -u list-sessions -F "
            + ShellQuote.quote("#{session_id} #{session_windows} #{session_attached} #{session_name}")
            + " 2>/dev/null"
    )

    func parse(listOutput: String) -> [RemoteSessionEntry] {
        RemoteShell.lines(listOutput).compactMap(entry(from:))
    }

    func createCommand(name: String) -> String? {
        RemoteShell.command("tmux new-session -d -s \(ShellQuote.quote(name))")
    }

    private func entry(from line: Substring) -> RemoteSessionEntry? {
        let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 4 else { return nil }
        let sessionID = fields[0]
        let name = fields[3]
        guard sessionID.hasPrefix("$"), !name.isEmpty,
              let windows = Int(fields[1]),
              let attached = Int(fields[2]) else {
            return nil
        }
        var detail = RemoteShell.plural(windows, "window")
        if attached > 0 {
            detail += ", attached"
        }
        return RemoteSessionEntry(
            backend: kind,
            targetID: sessionID,
            name: name,
            detail: detail,
            attachCommand: RemoteShell.command("tmux -u attach-session -t \(ShellQuote.quote(sessionID))")
        )
    }
}

struct ZmxSessionBackend: RemoteSessionBackend {
    let kind = SessionBackendKind.zmx
    let listCommand = RemoteShell.command("zmx list 2>/dev/null")

    func parse(listOutput: String) -> [RemoteSessionEntry] {
        RemoteShell.lines(listOutput).compactMap(entry(from:))
    }

    func createCommand(name: String) -> String? {
        nil
    }

    private func entry(from line: Substring) -> RemoteSessionEntry? {
        let values = keyValues(of: line)
        guard let name = values["name"], !name.isEmpty else { return nil }
        let detail = values["clients"].flatMap { Int($0) }.map { RemoteShell.plural($0, "client") } ?? ""
        return RemoteSessionEntry(
            backend: kind,
            targetID: name,
            name: name,
            detail: detail,
            attachCommand: RemoteShell.zmxAttach(executable: "zmx", session: name)
        )
    }

    private func keyValues(of line: Substring) -> [String: String] {
        var result: [String: String] = [:]
        for field in line.split(separator: "\t") {
            let parts = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            guard let key = parts[0].split(whereSeparator: \.isWhitespace).last else { continue }
            result[String(key)] = String(parts[1])
        }
        return result
    }
}

struct AgtermSessionBackend: RemoteSessionBackend {
    let kind = SessionBackendKind.agterm
    let listCommand = RemoteShell.command("agtermctl zmx tree --json 2>/dev/null")

    func parse(listOutput: String) -> [RemoteSessionEntry] {
        guard let response = try? JSONDecoder().decode(TreeResponse.self, from: Data(listOutput.utf8)),
              response.ok,
              let remote = response.result?.remote else {
            return []
        }
        let endpoint = remote.endpoint
        return (remote.sessions ?? []).flatMap { session in
            entries(for: session, endpoint: endpoint)
        }
    }

    func createCommand(name: String) -> String? {
        nil
    }

    private func entries(for session: TreeSession, endpoint: TreeEndpoint) -> [RemoteSessionEntry] {
        let panes = session.panes ?? []
        return panes.map { pane in
            var name = session.name
            if panes.count > 1, let paneName = pane.pane, paneName != "left" {
                name += " (\(paneName))"
            }
            var detailParts: [String] = []
            if let workspace = session.workspaceName, !workspace.isEmpty {
                detailParts.append(workspace)
            }
            if let foreground = pane.foreground, !foreground.isEmpty {
                detailParts.append(foreground.joined(separator: " "))
            }
            return RemoteSessionEntry(
                backend: kind,
                targetID: pane.daemon,
                name: name,
                detail: detailParts.joined(separator: " · "),
                attachCommand: RemoteShell.zmxAttach(
                    environment: "ZMX_DIR=\(ShellQuote.quote(endpoint.socketDirectory)) ",
                    executable: ShellQuote.quote(endpoint.executable),
                    session: pane.daemon
                )
            )
        }
    }

    private struct TreeResponse: Decodable {
        let ok: Bool
        let result: TreeResult?
    }

    private struct TreeResult: Decodable {
        let remote: TreeRemote?
    }

    private struct TreeRemote: Decodable {
        let endpoint: TreeEndpoint
        let sessions: [TreeSession]?
    }

    private struct TreeEndpoint: Decodable {
        let executable: String
        let socketDirectory: String
    }

    private struct TreeSession: Decodable {
        let name: String
        let workspaceName: String?
        let panes: [TreePane]?
    }

    private struct TreePane: Decodable {
        let pane: String?
        let daemon: String
        let foreground: [String]?
    }
}

struct KittyWindowSource: RemoteWindowSource {
    private static let windowMarker = "@@tunlr-kitty-ls@@"
    private static let clientMarker = "@@tunlr-tmux-clients@@"

    var listCommand: String {
        let script = #"""
        export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:/Applications/kitty.app/Contents/MacOS:$HOME/Applications/kitty.app/Contents/MacOS"
        config="${KITTY_CONFIG_DIRECTORY:-${XDG_CONFIG_HOME:-$HOME/.config}/kitty}/kitty.conf"
        path="$(awk '/^[[:space:]]*listen_on[[:space:]]+unix:\// {
            sub(/^[[:space:]]*listen_on[[:space:]]+unix:/, "")
            sub(/[[:space:]]+$/, "")
            path = $0
        } END { print path }' "$config" 2>/dev/null)"
        [ -n "$path" ] || exit 0
        token='{kitty_pid}'
        case "$path" in
            *"$token"*) prefix="${path%%"$token"*}"; suffix="${path#*"$token"}" ;;
            *) prefix="$path-"; suffix='' ;;
        esac
        for s in "$prefix"*"$suffix"; do
            [ -S "$s" ] || continue
            echo '\#(Self.windowMarker)'
            kitten @ --to "unix:$s" ls </dev/null 2>/dev/null
            echo
        done
        echo '\#(Self.clientMarker)'
        tmux -u list-clients -F '#{client_pid} #{session_id}' 2>/dev/null
        """#
        return "sh -c " + ShellQuote.quote(script)
    }

    func parse(listOutput: String) -> [KittyWindow] {
        var blocks: [String] = []
        var clients: [Int: String] = [:]
        var readingClients = false
        for line in RemoteShell.lines(listOutput) {
            if line == Self.windowMarker {
                blocks.append("")
                readingClients = false
            } else if line == Self.clientMarker {
                readingClients = true
            } else if readingClients {
                let fields = line.split(separator: " ")
                if fields.count == 2, let pid = Int(fields[0]), fields[1].hasPrefix("$") {
                    clients[pid] = String(fields[1])
                }
            } else if !blocks.isEmpty {
                blocks[blocks.count - 1].append(contentsOf: line)
                blocks[blocks.count - 1].append("\n")
            }
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var result: [KittyWindow] = []
        for (index, block) in blocks.enumerated() {
            guard let screens = try? decoder.decode([OSWindow].self, from: Data(block.utf8)) else { continue }
            for tab in screens.flatMap({ $0.tabs ?? [] }) {
                result += tab.matches(socket: index, clients: clients)
            }
        }
        return result
    }

    private struct OSWindow: Decodable {
        let tabs: [Tab]?
    }

    private struct Tab: Decodable {
        let title: String?
        let windows: [Window]?

        func matches(socket: Int, clients: [Int: String]) -> [KittyWindow] {
            let matches = (windows ?? []).compactMap { window -> (Window, SessionBackendKind, String)? in
                guard let (backend, target) = window.target(clients: clients) else { return nil }
                return (window, backend, target)
            }
            return matches.map { window, backend, target in
                var label = title ?? ""
                if label.isEmpty {
                    label = window.title ?? ""
                } else if matches.count > 1, let subtitle = window.title, !subtitle.isEmpty {
                    label += " (\(subtitle))"
                }
                return KittyWindow(
                    id: "\(socket):\(window.id)",
                    title: label.isEmpty ? target : label,
                    sessionName: window.sessionName.flatMap { $0.isEmpty ? nil : $0 },
                    backend: backend,
                    targetID: target
                )
            }
        }
    }

    private struct Window: Decodable {
        let id: Int
        let title: String?
        let sessionName: String?
        let foregroundProcesses: [ForegroundProcess]?

        func target(clients: [Int: String]) -> (SessionBackendKind, String)? {
            let processes = foregroundProcesses ?? []
            for process in processes {
                guard let args = process.cmdline, args.count >= 3,
                      args[0].split(separator: "/").last == "zmx", args[1] == "attach",
                      !args[2].isEmpty, !args[2].hasPrefix("-") else { continue }
                return (.zmx, args[2])
            }
            for process in processes {
                if let pid = process.pid, let session = clients[pid] {
                    return (.tmux, session)
                }
            }
            return nil
        }
    }

    private struct ForegroundProcess: Decodable {
        let pid: Int?
        let cmdline: [String]?
    }
}

enum RemoteSessionBackends {
    static let all: [any RemoteSessionBackend] = [
        TmuxSessionBackend(),
        ZmxSessionBackend(),
        AgtermSessionBackend(),
    ]
}
