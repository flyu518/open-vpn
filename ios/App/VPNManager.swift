import Combine
import Foundation
@preconcurrency import NetworkExtension

struct CredentialPrompt: Identifiable {
    let id = UUID()
    let profileID: String
    let profileName: String
    let username: String
    let reason: String?
}

struct PendingCredentials {
    let profileID: String
    let username: String
    let password: String
    let rememberPassword: Bool
}

struct TrafficPoint: Identifiable {
    let id = UUID()
    let down: Double
    let up: Double
}

private struct TrafficSnapshot {
    let bytesIn: Int64
    let bytesOut: Int64
    let timestamp: Date
}

@MainActor
final class VPNManager: ObservableObject {
    @Published private(set) var profiles: [ProfileMetadata] = []
    @Published private(set) var states: [String: ProfileRuntimeState] = [:]
    @Published private(set) var activeProfileID: String?
    @Published private(set) var isBusy = false
    @Published private(set) var trafficSamples: [String: [TrafficPoint]] = [:]
    @Published var credentialPrompt: CredentialPrompt?
    @Published var errorMessage: String?
    @Published var noticeMessage: String?

    private let profileStore = ProfileStore.shared
    private let runtimeStore = ProfileRuntimeStore.shared
    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var pollTimer: Timer?
    private var pendingCredentials: PendingCredentials?
    private var trafficSnapshots: [String: TrafficSnapshot] = [:]
    private var authPromptedProfileID: String?
    private var hasPrepared = false
    private var managerLoaded = false
    private var managerStatus: NEVPNStatus = .invalid

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
        pollTimer?.invalidate()
    }

    func prepare() {
        guard !hasPrepared else {
            return
        }
        hasPrepared = true
        isBusy = true
        do {
            try profileStore.prepare()
            profiles = try profileStore.list()
            try ensureProfileUsernames()
            let snapshot = try runtimeStore.load()
            states = snapshot.states.filter { profileExists($0.key) }
            activeProfileID = snapshot.activeProfileID
        } catch {
            errorMessage = "读取配置失败：\(error.localizedDescription)"
        }
        loadManager()
        startPolling()
    }

    func importProfile(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: url)
            guard data.count <= OpenVPNAppGroup.maxProfileBytes else {
                throw openVPNError("配置文件不能超过 4 MB")
            }
            guard let content = String(data: data, encoding: .utf8) else {
                throw openVPNError("配置文件不是有效的 UTF-8 文本")
            }
            let name = url.deletingPathExtension().lastPathComponent
            let result = try profileStore.importProfile(name: name, content: content)
            try ensureUsernameStored(for: result.0)
            reloadProfiles()
            noticeMessage = result.1 ? "配置已更新" : "配置已导入"
        } catch {
            errorMessage = "导入配置失败：\(error.localizedDescription)"
        }
    }

    func requestConnection(profileID: String) {
        guard !isBusy else {
            return
        }
        guard let stored = profile(id: profileID) else {
            errorMessage = "配置不存在"
            return
        }
        if let activeProfileID, activeProfileID != profileID {
            errorMessage = "请先断开当前连接，再连接其他配置"
            return
        }
        if let activeProfileID,
           activeProfileID == profileID,
           state(for: profileID).state == .disconnecting {
            errorMessage = "上一次连接正在结束，请稍候再试"
            return
        }

        let saved = try? KeychainStore.load(profileID: profileID)
        let username = firstNonEmpty(saved?.username, stored.metadata.username)
        let password = saved?.password ?? ""
        if stored.metadata.requiresCredentials && password.isEmpty {
            showCredentialPrompt(
                profile: stored.metadata,
                username: username,
                reason: nil
            )
            return
        }
        startTunnel(
            stored: stored,
            credentials: VPNCredentials(username: username, password: password),
            rememberPassword: !password.isEmpty
        )
    }

    func submitCredentials(
        profileID: String,
        username: String,
        password: String,
        rememberPassword: Bool
    ) {
        guard let stored = profile(id: profileID) else {
            errorMessage = "配置不存在"
            return
        }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !password.isEmpty else {
            errorMessage = "请输入用户名和密码后再连接"
            return
        }
        credentialPrompt = nil
        startTunnel(
            stored: stored,
            credentials: VPNCredentials(username: user, password: password),
            rememberPassword: rememberPassword
        )
    }

    func cancelCredentialPrompt() {
        credentialPrompt = nil
        pendingCredentials = nil
    }

    func disconnect() {
        guard let manager else {
            clearActiveConnection(message: "未连接")
            return
        }
        let status = manager.connection.status
        guard status == .connected || status == .connecting || status == .reasserting else {
            clearActiveConnection(message: "未连接")
            return
        }
        if let profileID = activeProfileID ?? managerProfileID() {
            updateState(profileID: profileID, state: .disconnecting, message: "正在断开…")
        }
        saveRuntime()
        manager.connection.stopVPNTunnel()
    }

    func renameProfile(profileID: String, name: String) {
        do {
            let metadata = try profileStore.rename(id: profileID, name: name)
            reloadProfiles()
            noticeMessage = "连接名称已更新（\(metadata.name)）"
        } catch {
            errorMessage = "重命名失败：\(error.localizedDescription)"
        }
    }

    func deleteProfile(profileID: String) {
        if activeProfileID == profileID
            || (isManagerConnectionActive && managerProfileID() == profileID) {
            errorMessage = "请先断开当前连接，再删除配置"
            return
        }
        do {
            try profileStore.delete(id: profileID)
            try? KeychainStore.delete(profileID: profileID)
            states.removeValue(forKey: profileID)
            trafficSamples.removeValue(forKey: profileID)
            trafficSnapshots.removeValue(forKey: profileID)
            reloadProfiles()
            saveRuntime()
            noticeMessage = "配置已删除"
        } catch {
            errorMessage = "删除配置失败：\(error.localizedDescription)"
        }
    }

    func forgetCredentials(profileID: String) {
        do {
            try KeychainStore.delete(profileID: profileID)
            noticeMessage = "已删除保存的凭据"
        } catch {
            errorMessage = "删除凭据失败：\(error.localizedDescription)"
        }
    }

    func profile(id: String) -> StoredProfile? {
        try? profileStore.load(id: id)
    }

    func profileMetadata(id: String) -> ProfileMetadata? {
        profiles.first { $0.id == id }
    }

    func content(for profileID: String) -> String? {
        try? profileStore.content(id: profileID)
    }

    func savedCredentials(for profileID: String) -> VPNCredentials? {
        try? KeychainStore.load(profileID: profileID)
    }

    func hasSavedPassword(profileID: String) -> Bool {
        !(savedCredentials(for: profileID)?.password.isEmpty ?? true)
    }

    func hasSavedCredentials(profileID: String) -> Bool {
        guard let credentials = savedCredentials(for: profileID) else {
            return false
        }
        return !credentials.username.isEmpty || !credentials.password.isEmpty
    }

    func username(for profileID: String) -> String {
        let saved = savedCredentials(for: profileID)?.username ?? ""
        return firstNonEmpty(saved, profileMetadata(id: profileID)?.username ?? "")
    }

    func state(for profileID: String) -> ProfileRuntimeState {
        var value = states[profileID] ?? ProfileRuntimeState()
        if (value.state == .connecting || value.state == .connected),
           activeProfileID != profileID {
            value.state = .idle
            value.message = "未连接"
            value.connectedAt = nil
        }
        return value
    }

    func isActive(profileID: String) -> Bool {
        activeProfileID == profileID
    }

    func statusText(for profileID: String) -> String {
        let value = state(for: profileID)
        switch value.state {
        case .connecting:
            return "正在连接…"
        case .connected:
            return "已连接 \(MobileFormat.duration(connectedSeconds(for: profileID)))  ↓ \(MobileFormat.bytes(value.bytesIn))    ↑ \(MobileFormat.bytes(value.bytesOut))"
        case .failed:
            return readableMessage(value.message, fallback: "连接失败，请重试")
        case .disconnected:
            return "已断开"
        case .disconnecting:
            return "正在断开…"
        case .idle:
            return "未连接"
        }
    }

    func profileMeta(for profile: ProfileMetadata) -> String {
        profile.server.isEmpty ? "本地配置 · \(profile.byteCount) 字节" : "服务器 \(profile.server)"
    }

    func connectedSeconds(for profileID: String) -> Int {
        guard let connectedAt = states[profileID]?.connectedAt else {
            return 0
        }
        return max(0, Int(Date().timeIntervalSince(connectedAt)))
    }

    func history(for profileID: String) -> [TrafficPoint] {
        trafficSamples[profileID] ?? []
    }

    func clearError() {
        errorMessage = nil
    }

    func clearNotice() {
        noticeMessage = nil
    }

    private func startTunnel(
        stored: StoredProfile,
        credentials: VPNCredentials,
        rememberPassword: Bool
    ) {
        isBusy = true
        pendingCredentials = PendingCredentials(
            profileID: stored.metadata.id,
            username: credentials.username,
            password: credentials.password,
            rememberPassword: rememberPassword
        )
        authPromptedProfileID = nil
        activeProfileID = stored.metadata.id
        trafficSamples[stored.metadata.id] = []
        trafficSnapshots.removeValue(forKey: stored.metadata.id)
        updateState(
            profileID: stored.metadata.id,
            state: .connecting,
            message: "正在连接…",
            resetBytes: true
        )
        saveRuntime()

        let manager = self.manager ?? NETunnelProviderManager()
        self.manager = manager
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = OpenVPNAppGroup.tunnelBundleIdentifier
        proto.serverAddress = stored.metadata.server.isEmpty ? "OpenVPN" : stored.metadata.server
        proto.providerConfiguration = ["profileID": stored.metadata.id]
        manager.protocolConfiguration = proto
        manager.localizedDescription = stored.metadata.name
        manager.isEnabled = true
        manager.isOnDemandEnabled = false

        manager.saveToPreferences { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.failConnection(
                        profileID: stored.metadata.id,
                        message: "保存 VPN 配置失败：\(error.localizedDescription)"
                    )
                    return
                }
                do {
                    let options: [String: NSObject] = [
                        "profileID": stored.metadata.id as NSString,
                        "username": credentials.username as NSString,
                        "password": credentials.password as NSString
                    ]
                    try manager.connection.startVPNTunnel(options: options)
                    self.isBusy = false
                    self.observeStatus()
                } catch {
                    self.failConnection(
                        profileID: stored.metadata.id,
                        message: "启动 VPN 失败：\(error.localizedDescription)"
                    )
                }
            }
        }
    }

    private func failConnection(profileID: String, message: String) {
        isBusy = false
        pendingCredentials = nil
        activeProfileID = nil
        updateState(profileID: profileID, state: .failed, message: message)
        saveRuntime()
        errorMessage = message
    }

    private func showCredentialPrompt(
        profile: ProfileMetadata,
        username: String,
        reason: String?
    ) {
        credentialPrompt = CredentialPrompt(
            profileID: profile.id,
            profileName: profile.name,
            username: username,
            reason: reason
        )
    }

    private func reloadProfiles() {
        do {
            profiles = try profileStore.list()
        } catch {
            errorMessage = "读取配置失败：\(error.localizedDescription)"
        }
    }

    private func ensureProfileUsernames() throws {
        for profile in profiles {
            try ensureUsernameStored(for: profile)
        }
    }

    private func ensureUsernameStored(for profile: ProfileMetadata) throws {
        guard !profile.username.isEmpty else {
            return
        }
        let saved = try KeychainStore.load(profileID: profile.id)
        guard saved == nil || saved?.username.isEmpty == true else {
            return
        }
        try KeychainStore.save(
            VPNCredentials(username: profile.username, password: saved?.password ?? ""),
            profileID: profile.id
        )
    }

    private func loadManager() {
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.errorMessage = "读取 VPN 配置失败：\(error.localizedDescription)"
                }
                self.manager = managers?.first {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
                        == OpenVPNAppGroup.tunnelBundleIdentifier
                }
                self.managerLoaded = true
                self.observeStatus()
                self.refreshManagerStatus()
                if self.manager == nil {
                    self.clearStaleActiveIfNeeded(tunnelStatus: nil)
                }
                self.isBusy = false
            }
        }
    }

    private func observeStatus() {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: manager?.connection,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.poll()
            }
        }
    }

    private func startPolling() {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.poll()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func poll() {
        let tunnelStatus = TunnelStatusStore.read()
        if let tunnelStatus,
           profileExists(tunnelStatus.profileID) {
            apply(tunnelStatus)
        }
        refreshManagerStatus(tunnelStatus: tunnelStatus)
    }

    private func refreshManagerStatus(tunnelStatus: TunnelRuntimeStatus? = nil) {
        guard managerLoaded else {
            return
        }
        guard let manager else {
            managerStatus = .invalid
            clearStaleActiveIfNeeded(tunnelStatus: tunnelStatus)
            return
        }
        managerStatus = manager.connection.status
        let id = managerProfileID()
        guard let id, profileExists(id) else {
            return
        }
        switch managerStatus {
        case .connected:
            activeProfileID = id
            var value = states[id] ?? ProfileRuntimeState()
            let wasConnected = value.state == .connected && value.connectedAt != nil
            value.state = .connected
            value.message = "已连接"
            if value.connectedAt == nil {
                value.connectedAt = Date()
                value.connectionCount += 1
            }
            states[id] = value
            if !wasConnected {
                saveRuntime()
            }
        case .connecting, .reasserting:
            if activeProfileID == nil {
                activeProfileID = id
                updateState(profileID: id, state: .connecting, message: "正在连接…")
            }
        case .disconnecting:
            if activeProfileID == nil {
                activeProfileID = id
                updateState(profileID: id, state: .disconnecting, message: "正在断开…")
            }
        case .disconnected, .invalid:
            clearStaleActiveIfNeeded(tunnelStatus: tunnelStatus)
        @unknown default:
            break
        }
    }

    private func clearStaleActiveIfNeeded(tunnelStatus: TunnelRuntimeStatus?) {
        guard let activeProfileID else {
            return
        }
        if let tunnelStatus,
           tunnelStatus.profileID == activeProfileID,
           (tunnelStatus.state == .connected || tunnelStatus.state == .connecting),
           Date().timeIntervalSince(tunnelStatus.updatedAt) < 3 {
            return
        }
        updateState(profileID: activeProfileID, state: .disconnected, message: "已断开")
        self.activeProfileID = nil
        pendingCredentials = nil
        saveRuntime()
    }

    private func apply(_ status: TunnelRuntimeStatus) {
        let profileID = status.profileID
        var value = states[profileID] ?? ProfileRuntimeState()
        let previousState = value.state
        value.state = status.state
        value.message = status.message
        value.bytesIn = status.bytesIn
        value.bytesOut = status.bytesOut
        value.updatedAt = status.updatedAt

        if status.state == .connecting && previousState != .connecting {
            trafficSamples[profileID] = []
            trafficSnapshots.removeValue(forKey: profileID)
        }
        if status.state == .connected {
            if value.connectedAt == nil {
                value.connectedAt = status.connectedAt ?? Date()
                value.connectionCount += 1
            }
            activeProfileID = profileID
        } else if status.state == .failed
                    || status.state == .disconnected
                    || status.state == .idle {
            value.connectedAt = nil
            if activeProfileID == profileID {
                activeProfileID = nil
            }
        }
        states[profileID] = value

        if status.state == .connected {
            recordTraffic(profileID: profileID, bytesIn: status.bytesIn, bytesOut: status.bytesOut)
            if let pendingCredentials, pendingCredentials.profileID == profileID {
                do {
                    let password = pendingCredentials.rememberPassword
                        ? pendingCredentials.password
                        : ""
                    try KeychainStore.save(
                        VPNCredentials(
                            username: pendingCredentials.username,
                            password: password
                        ),
                        profileID: profileID
                    )
                } catch {
                    noticeMessage = "连接成功，但凭据保存失败"
                }
                self.pendingCredentials = nil
            }
            authPromptedProfileID = nil
        } else if status.state == .failed {
            handleFailure(status)
        }
        saveRuntime()
    }

    private func recordTraffic(profileID: String, bytesIn: Int64, bytesOut: Int64) {
        let now = Date()
        let previous = trafficSnapshots[profileID]
        var down = 0.0
        var up = 0.0
        if let previous, now.timeIntervalSince(previous.timestamp) > 0 {
            let seconds = now.timeIntervalSince(previous.timestamp)
            down = max(0, Double(bytesIn - previous.bytesIn) / seconds)
            up = max(0, Double(bytesOut - previous.bytesOut) / seconds)
        }
        trafficSnapshots[profileID] = TrafficSnapshot(
            bytesIn: bytesIn,
            bytesOut: bytesOut,
            timestamp: now
        )
        var samples = trafficSamples[profileID] ?? []
        samples.append(TrafficPoint(down: down, up: up))
        if samples.count > 60 {
            samples.removeFirst(samples.count - 60)
        }
        trafficSamples[profileID] = samples
    }

    private func handleFailure(_ status: TunnelRuntimeStatus) {
        guard isAuthenticationFailure(status.message) else {
            return
        }
        let saved = try? KeychainStore.load(profileID: status.profileID)
        if let saved {
            try? KeychainStore.save(
                VPNCredentials(username: saved.username, password: ""),
                profileID: status.profileID
            )
        }
        guard let metadata = profileMetadata(id: status.profileID) else {
            return
        }
        if authPromptedProfileID == status.profileID {
            return
        }
        authPromptedProfileID = status.profileID
        let username = firstNonEmpty(
            pendingCredentials?.profileID == status.profileID ? pendingCredentials?.username : nil,
            saved?.username,
            metadata.username
        )
        pendingCredentials = nil
        showCredentialPrompt(
            profile: metadata,
            username: username,
            reason: "用户名或密码不正确，请重新输入。"
        )
    }

    private func clearActiveConnection(message: String) {
        if let activeProfileID {
            updateState(profileID: activeProfileID, state: .disconnected, message: message)
        }
        activeProfileID = nil
        pendingCredentials = nil
        saveRuntime()
    }

    private func updateState(
        profileID: String,
        state: ProfileConnectionState,
        message: String,
        resetBytes: Bool = false
    ) {
        var value = states[profileID] ?? ProfileRuntimeState()
        value.state = state
        value.message = message
        value.updatedAt = Date()
        if resetBytes {
            value.bytesIn = 0
            value.bytesOut = 0
        }
        if state == .connected {
            if value.connectedAt == nil {
                value.connectedAt = Date()
            }
        } else if state == .disconnected || state == .failed || state == .idle {
            value.connectedAt = nil
        }
        states[profileID] = value
    }

    private func saveRuntime() {
        do {
            try runtimeStore.save(
                ProfileRuntimeSnapshot(
                    activeProfileID: activeProfileID,
                    states: states
                )
            )
        } catch {
            // Runtime persistence is best effort and should not block the UI.
        }
    }

    private func managerProfileID() -> String? {
        if let id = (manager?.protocolConfiguration as? NETunnelProviderProtocol)?
            .providerConfiguration?["profileID"] as? String,
           !id.isEmpty {
            return id
        }
        return profiles.count == 1 ? profiles[0].id : nil
    }

    private var isManagerConnectionActive: Bool {
        guard let status = manager?.connection.status else {
            return false
        }
        return status == .connected || status == .connecting || status == .reasserting
    }

    private func profileExists(_ profileID: String) -> Bool {
        profiles.contains { $0.id == profileID }
    }

    private func firstNonEmpty(_ values: String?...) -> String {
        for value in values {
            if let value, !value.isEmpty {
                return value
            }
        }
        return ""
    }

    private func isAuthenticationFailure(_ message: String) -> Bool {
        let value = message.lowercased()
        return value.contains("auth_failed")
            || value.contains("authentication failed")
            || value.contains("login failed")
            || value.contains("invalid credentials")
            || value.contains("invalid username")
            || value.contains("invalid password")
            || value.contains("认证失败")
            || value.contains("用户名或密码")
    }

    private func readableMessage(_ message: String, fallback: String) -> String {
        let value = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if isAuthenticationFailure(value) {
            return "用户名或密码不正确，请重新输入。"
        }
        let lower = value.lowercased()
        if lower.contains("timed out") || lower.contains("timeout") {
            return "连接超时，请检查网络后重试。"
        }
        if lower.contains("connection refused")
            || lower.contains("host not found")
            || lower.contains("network is unreachable")
            || lower.contains("no route to host") {
            return "无法连接服务器，请检查网络和服务器地址。"
        }
        if value.isEmpty || value.count > 180 || value.hasPrefix("{") || value.hasPrefix("[") {
            return fallback
        }
        return value
    }
}
