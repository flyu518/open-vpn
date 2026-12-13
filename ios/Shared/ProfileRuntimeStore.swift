import Foundation

struct ProfileRuntimeSnapshot: Codable {
    var activeProfileID: String?
    var states: [String: ProfileRuntimeState]

    init(activeProfileID: String? = nil, states: [String: ProfileRuntimeState] = [:]) {
        self.activeProfileID = activeProfileID
        self.states = states
    }
}

final class ProfileRuntimeStore {
    static let shared = ProfileRuntimeStore()

    private let fileManager = FileManager.default
    private let lock = NSLock()

    private var fileURL: URL? {
        fileManager
            .containerURL(forSecurityApplicationGroupIdentifier: OpenVPNAppGroup.identifier)?
            .appendingPathComponent(OpenVPNAppGroup.runtimeStatesFileName)
    }

    func load() throws -> ProfileRuntimeSnapshot {
        lock.lock()
        defer { lock.unlock() }

        guard let fileURL, fileManager.fileExists(atPath: fileURL.path) else {
            return ProfileRuntimeSnapshot()
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(ProfileRuntimeSnapshot.self, from: data)
    }

    func save(_ snapshot: ProfileRuntimeSnapshot) throws {
        lock.lock()
        defer { lock.unlock() }

        guard let fileURL else {
            throw openVPNError("无法访问 App Group 容器，请检查签名和 App Group 配置")
        }
        let data = try JSONEncoder().encode(snapshot)
        try data.write(
            to: fileURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }
}
