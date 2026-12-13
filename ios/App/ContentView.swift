import SwiftUI
import UniformTypeIdentifiers

private struct ProfileSelection: Identifiable {
    let id: String
}
struct ContentView: View {
    @StateObject private var vpn = VPNManager()
    @State private var isImporting = false
    @State private var detailSelection: ProfileSelection?
    @State private var deleteCandidate: ProfileMetadata?
    @State private var isShowingAbout = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            AppPalette.background
                .ignoresSafeArea()
            VStack(spacing: 0) {
                header
                Divider()
                    .overlay(AppPalette.line)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let error = vpn.errorMessage {
                            NoticeBanner(text: error, isError: true) {
                                vpn.clearError()
                            }
                            .padding(.bottom, 14)
                        }
                        if let notice = vpn.noticeMessage {
                            NoticeBanner(text: notice, isError: false) {
                                vpn.clearNotice()
                            }
                            .padding(.bottom, 14)
                        }

                        SectionHeading("连接", count: vpn.profiles.count, trailing: "同一时间一个连接")
                            .padding(.bottom, 2)

                        if vpn.profiles.isEmpty {
                            emptyState
                                .padding(.top, 10)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(vpn.profiles) { profile in
                                    ProfileCard(
                                        vpn: vpn,
                                        profile: profile,
                                        onOpen: {
                                            detailSelection = ProfileSelection(id: profile.id)
                                        },
                                        onDelete: {
                                            deleteCandidate = profile
                                        }
                                    )
                                }
                            }
                            .padding(.top, 10)
                        }

                        securityNote
                            .padding(.top, 20)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 96)
                }
            }
            .background(AppPalette.background)

            Button {
                isImporting = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(Color.white)
                    .frame(width: 56, height: 56)
                    .background(AppPalette.accent)
                    .clipShape(Circle())
                    .shadow(color: AppPalette.accent.opacity(0.28), radius: 8, x: 0, y: 4)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 20)
            .padding(.bottom, 24)
            .accessibilityLabel("导入配置")
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [
                UTType(filenameExtension: "ovpn") ?? .data,
                UTType(filenameExtension: "conf") ?? .data
            ],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    vpn.importProfile(from: url)
                }
            case .failure(let error):
                vpn.errorMessage = "选择配置失败：\(error.localizedDescription)"
            }
        }
        .sheet(item: $vpn.credentialPrompt) { prompt in
            CredentialsSheet(vpn: vpn, prompt: prompt)
        }
        .sheet(item: $detailSelection) { selection in
            if vpn.profileMetadata(id: selection.id) != nil {
                ProfileDetailsSheet(
                    vpn: vpn,
                    profileID: selection.id,
                    onDismiss: {
                        detailSelection = nil
                    }
                )
            }
        }
        .confirmationDialog(
            "删除配置",
            isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { if !$0 { deleteCandidate = nil } }
            ),
            presenting: deleteCandidate
        ) { profile in
            Button("删除", role: .destructive) {
                vpn.deleteProfile(profileID: profile.id)
                deleteCandidate = nil
            }
            Button("取消", role: .cancel) {
                deleteCandidate = nil
            }
        } message: { profile in
            Text("确定删除“\(profile.name)”吗？保存的账号和密码也会一并删除。")
        }
        .onReceive(vpn.$credentialPrompt) { prompt in
            if prompt != nil {
                detailSelection = nil
            }
        }
        .onAppear {
            vpn.prepare()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(AppPalette.accent)
                .frame(width: 36, height: 36)
                .background(AppPalette.logoBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("OpenVPN")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(AppPalette.ink)
                Text("多配置管理 · 单连接")
                    .font(.system(size: 13))
                    .foregroundStyle(AppPalette.muted)
            }
            Spacer()
            Button {
                isShowingAbout = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppPalette.accent)
                    .frame(width: 34, height: 34)
                    .background(AppPalette.idleBackground)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关于")
            .sheet(isPresented: $isShowingAbout) {
                AboutSheet()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(AppPalette.surface.ignoresSafeArea(edges: .top))
    }

    private var emptyState: some View {
        HStack(spacing: 12) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AppPalette.accent)
                .frame(width: 40, height: 40)
                .background(AppPalette.idleBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("尚未导入配置")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppPalette.ink)
                Text("点击右下角加号导入 .ovpn 或 .conf。可保存多个配置，同一时间只连接一个。")
                    .font(.system(size: 13))
                    .foregroundStyle(AppPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .openVPNCard()
    }

    private var securityNote: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "lock.fill")
                .font(.system(size: 11))
                .foregroundStyle(AppPalette.muted)
                .padding(.top, 1)
            Text("配置文件保存在应用私有目录；每个配置的用户名和密码分别保存在系统 Keychain。同一时间只允许一个 VPN 连接。")
                .font(.system(size: 12))
                .foregroundStyle(AppPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ProfileCard: View {
    @ObservedObject var vpn: VPNManager
    let profile: ProfileMetadata
    let onOpen: () -> Void
    let onDelete: () -> Void

    private var state: ProfileRuntimeState {
        vpn.state(for: profile.id)
    }

    private var isActive: Bool {
        vpn.isActive(profileID: profile.id)
    }

    private var actionTitle: String {
        if isActive && state.state == .connected {
            return "断开"
        }
        if isActive && state.state == .connecting {
            return "取消连接"
        }
        if isActive && state.state == .disconnecting {
            return "断开中"
        }
        if state.state == .failed {
            return "重试"
        }
        return "连接"
    }

    private var actionIcon: String {
        if isActive && state.state == .connected {
            return "stop.fill"
        }
        if isActive && state.state == .connecting {
            return "xmark"
        }
        if isActive && state.state == .disconnecting {
            return "hourglass"
        }
        if state.state == .failed {
            return "arrow.clockwise"
        }
        return "play.fill"
    }

    private var actionTint: Color {
        if isActive && state.state == .connected {
            return AppPalette.red
        }
        if isActive && state.state == .connecting {
            return AppPalette.muted
        }
        if isActive && state.state == .disconnecting {
            return AppPalette.muted
        }
        return AppPalette.accent
    }

    private var actionFilled: Bool {
        !(isActive && (state.state == .connecting || state.state == .disconnecting))
    }

    var body: some View {
        ZStack {
            Button(action: onOpen) {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 11) {
                StatusGlyph(state: state.state, isActive: isActive)
                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppPalette.ink)
                        .lineLimit(1)
                    Text(vpn.profileMeta(for: profile))
                        .font(.system(size: 12))
                        .foregroundStyle(AppPalette.muted)
                        .lineLimit(1)
                    Text(vpn.statusText(for: profile.id))
                        .font(.system(size: 12))
                        .foregroundStyle(state.state == .failed ? AppPalette.red : AppPalette.muted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ProfileActionButton(
                    title: actionTitle,
                    icon: actionIcon,
                    tint: actionTint,
                    filled: actionFilled,
                    enabled: !vpn.isBusy && !(isActive && state.state == .disconnecting)
                ) {
                    if isActive && (state.state == .connected || state.state == .connecting) {
                        vpn.disconnect()
                    } else if isActive && state.state == .disconnecting {
                        return
                    } else {
                        vpn.requestConnection(profileID: profile.id)
                    }
                }
                .frame(width: 94)

                if !isActive {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(AppPalette.muted)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除配置")
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 9)
        .padding(.vertical, 13)
        .openVPNCard()
    }
}

private struct ProfileActionButton: View {
    let title: String
    let icon: String
    let tint: Color
    let filled: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(filled ? Color.white : tint)
            .frame(height: 36)
            .frame(maxWidth: .infinity)
            .background(filled ? tint : AppPalette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(filled ? Color.clear : tint.opacity(0.55), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .disabled(!enabled)
    }
}
