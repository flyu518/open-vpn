import Foundation
import NetworkExtension
import os

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let logger = Logger(subsystem: "com.openvpn.ios", category: "tunnel")
    private let stateQueue = DispatchQueue(label: "com.openvpn.ios.tunnel-state")
    private let completionLock = NSLock()
    private var bridge: OpenVPNClientBridge?
    private var flowBridge: PacketFlowBridge?
    private var statusTimer: DispatchSourceTimer?
    private var startCompletion: ((Error?) -> Void)?
    private var startFinished = false
    private var profileID = ""
    private var currentState: ProfileConnectionState = .idle
    private var currentMessage = "未连接"
    private var connectedAt: Date?
    private var bytesIn: Int64 = 0
    private var bytesOut: Int64 = 0
    private var stopping = false
    private var failureCancelled = false
    private var terminalFailure = false

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let requestedProfileID = resolveProfileID(options)
        guard let requestedProfileID, !requestedProfileID.isEmpty else {
            completionHandler(openVPNError("没有可用的 .ovpn 配置，请先在 App 中导入"))
            return
        }

        completionLock.lock()
        startCompletion = completionHandler
        startFinished = false
        completionLock.unlock()

        stateQueue.sync {
            profileID = requestedProfileID
            currentState = .connecting
            currentMessage = "正在连接…"
            connectedAt = nil
            bytesIn = 0
            bytesOut = 0
            stopping = false
            failureCancelled = false
            terminalFailure = false
        }
        publishStatus()

        do {
            guard let stored = try ProfileStore.shared.load(id: requestedProfileID) else {
                throw openVPNError("配置文件不存在，请重新导入")
            }
            let credentials = resolveCredentials(options, profileID: requestedProfileID)
            if stored.metadata.requiresCredentials,
               credentials.password.isEmpty {
                throw openVPNError("请输入用户名和密码后再连接")
            }

            let bridge = OpenVPNClientBridge(delegate: self)
            stateQueue.sync {
                self.bridge = bridge
            }
            try bridge.start(
                withProfile: stored.content,
                account: credentials.username,
                password: credentials.password
            )
            startStatusTimer()
        } catch {
            logger.error("startTunnel failed: \(error.localizedDescription, privacy: .public)")
            failStart(error)
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        var bridge: OpenVPNClientBridge?
        var flowBridge: PacketFlowBridge?
        stateQueue.sync {
            stopping = true
            if !terminalFailure {
                currentState = .disconnecting
                currentMessage = "正在断开…"
            }
            self.statusTimer?.cancel()
            self.statusTimer = nil
            bridge = self.bridge
            flowBridge = self.flowBridge
            self.bridge = nil
            self.flowBridge = nil
        }
        publishStatus()
        bridge?.stop()
        flowBridge?.stop()
        stateQueue.sync {
            if !terminalFailure {
                currentState = .disconnected
                currentMessage = "已断开"
                connectedAt = nil
            }
            self.bridge = nil
            self.flowBridge = nil
        }
        publishStatus()
        completionHandler()
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        bridge?.pause()
        completionHandler()
    }

    override func wake() {
        bridge?.resume()
    }

    private func resolveProfileID(_ options: [String: NSObject]?) -> String? {
        if let value = options?["profileID"] as? String, !value.isEmpty {
            return value
        }
        guard let protocolConfiguration = protocolConfiguration as? NETunnelProviderProtocol,
              let value = protocolConfiguration.providerConfiguration?["profileID"] as? String,
              !value.isEmpty else {
            return nil
        }
        return value
    }

    private func resolveCredentials(
        _ options: [String: NSObject]?,
        profileID: String
    ) -> VPNCredentials {
        let optionUsername = options?["username"] as? String ?? ""
        let optionPassword = options?["password"] as? String ?? ""
        if !optionUsername.isEmpty || !optionPassword.isEmpty {
            return VPNCredentials(username: optionUsername, password: optionPassword)
        }
        return (try? KeychainStore.load(profileID: profileID))
            ?? VPNCredentials(username: "", password: "")
    }

    private func startStatusTimer() {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.statusTimer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: self.stateQueue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in
                self?.publishTrafficIfNeeded()
            }
            self.statusTimer = timer
            timer.resume()
        }
    }

    private func publishTrafficIfNeeded() {
        guard !stopping, currentState == .connected, let bridge else {
            return
        }
        let stats = bridge.trafficStats()
        guard stats.count >= 2 else {
            return
        }
        bytesIn = stats[0].int64Value
        bytesOut = stats[1].int64Value
        publishStatus()
    }

    private func publishStatus() {
        guard !profileID.isEmpty else {
            return
        }
        let status = TunnelRuntimeStatus(
            profileID: profileID,
            state: currentState,
            message: currentMessage,
            bytesIn: bytesIn,
            bytesOut: bytesOut,
            connectedAt: connectedAt,
            updatedAt: Date()
        )
        TunnelStatusStore.write(status)
    }

    private func handleBridgeEvent(_ state: String, message: String?) {
        guard !stopping else {
            return
        }
        let name = state.uppercased()
        let info = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch name {
        case "CONNECTED":
            if connectedAt == nil {
                connectedAt = Date()
            }
            currentState = .connected
            currentMessage = "已连接"
            publishStatus()
        case "CONNECTING", "RECONNECTING", "RESOLVE", "WAIT", "TCP_CONNECT":
            currentState = .connecting
            currentMessage = name == "RECONNECTING" ? "网络中断，正在重连…" : "正在连接…"
            publishStatus()
        case "AUTH_FAILED":
            failStart(openVPNError("用户名或密码不正确，请重新输入。"))
        case "FATAL_ERROR", "TUN_ERROR", "TUN_OPEN", "PROCESS_ALREADY_RUNNING":
            failStart(openVPNError(info.isEmpty ? "OpenVPN 连接失败" : info))
        case "TRANSPORT_ERROR":
            currentState = .connecting
            currentMessage = "网络中断，正在重连…"
            publishStatus()
        case "DISCONNECTED":
            let shouldCancel = currentState == .connected || currentState == .connecting
            currentState = .disconnected
            currentMessage = "已断开"
            connectedAt = nil
            publishStatus()
            if shouldCancel {
                cancelTunnelWithError(openVPNError("OpenVPN 连接已断开"))
            }
        default:
            if !info.isEmpty {
                logger.debug("bridge event: \(name, privacy: .public) \(info, privacy: .public)")
            }
        }
    }

    private func failStart(_ error: Error) {
        stateQueue.async { [weak self] in
            guard let self, !self.stopping else {
                return
            }
            self.currentState = .failed
            self.currentMessage = error.localizedDescription
            self.connectedAt = nil
            self.terminalFailure = true
            self.publishStatus()
            self.finishStart(error)
            guard !self.failureCancelled else {
                return
            }
            self.failureCancelled = true
            self.cancelTunnelWithError(error)
        }
    }

    private func finishStart(_ error: Error?) {
        var completion: ((Error?) -> Void)?
        completionLock.lock()
        if !startFinished {
            startFinished = true
            completion = startCompletion
            startCompletion = nil
        }
        completionLock.unlock()
        completion?(error)
    }

    private func makeNetworkSettings(
        from configuration: VPNTunnelConfiguration
    ) throws -> NEPacketTunnelNetworkSettings {
        let remoteAddress = configuration.remoteAddress.isEmpty ? "0.0.0.0" : configuration.remoteAddress
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: remoteAddress)

        if !configuration.ipv4Addresses.isEmpty {
            let parsed = configuration.ipv4Addresses.compactMap(parseCIDR)
            guard parsed.count == configuration.ipv4Addresses.count,
                  parsed.allSatisfy({ $0.prefix <= 32 }) else {
                throw openVPNError("IPv4 地址格式无效")
            }
            let ipv4 = NEIPv4Settings(
                addresses: parsed.map(\.address),
                subnetMasks: parsed.map { ipv4Mask(prefix: $0.prefix) }
            )
            var included = parsed.map {
                NEIPv4Route(
                    destinationAddress: $0.address,
                    subnetMask: ipv4Mask(prefix: $0.prefix)
                )
            }
            included.append(contentsOf: configuration.ipv4IncludedRoutes.compactMap(parseCIDR).map {
                NEIPv4Route(
                    destinationAddress: $0.address,
                    subnetMask: ipv4Mask(prefix: $0.prefix)
                )
            })
            if configuration.routeAllIPv4 {
                included.append(NEIPv4Route.default())
            }
            ipv4.includedRoutes = included.isEmpty ? nil : included
            ipv4.excludedRoutes = configuration.ipv4ExcludedRoutes.compactMap(parseCIDR).map {
                NEIPv4Route(
                    destinationAddress: $0.address,
                    subnetMask: ipv4Mask(prefix: $0.prefix)
                )
            }
            settings.ipv4Settings = ipv4
        }

        if !configuration.ipv6Addresses.isEmpty {
            let parsed = configuration.ipv6Addresses.compactMap(parseCIDR)
            guard parsed.count == configuration.ipv6Addresses.count,
                  parsed.allSatisfy({ $0.prefix <= 128 }) else {
                throw openVPNError("IPv6 地址格式无效")
            }
            let ipv6 = NEIPv6Settings(
                addresses: parsed.map(\.address),
                networkPrefixLengths: parsed.map { NSNumber(value: $0.prefix) }
            )
            var included = parsed.map {
                NEIPv6Route(
                    destinationAddress: $0.address,
                    networkPrefixLength: NSNumber(value: $0.prefix)
                )
            }
            included.append(contentsOf: configuration.ipv6IncludedRoutes.compactMap(parseCIDR).map {
                NEIPv6Route(
                    destinationAddress: $0.address,
                    networkPrefixLength: NSNumber(value: $0.prefix)
                )
            })
            if configuration.routeAllIPv6 {
                included.append(NEIPv6Route.default())
            }
            ipv6.includedRoutes = included.isEmpty ? nil : included
            ipv6.excludedRoutes = configuration.ipv6ExcludedRoutes.compactMap(parseCIDR).map {
                NEIPv6Route(
                    destinationAddress: $0.address,
                    networkPrefixLength: NSNumber(value: $0.prefix)
                )
            }
            settings.ipv6Settings = ipv6
        }

        guard settings.ipv4Settings != nil || settings.ipv6Settings != nil else {
            throw openVPNError("OpenVPN 配置没有提供可用的隧道地址")
        }

        if !configuration.dnsServers.isEmpty {
            let dns = NEDNSSettings(servers: configuration.dnsServers)
            dns.searchDomains = configuration.searchDomains.isEmpty ? nil : configuration.searchDomains
            settings.dnsSettings = dns
        }

        if configuration.mtu > 0 {
            settings.mtu = NSNumber(value: configuration.mtu)
        }
        return settings
    }

    private func parseCIDR(_ value: String) -> (address: String, prefix: Int)? {
        let parts = value.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, let prefix = Int(parts[1]), prefix >= 0 else {
            return nil
        }
        return (parts[0], prefix)
    }

    private func ipv4Mask(prefix: Int) -> String {
        let clamped = max(0, min(prefix, 32))
        let value: UInt32 = clamped == 0 ? 0 : UInt32.max << (32 - UInt32(clamped))
        return [
            (value >> 24) & 0xff,
            (value >> 16) & 0xff,
            (value >> 8) & 0xff,
            value & 0xff
        ].map(String.init).joined(separator: ".")
    }
}

extension PacketTunnelProvider: OpenVPNClientBridgeDelegate {
    func establishTunnel(
        with configuration: VPNTunnelConfiguration,
        error errorPointer: NSErrorPointer
    ) -> Int32 {
        do {
            let settings = try makeNetworkSettings(from: configuration)
            let semaphore = DispatchSemaphore(value: 0)
            var settingsError: Error?
            setTunnelNetworkSettings(settings) { error in
                settingsError = error
                semaphore.signal()
            }
            guard semaphore.wait(timeout: .now() + 10) == .success else {
                throw openVPNError("应用隧道网络设置超时")
            }
            if let settingsError {
                throw settingsError
            }

            let descriptors = try makeTunnelSocketPair()
            let flowBridge = PacketFlowBridge(packetFlow: packetFlow, fileDescriptor: descriptors.1)
            var previousFlowBridge: PacketFlowBridge?
            stateQueue.sync {
                previousFlowBridge = self.flowBridge
                self.flowBridge = flowBridge
            }
            previousFlowBridge?.stop()
            finishStart(nil)
            return descriptors.0
        } catch {
            errorPointer?.pointee = error as NSError
            finishStart(error)
            failStart(error)
            return -1
        }
    }

    func openVPNClientDidChangeState(_ state: String, message: String?) {
        stateQueue.async { [weak self] in
            self?.handleBridgeEvent(state, message: message)
        }
    }
}
