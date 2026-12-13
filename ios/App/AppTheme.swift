import SwiftUI

enum AppPalette {
    static let background = Color(hex: "F4F6F8")
    static let surface = Color.white
    static let ink = Color(hex: "202B38")
    static let muted = Color(hex: "647285")
    static let line = Color(hex: "DCE2E9")
    static let accent = Color(hex: "3568A8")
    static let accentPressed = Color(hex: "28548B")
    static let green = Color(hex: "25815F")
    static let red = Color(hex: "B83F49")
    static let warning = Color(hex: "996515")
    static let logoBackground = Color(hex: "EAF0F8")
    static let idleBackground = Color(hex: "EDF2F8")
    static let connectedBackground = Color(hex: "EDF6F1")
    static let failedBackground = Color(hex: "FFF3F2")
    static let errorBackground = Color(hex: "FFF3F2")
    static let noticeBackground = Color(hex: "EEF3FA")
    static let pressedBackground = Color(hex: "E8EDF3")
    static let disabledBackground = Color(hex: "F0F2F5")
    static let disabledText = Color(hex: "8B96A4")
    static let placeholder = Color(hex: "84909E")
    static let scrim = Color(hex: "330F1D2D")
}

extension Color {
    init(hex: String) {
        let raw = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: raw).scanHexInt64(&value)
        let red: UInt64
        let green: UInt64
        let blue: UInt64
        let alpha: UInt64
        switch raw.count {
        case 8:
            red = value >> 24
            green = (value >> 16) & 0xff
            blue = (value >> 8) & 0xff
            alpha = value & 0xff
        default:
            red = value >> 16
            green = (value >> 8) & 0xff
            blue = value & 0xff
            alpha = 255
        }
        self.init(
            .sRGB,
            red: Double(red) / 255,
            green: Double(green) / 255,
            blue: Double(blue) / 255,
            opacity: Double(alpha) / 255
        )
    }
}

extension View {
    func openVPNCard() -> some View {
        background(AppPalette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(AppPalette.line, lineWidth: 1)
            )
    }

    func openVPNInput() -> some View {
        padding(.horizontal, 12)
            .frame(height: 44)
            .background(AppPalette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(AppPalette.line, lineWidth: 1)
            )
            .foregroundStyle(AppPalette.ink)
    }
}

struct SectionHeading: View {
    let title: String
    let count: Int?
    let trailing: String

    init(_ title: String, count: Int? = nil, trailing: String) {
        self.title = title
        self.count = count
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppPalette.ink)
            if let count {
                Text("\(count)")
                    .font(.system(size: 13))
                    .foregroundStyle(AppPalette.muted)
            }
            Spacer(minLength: 10)
            Text(trailing)
                .font(.system(size: 12))
                .foregroundStyle(AppPalette.muted)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct StatusGlyph: View {
    let state: ProfileConnectionState
    let isActive: Bool

    private var foreground: Color {
        if isActive && state == .connected {
            return AppPalette.green
        }
        if state == .failed {
            return AppPalette.red
        }
        return AppPalette.accent
    }

    private var background: Color {
        if isActive && state == .connected {
            return AppPalette.connectedBackground
        }
        if state == .failed {
            return AppPalette.failedBackground
        }
        return AppPalette.idleBackground
    }

    var body: some View {
        Image(systemName: "shield.lefthalf.filled")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: 34, height: 34)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct NoticeBanner: View {
    let text: String
    let isError: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "info.circle.fill")
                .foregroundStyle(isError ? AppPalette.red : AppPalette.accent)
                .font(.system(size: 17, weight: .semibold))
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(AppPalette.ink)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppPalette.muted)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(isError ? AppPalette.errorBackground : AppPalette.noticeBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isError ? AppPalette.red.opacity(0.25) : AppPalette.line, lineWidth: 1)
        )
    }
}

struct TextActionButton: View {
    let title: String
    let icon: String?
    let tint: Color
    let filled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(filled ? Color.white : tint)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(filled ? tint : AppPalette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(filled ? Color.clear : tint.opacity(0.55), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
