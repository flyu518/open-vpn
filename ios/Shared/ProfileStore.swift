import CryptoKit
import Foundation

final class ProfileStore {
    static let shared = ProfileStore()

    private let fileManager = FileManager.default
    private let stateLock = NSLock()
    private var migrated = false

    private var containerURL: URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: OpenVPNAppGroup.identifier)
    }

    private var profilesDirectoryURL: URL? {
        containerURL?.appendingPathComponent(
            OpenVPNAppGroup.profilesDirectoryName,
            isDirectory: true
        )
    }

    private var metadataURL: URL? {
        containerURL?.appendingPathComponent(OpenVPNAppGroup.profilesMetadataFileName)
    }

    private var legacyProfileURL: URL? {
        containerURL?.appendingPathComponent(OpenVPNAppGroup.legacyProfileFileName)
    }

    func prepare() throws {
        try ensureDirectories()

        stateLock.lock()
        let shouldMigrate = !migrated
        if shouldMigrate {
            migrated = true
        }
        stateLock.unlock()

        if shouldMigrate {
            try migrateLegacyProfileIfNeeded()
        }
    }

    func list() throws -> [ProfileMetadata] {
        try prepare()
        return try readMetadata().sorted { $0.createdAt > $1.createdAt }
    }

    func load(id: String) throws -> StoredProfile? {
        try prepare()
        guard let metadata = try readMetadata().first(where: { $0.id == id }) else {
            return nil
        }
        guard let content = try readContent(id: id) else {
            return nil
        }
        return StoredProfile(metadata: metadata, content: content)
    }

    func content(id: String) throws -> String? {
        try prepare()
        return try readContent(id: id)
    }

    @discardableResult
    func importProfile(name: String, content: String) throws -> (ProfileMetadata, Bool) {
        try prepare()
        return try importProfileInternal(name: name, content: content)
    }

    func rename(id: String, name: String) throws -> ProfileMetadata {
        try prepare()
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw openVPNError("连接名称不能为空")
        }
        var metadata = try readMetadata()
        guard let index = metadata.firstIndex(where: { $0.id == id }) else {
            throw openVPNError("配置不存在")
        }
        metadata[index].name = normalized
        metadata[index].updatedAt = Date()
        try writeMetadata(metadata)
        return metadata[index]
    }

    func delete(id: String) throws {
        try prepare()
        if let contentURL = contentURL(id: id), fileManager.fileExists(atPath: contentURL.path) {
            try fileManager.removeItem(at: contentURL)
        }
        var metadata = try readMetadata()
        metadata.removeAll { $0.id == id }
        try writeMetadata(metadata)
    }

    func profileID(for content: String) -> String {
        let digest = SHA256.hash(data: Data(content.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func validate(_ content: String) throws {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw openVPNError("配置文件为空")
        }
        guard content.utf8.count <= OpenVPNAppGroup.maxProfileBytes else {
            throw openVPNError("配置文件不能超过 4 MB")
        }
        guard firstMatch(remotePattern, in: content) != nil else {
            throw openVPNError("文件中没有找到 remote 服务器配置")
        }
        guard firstMatch(externalPKIPattern, in: content) == nil else {
            throw openVPNError("请先将 ca/cert/key 等证书文件内联到配置中")
        }
    }

    private func importProfileInternal(
        name: String,
        content: String
    ) throws -> (ProfileMetadata, Bool) {
        try Self.validate(content)
        try ensureDirectories()

        let id = profileID(for: content)
        let existing = try readMetadata()
        let previous = existing.first { $0.id == id }
        let existed = previous != nil
        var metadata = makeMetadata(id: id, name: name, content: content)
        if let previous {
            metadata.name = previous.name
            metadata.createdAt = previous.createdAt
            metadata.updatedAt = Date()
        }

        try writeContent(content, id: id)
        var updated = existing.filter { $0.id != id }
        updated.append(metadata)
        try writeMetadata(updated)
        return (metadata, existed)
    }

    private func migrateLegacyProfileIfNeeded() throws {
        guard let legacyProfileURL,
              fileManager.fileExists(atPath: legacyProfileURL.path) else {
            return
        }
        defer {
            try? fileManager.removeItem(at: legacyProfileURL)
        }
        guard let data = try? Data(contentsOf: legacyProfileURL),
              let legacy = try? JSONDecoder().decode(LegacyStoredProfile.self, from: data),
              !legacy.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        let imported = try importProfileInternal(
            name: legacy.name,
            content: legacy.content
        )
        try? KeychainStore.migrateLegacy(to: imported.0.id)
    }

    private func ensureDirectories() throws {
        guard let profilesDirectoryURL else {
            throw openVPNError("无法访问 App Group 容器，请检查签名和 App Group 配置")
        }
        try fileManager.createDirectory(
            at: profilesDirectoryURL,
            withIntermediateDirectories: true
        )
    }

    private func readMetadata() throws -> [ProfileMetadata] {
        guard let metadataURL else {
            throw openVPNError("无法访问 App Group 容器，请检查签名和 App Group 配置")
        }
        guard fileManager.fileExists(atPath: metadataURL.path) else {
            return []
        }
        let data = try Data(contentsOf: metadataURL)
        return try JSONDecoder().decode([ProfileMetadata].self, from: data)
    }

    private func writeMetadata(_ metadata: [ProfileMetadata]) throws {
        guard let metadataURL else {
            throw openVPNError("无法访问 App Group 容器，请检查签名和 App Group 配置")
        }
        let sorted = metadata.sorted { $0.createdAt > $1.createdAt }
        let data = try JSONEncoder().encode(sorted)
        try data.write(
            to: metadataURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    private func readContent(id: String) throws -> String? {
        guard let contentURL = contentURL(id: id),
              fileManager.fileExists(atPath: contentURL.path) else {
            return nil
        }
        let data = try Data(contentsOf: contentURL)
        return String(data: data, encoding: .utf8)
    }

    private func writeContent(_ content: String, id: String) throws {
        guard let contentURL = contentURL(id: id) else {
            throw openVPNError("无法访问 App Group 容器，请检查签名和 App Group 配置")
        }
        try Data(content.utf8).write(
            to: contentURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    private func contentURL(id: String) -> URL? {
        profilesDirectoryURL?.appendingPathComponent("\(id).ovpn")
    }

    private func makeMetadata(
        id: String,
        name: String,
        content: String
    ) -> ProfileMetadata {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let remote = profileRemote(content)
        let username = profileUsername(content)
        return ProfileMetadata(
            id: id,
            name: normalizedName.isEmpty ? "未命名配置" : normalizedName,
            createdAt: Date(),
            updatedAt: Date(),
            server: remote.server,
            remoteHost: remote.host,
            remotePort: remote.port,
            username: username,
            requiresCredentials: profileRequiresCredentials(content),
            lineCount: lineCount(content),
            byteCount: content.utf8.count,
            routeSummary: routeSummary(content)
        )
    }

    private func profileRemote(_ content: String) -> (host: String, port: String, server: String) {
        guard let match = Self.firstMatch(Self.remotePattern, in: content) else {
            return ("", "", "")
        }
        let host = Self.capture(match, group: 1, in: content) ?? ""
        let port = Self.capture(match, group: 2, in: content) ?? ""
        return (host, port, port.isEmpty ? host : "\(host):\(port)")
    }

    private func profileUsername(_ content: String) -> String {
        if let match = Self.firstMatch(Self.usernameCommentPattern, in: content),
           let value = Self.capture(match, group: 1, in: content)?
               .trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty {
            return value
        }
        guard let match = Self.firstMatch(Self.usernameBlockPattern, in: content),
              let block = Self.capture(match, group: 1, in: content) else {
            return ""
        }
        for line in block.components(separatedBy: .newlines) {
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                return value
            }
        }
        return ""
    }

    private func profileRequiresCredentials(_ content: String) -> Bool {
        Self.firstMatch(Self.authUserPassPattern, in: content) != nil
    }

    private func routeSummary(_ content: String) -> String {
        var routes = 0
        var dns = 0
        var redirect = false
        for line in content.components(separatedBy: .newlines) {
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("route ") || value.hasPrefix("route-ipv6 ") {
                routes += 1
            } else if value.hasPrefix("redirect-gateway") {
                redirect = true
            } else if value.hasPrefix("dhcp-option DNS ") {
                dns += 1
            }
        }
        if routes == 0 && !redirect && dns == 0 {
            return "由服务器推送"
        }
        var result = "\(routes) 条路由"
        if redirect {
            result += " · 全流量"
        }
        if dns > 0 {
            result += " · \(dns) 个 DNS"
        }
        return result
    }

    private func lineCount(_ content: String) -> Int {
        content.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
    }

    private static let remotePattern = try! NSRegularExpression(
        pattern: #"(?m)^\s*remote\s+(\S+)(?:\s+(\d+))?"#,
        options: [.caseInsensitive]
    )
    private static let externalPKIPattern = try! NSRegularExpression(
        pattern: #"(?m)^\s*(?:ca|cert|key|pkcs12|tls-auth|tls-crypt)\s+(?!<)(\S+)"#,
        options: [.caseInsensitive]
    )
    private static let authUserPassPattern = try! NSRegularExpression(
        pattern: #"(?m)^\s*auth-user-pass(?:\s|$)"#,
        options: [.caseInsensitive]
    )
    private static let usernameCommentPattern = try! NSRegularExpression(
        pattern: #"(?m)^\s*#\s*OVPN_ACCESS_SERVER_USERNAME\s*=\s*([^\r\n#]+?)\s*$"#,
        options: [.caseInsensitive]
    )
    private static let usernameBlockPattern = try! NSRegularExpression(
        pattern: #"<auth-user-pass\s*>([\s\S]*?)</auth-user-pass\s*>"#,
        options: [.caseInsensitive]
    )

    private static func firstMatch(
        _ expression: NSRegularExpression,
        in text: String
    ) -> NSTextCheckingResult? {
        expression.firstMatch(
            in: text,
            options: [],
            range: NSRange(text.startIndex..<text.endIndex, in: text)
        )
    }

    private static func capture(
        _ result: NSTextCheckingResult,
        group: Int,
        in text: String
    ) -> String? {
        guard group < result.numberOfRanges,
              let range = Range(result.range(at: group), in: text) else {
            return nil
        }
        return String(text[range])
    }
}
