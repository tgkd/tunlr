import Foundation

struct SSHConnectionProfile: Codable, Sendable, Identifiable, Equatable {
    static let minimumKeepaliveInterval: TimeInterval = 1
    static let maximumKeepaliveInterval: TimeInterval = 86_400

    let id: UUID
    var name: String?
    var host: String
    var port: UInt16
    var username: String
    var authMethod: SSHAuthMethod
    var lastConnected: Date?
    var autoReconnect: Bool
    var keepaliveInterval: TimeInterval
    var sessionAttach: SessionAttachPreference

    init(
        id: UUID = UUID(),
        name: String? = nil,
        host: String,
        port: UInt16 = 22,
        username: String,
        authMethod: SSHAuthMethod,
        lastConnected: Date? = nil,
        autoReconnect: Bool = false,
        keepaliveInterval: TimeInterval = 60,
        sessionAttach: SessionAttachPreference = .shell
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.authMethod = authMethod
        self.lastConnected = lastConnected
        self.autoReconnect = autoReconnect
        self.keepaliveInterval = keepaliveInterval
        self.sessionAttach = sessionAttach
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decode(UInt16.self, forKey: .port)
        username = try container.decode(String.self, forKey: .username)
        authMethod = try container.decode(SSHAuthMethod.self, forKey: .authMethod)
        lastConnected = try container.decodeIfPresent(Date.self, forKey: .lastConnected)
        autoReconnect = try container.decodeIfPresent(Bool.self, forKey: .autoReconnect) ?? false
        keepaliveInterval = try container.decodeIfPresent(TimeInterval.self, forKey: .keepaliveInterval) ?? 60
        sessionAttach = try container.decodeIfPresent(SessionAttachPreference.self, forKey: .sessionAttach) ?? .shell
    }
}
