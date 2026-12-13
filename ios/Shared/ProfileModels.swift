import Foundation

struct VPNCredentials: Codable {
    var username: String
    var password: String
}

struct ProfileMetadata: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var server: String
    var remoteHost: String
    var remotePort: String
    var username: String
    var requiresCredentials: Bool
    var lineCount: Int
    var byteCount: Int
    var routeSummary: String

    var serverDisplay: String {
        server.isEmpty ? "未读取" : server
    }
}

struct StoredProfile {
    var metadata: ProfileMetadata
    var content: String
}

struct LegacyStoredProfile: Codable {
    var name: String
    var content: String
}

enum ProfileConnectionState: String, Codable {
    case idle
    case connecting
    case connected
    case disconnecting
    case failed
    case disconnected
}

struct ProfileRuntimeState: Codable {
    var state: ProfileConnectionState = .idle
    var message: String = ""
    var bytesIn: Int64 = 0
    var bytesOut: Int64 = 0
    var connectedAt: Date?
    var connectionCount: Int = 0
    var updatedAt: Date?
}

struct TunnelRuntimeStatus: Codable {
    var profileID: String
    var state: ProfileConnectionState
    var message: String
    var bytesIn: Int64
    var bytesOut: Int64
    var connectedAt: Date?
    var updatedAt: Date
}
