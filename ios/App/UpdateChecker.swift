import Combine
import Foundation

@MainActor
final class UpdateChecker: ObservableObject {
    enum State {
        case idle
        case checking
        case available
        case upToDate
        case noRelease
        case error
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var message = ""
    @Published private(set) var releaseURL: URL?
    @Published private(set) var installerURL: URL?
    @Published private(set) var installerName: String?

    private static let updateEndpoint = "https://api.github.com/repos/flyu518/open-vpn/releases/latest"
    private static let releasePageEndpoint = URL(string: "https://github.com/flyu518/open-vpn/releases/latest")!
    private static let fallbackReleaseURL = URL(string: "https://github.com/flyu518/open-vpn/releases")!
    private static let maximumPayloadBytes = 1024 * 1024
    private static let maximumInstallerBytes = 512.0 * 1024 * 1024
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()
    private var checkTask: Task<Void, Never>?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    var isChecking: Bool {
        state == .checking
    }

    var updateAvailable: Bool {
        state == .available
    }

    var installerAvailable: Bool {
        installerURL != nil && installerName != nil
    }

    func check() {
        guard !isChecking else {
            return
        }
        state = .checking
        message = "正在检查更新…"
        releaseURL = nil
        installerURL = nil
        installerName = nil
        checkTask = Task { [weak self] in
            await self?.performCheck()
        }
    }

    private func performCheck() async {
        guard let endpoint = URL(string: "\(Self.updateEndpoint)?ts=\(Int(Date().timeIntervalSince1970 * 1000))") else {
            fail("无法检查更新：更新地址无效")
            return
        }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("OpenVPN/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled else {
                return
            }
            guard let httpResponse = response as? HTTPURLResponse else {
                fail("无法检查更新：网络响应无效")
                return
            }
            let needsFallback = applyReleaseResponse(data: data, statusCode: httpResponse.statusCode)
            if needsFallback {
                await performReleasePageFallback()
            }
        } catch is CancellationError {
            return
        } catch {
            await performReleasePageFallback()
        }
    }

    private func performReleasePageFallback() async {
        guard !Task.isCancelled else {
            return
        }
        var request = URLRequest(url: Self.releasePageEndpoint)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("OpenVPN/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (_, response) = try await session.data(for: request)
            guard !Task.isCancelled else {
                return
            }
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode),
                  let finalURL = httpResponse.url,
                  let tag = Self.releaseTag(from: finalURL)
            else {
                fail("无法检查更新：当前网络无法访问 GitHub")
                return
            }
            applyReleasePageVersion(tag: tag, releaseURL: finalURL)
        } catch is CancellationError {
            return
        } catch {
            fail("无法检查更新：当前网络无法访问 GitHub")
        }
    }

    private func applyReleaseResponse(data: Data, statusCode: Int) -> Bool {
        if statusCode == 404 {
            if isGitHubNotFound(data) {
                state = .noRelease
                message = "GitHub 上暂时没有正式版本"
                return false
            } else {
                return true
            }
        }
        if statusCode == 403 || statusCode == 429 {
            return true
        }
        guard (200..<300).contains(statusCode) else {
            return true
        }
        guard data.count <= Self.maximumPayloadBytes,
              let release = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = release["tag_name"] as? String,
              let remoteVersion = parseVersion(tag.trimmingCharacters(in: .whitespacesAndNewlines), allowPrefix: true),
              let currentVersion = parseVersion(currentVersion, allowPrefix: false)
        else {
            return true
        }
        if release["draft"] as? Bool == true || release["prerelease"] as? Bool == true {
            state = .noRelease
            message = "GitHub 上暂时没有正式版本"
            return false
        }

        let releaseCandidate = (release["html_url"] as? String).flatMap(URL.init(string:))
        releaseURL = releaseCandidate.flatMap {
            Self.isGitHubReleaseURL($0) ? $0 : Self.fallbackReleaseURL
        } ?? Self.fallbackReleaseURL
        selectInstaller(from: release["assets"] as? [[String: Any]] ?? [])

        let comparison = Self.compareVersions(currentVersion, remoteVersion)
        if comparison < 0 {
            state = .available
            let suffix = installerAvailable
                ? "，可下载：\(installerName ?? "")"
                : "，请前往发布页下载"
            message = "发现新版本 \(tag)\(suffix)"
        } else if comparison > 0 {
            state = .upToDate
            message = "当前版本 \(self.currentVersion) 比 GitHub 最新正式版 \(tag) 更新"
        } else {
            state = .upToDate
            message = "已是最新版本：\(self.currentVersion)"
        }
        return false
    }

    private func applyReleasePageVersion(tag: String, releaseURL: URL) {
        guard let remoteVersion = parseVersion(tag, allowPrefix: true),
              let localVersion = parseVersion(currentVersion, allowPrefix: false)
        else {
            fail("无法检查更新：GitHub 返回了无效数据")
            return
        }
        self.releaseURL = Self.isGitHubReleaseURL(releaseURL) ? releaseURL : Self.fallbackReleaseURL
        installerURL = nil
        installerName = nil
        let comparison = Self.compareVersions(localVersion, remoteVersion)
        if comparison < 0 {
            state = .available
            message = "发现新版本 \(tag)，请前往发布页下载"
        } else if comparison > 0 {
            state = .upToDate
            message = "当前版本 \(currentVersion) 比 GitHub 最新正式版 \(tag) 更新"
        } else {
            state = .upToDate
            message = "已是最新版本：\(currentVersion)"
        }
    }

    private static func compareVersions(_ left: [Int], _ right: [Int]) -> Int {
        for (leftPart, rightPart) in zip(left, right) {
            if leftPart != rightPart {
                return leftPart < rightPart ? -1 : 1
            }
        }
        return 0
    }

    private static func releaseTag(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.user == nil,
              url.password == nil,
              url.port == nil || url.port == 443
        else {
            return nil
        }
        let prefix = "/flyu518/open-vpn/releases/tag/"
        let path = url.path
        guard path.hasPrefix(prefix) else {
            return nil
        }
        let tag = String(path.dropFirst(prefix.count))
        guard !tag.isEmpty, !tag.contains("/") else {
            return nil
        }
        return tag
    }

    private func isGitHubNotFound(_ data: Data) -> Bool {
        guard let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = response["message"] as? String
        else {
            return false
        }
        return message.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("Not Found") == .orderedSame
    }

    private func selectInstaller(from assets: [[String: Any]]) {
        var bestScore = -1
        let digestPattern = try? NSRegularExpression(pattern: "^sha256:[0-9a-fA-F]{64}$")

        for asset in assets {
            guard let name = asset["name"] as? String,
                  let downloadValue = asset["browser_download_url"] as? String,
                  let downloadURL = URL(string: downloadValue),
                  Self.isGitHubReleaseURL(downloadURL, asset: true),
                  isSafeAssetName(name),
                  let digest = asset["digest"] as? String,
                  matches(digestPattern, value: digest),
                  let sizeValue = asset["size"] as? NSNumber
            else {
                continue
            }
            let size = sizeValue.doubleValue
            guard size.isFinite, size > 0, size <= Self.maximumInstallerBytes, floor(size) == size else {
                continue
            }

            let lowerName = name.lowercased()
            guard lowerName.hasSuffix(".ipa") else {
                continue
            }
            var score = 0
            if lowerName.contains("ios") || lowerName.contains("iphone") || lowerName.contains("ipad") {
                score += 2
            }
            if lowerName.contains("arm64") || lowerName.contains("aarch64") {
                score += 4
            }
            if lowerName.contains("universal") {
                score += 3
            }
            if score > bestScore {
                bestScore = score
                installerURL = downloadURL
                installerName = name
            }
        }
    }

    private func isSafeAssetName(_ name: String) -> Bool {
        guard (1...181).contains(name.count),
              let first = name.unicodeScalars.first,
              CharacterSet.alphanumerics.contains(first)
        else {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private func parseVersion(_ value: String, allowPrefix: Bool) -> [Int]? {
        let pattern = allowPrefix
            ? #"^v?(\d+)\.(\d+)\.(\d+)$"#
            : #"^(\d+)\.(\d+)\.(\d+)(?:[-+].*)?$"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(
                in: value,
                range: NSRange(value.startIndex..<value.endIndex, in: value)
              ),
              match.range.location == 0,
              match.range.length == value.utf16.count
        else {
            return nil
        }
        var result: [Int] = []
        for index in 1...3 {
            guard let range = Range(match.range(at: index), in: value),
                  let number = Int(value[range])
            else {
                return nil
            }
            result.append(number)
        }
        return result
    }

    private func matches(_ expression: NSRegularExpression?, value: String) -> Bool {
        guard let expression else {
            return false
        }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = expression.firstMatch(in: value, range: range) else {
            return false
        }
        return match.range == range
    }

    private func fail(_ text: String) {
        state = .error
        message = text
    }

    private static func isGitHubReleaseURL(_ url: URL, asset: Bool = false) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.user == nil,
              url.password == nil,
              url.port == nil || url.port == 443
        else {
            return false
        }
        let prefix = asset ? "/flyu518/open-vpn/releases/download/" : "/flyu518/open-vpn/releases"
        let path = url.path
        return path.hasPrefix(prefix) && !path.split(separator: "/").contains("..")
    }
}
