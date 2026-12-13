import Foundation

enum OpenVPNAppGroup {
    static let identifier = "group.com.openvpn.ios"
    static let tunnelBundleIdentifier = "com.openvpn.ios.tunnel"
    static let keychainService = "com.openvpn.ios.credentials"

    static let profilesDirectoryName = "Profiles"
    static let profilesMetadataFileName = "profiles.json"
    static let runtimeStatesFileName = "runtime_states.json"
    static let legacyProfileFileName = "profile.json"
    static let tunnelStatusFileName = "tunnel_status.json"

    static let legacyKeychainAccount = "default"
    static let maxProfileBytes = 4 * 1024 * 1024
}

func openVPNError(_ message: String) -> NSError {
    NSError(domain: "OpenVPNiOS", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}
