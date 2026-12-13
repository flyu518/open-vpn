import Foundation

enum MobileFormat {
    static func bytes(_ bytes: Int64) -> String {
        let value = max(0, bytes)
        if value < 1024 {
            return "\(value) B"
        }
        if value < 1024 * 1024 {
            return String(format: "%.1f KB", Double(value) / 1024)
        }
        if value < 1024 * 1024 * 1024 {
            return String(format: "%.1f MB", Double(value) / (1024 * 1024))
        }
        return String(format: "%.1f GB", Double(value) / (1024 * 1024 * 1024))
    }

    static func duration(_ seconds: Int) -> String {
        let value = max(0, seconds)
        let hours = value / 3600
        let minutes = value % 3600 / 60
        let remaining = value % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remaining)
        }
        return String(format: "%02d:%02d", minutes, remaining)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value < 1024 {
            return String(format: "%.0f B/s", value)
        }
        if value < 1024 * 1024 {
            return String(format: "%.1f KB/s", value / 1024)
        }
        return String(format: "%.1f MB/s", value / (1024 * 1024))
    }
}
