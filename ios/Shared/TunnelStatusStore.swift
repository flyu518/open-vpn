import Foundation

enum TunnelStatusStore {
    private static let fileManager = FileManager.default

    private static var fileURL: URL? {
        fileManager
            .containerURL(forSecurityApplicationGroupIdentifier: OpenVPNAppGroup.identifier)?
            .appendingPathComponent(OpenVPNAppGroup.tunnelStatusFileName)
    }

    static func write(_ status: TunnelRuntimeStatus) {
        guard let fileURL else {
            return
        }
        do {
            let data = try JSONEncoder().encode(status)
            try data.write(
                to: fileURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
        } catch {
            // The extension cannot surface file errors to the UI. State polling is best effort.
        }
    }

    static func read() -> TunnelRuntimeStatus? {
        guard let fileURL, fileManager.fileExists(atPath: fileURL.path) else {
            return nil
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        return try? JSONDecoder().decode(TunnelRuntimeStatus.self, from: data)
    }

    static func clear() {
        guard let fileURL, fileManager.fileExists(atPath: fileURL.path) else {
            return
        }
        try? fileManager.removeItem(at: fileURL)
    }
}
