import SwiftUI
import UniformTypeIdentifiers

struct ProfileDetailsSheet: View {
    @ObservedObject var vpn: VPNManager
    let profileID: String
    let onDismiss: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showRename = false
    @State private var showForgetConfirmation = false
    @State private var showDeleteConfirmation = false
    @State private var isExporting = false
    @State private var exportDocument: ProfileDocument?
    @State private var exportFilename = "OpenVPN.ovpn"

    private var profile: ProfileMetadata? {
        vpn.profileMetadata(id: profileID)
    }

    private var runtime: ProfileRuntimeState {
        vpn.state(for: profileID)
    }

    private var isActive: Bool {
        vpn.isActive(profileID: profileID)
    }

    var body: some View {
        Group {
            if let profile {
                content(profile)
            } else {
                VStack(spacing: 14) {
                    Text("配置不存在")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(AppPalette.ink)
                    TextActionButton(
                        title: "关闭",
                        icon: nil,
                        tint: AppPalette.accent,
                        filled: true
                    ) {
                        close()
                    }
                }
                .padding(24)
            }
        }
        .sheet(isPresented: $showRename) {
            if let profile {
                RenameSheet(vpn: vpn, profileID: profileID, currentName: profile.name)
            }
        }
        .confirmationDialog(
            "删除已保存凭据",
            isPresented: $showForgetConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                vpn.forgetCredentials(profileID: profileID)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除此配置保存在 Keychain 中的用户名和密码？下次连接需要重新输入；配置文件中的用户名仍会自动填充。当前连接不受影响。")
        }
        .confirmationDialog(
            "删除配置",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                vpn.deleteProfile(profileID: profileID)
                close()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("确定删除“\(profile?.name ?? "此配置")”吗？保存的账号和密码也会一并删除。")
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .data,
            defaultFilename: exportFilename
        ) { result in
            switch result {
            case .success:
                vpn.noticeMessage = "配置已导出"
            case .failure(let error):
                vpn.errorMessage = "配置导出失败：\(error.localizedDescription)"
            }
        }
    }

    private func content(_ profile: ProfileMetadata) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(profile.name)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(AppPalette.ink)
                        .lineLimit(2)
                    Text(vpn.statusText(for: profileID))
                        .font(.system(size: 13))
                        .foregroundStyle(runtime.state == .failed ? AppPalette.red : AppPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(AppPalette.muted)
                        .frame(width: 32, height: 32)
                        .background(AppPalette.background)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("流量走势")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppPalette.ink)
                        .padding(.top, 16)
                    TrafficChart(samples: vpn.history(for: profileID))
                        .padding(.top, 8)

                    Divider()
                        .overlay(AppPalette.line)
                        .padding(.top, 14)

                    VStack(spacing: 0) {
                        detailRow("服务器", profile.server.isEmpty ? "未读取" : profile.server)
                        detailRow("用户名", usernameText(profile))
                        detailRow("密码", vpn.hasSavedPassword(profileID: profileID) ? "已加密保存" : "未保存")
                        detailRow("流量", "↓ \(MobileFormat.bytes(runtime.bytesIn))    ↑ \(MobileFormat.bytes(runtime.bytesOut))")
                        detailRow("连接时长", durationText)
                        detailRow("连接记录", "\(runtime.connectionCount) 次")
                        detailRow("配置文件", "\(MobileFormat.bytes(Int64(profile.byteCount))) · \(profile.lineCount) 行")
                        detailRow("路由信息", profile.routeSummary)
                        detailRow("存储位置", "应用私有目录")
                        if runtime.state == .failed && !runtime.message.isEmpty {
                            detailRow("错误信息", vpn.statusText(for: profileID))
                        }
                    }
                    .padding(.vertical, 8)

                    Text("每个配置的账号和凭据独立保存；删除凭据后，下次连接需要重新输入密码。")
                        .font(.system(size: 12))
                        .foregroundStyle(AppPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider()
                        .overlay(AppPalette.line)
                        .padding(.top, 14)

                    HStack(spacing: 10) {
                        TextActionButton(
                            title: "编辑名称",
                            icon: "pencil",
                            tint: AppPalette.muted,
                            filled: false
                        ) {
                            showRename = true
                        }
                        TextActionButton(
                            title: "导出配置",
                            icon: "square.and.arrow.up",
                            tint: AppPalette.muted,
                            filled: false
                        ) {
                            export(profile)
                        }
                    }
                    .padding(.top, 12)

                    HStack(spacing: 10) {
                        TextActionButton(
                            title: "删除凭据",
                            icon: "key.slash",
                            tint: AppPalette.muted,
                            filled: false
                        ) {
                            showForgetConfirmation = true
                        }
                        .opacity(vpn.hasSavedCredentials(profileID: profileID) ? 1 : 0.45)
                        .disabled(!vpn.hasSavedCredentials(profileID: profileID))

                        TextActionButton(
                            title: "删除配置",
                            icon: "trash",
                            tint: AppPalette.red,
                            filled: false
                        ) {
                            if isActive {
                                vpn.errorMessage = "请先断开当前连接，再删除配置"
                            } else {
                                showDeleteConfirmation = true
                            }
                        }
                        .opacity(isActive ? 0.45 : 1)
                        .disabled(isActive)
                    }
                    .padding(.top, 10)

                    TextActionButton(
                        title: "关闭",
                        icon: nil,
                        tint: AppPalette.accent,
                        filled: true
                    ) {
                        close()
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 24)
                }
                .padding(.horizontal, 20)
            }
        }
        .background(AppPalette.surface)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var durationText: String {
        guard isActive, runtime.state == .connected else {
            return "—"
        }
        return MobileFormat.duration(vpn.connectedSeconds(for: profileID))
    }

    private func usernameText(_ profile: ProfileMetadata) -> String {
        let username = vpn.username(for: profileID)
        if !username.isEmpty {
            return username
        }
        return profile.username.isEmpty ? "配置未提供" : profile.username
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(AppPalette.muted)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(AppPalette.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 5)
    }

    private func export(_ profile: ProfileMetadata) {
        guard let content = vpn.content(for: profileID) else {
            vpn.errorMessage = "配置文件不可用"
            return
        }
        var name = profile.name
        if !name.lowercased().hasSuffix(".ovpn") {
            name += ".ovpn"
        }
        name = name.replacingOccurrences(
            of: "[\\\\/:*?\"<>|]",
            with: "_",
            options: .regularExpression
        )
        exportDocument = ProfileDocument(content: content)
        exportFilename = name
        isExporting = true
    }

    private func close() {
        onDismiss()
        dismiss()
    }
}
