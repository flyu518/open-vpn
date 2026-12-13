import SwiftUI

struct AboutSheet: View {
    @StateObject private var updates = UpdateChecker()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var updateActionTitle: String {
        updates.installerAvailable ? "下载更新" : "打开发布页"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("关于 OpenVPN")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(AppPalette.ink)
                    Text("版本 \(updates.currentVersion) · 多配置移动客户端")
                        .font(.system(size: 13))
                        .foregroundStyle(AppPalette.muted)
                }
                Spacer(minLength: 8)
                Button {
                    dismiss()
                } label: {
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
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(AppPalette.accent)
                            .frame(width: 52, height: 52)
                            .background(AppPalette.logoBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("OpenVPN")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(AppPalette.ink)
                            Text("多配置管理 · 单连接")
                                .font(.system(size: 13))
                                .foregroundStyle(AppPalette.muted)
                        }
                    }
                    .padding(16)
                    .openVPNCard()

                    VStack(alignment: .leading, spacing: 10) {
                        Text("软件更新")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(AppPalette.ink)
                        Text(updates.message.isEmpty
                             ? "检查更新需要当前网络能够访问 GitHub。"
                             : updates.message)
                            .font(.system(size: 13))
                            .foregroundStyle(AppPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            TextActionButton(
                                title: updates.isChecking ? "检查中…" : "检查更新",
                                icon: "arrow.triangle.2.circlepath",
                                tint: AppPalette.muted,
                                filled: false
                            ) {
                                updates.check()
                            }
                            .disabled(updates.isChecking)
                            .opacity(updates.isChecking ? 0.55 : 1)

                            if updates.updateAvailable {
                                TextActionButton(
                                    title: updateActionTitle,
                                    icon: "arrow.down.circle",
                                    tint: AppPalette.accent,
                                    filled: true
                                ) {
                                    openUpdate()
                                }
                            }
                        }
                    }
                    .padding(16)
                    .openVPNCard()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("维护者：flyu518")
                        Text("仅在此处手动检查更新。安装新版本前会再次确认。")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)

                    TextActionButton(
                        title: "关闭",
                        icon: nil,
                        tint: AppPalette.accent,
                        filled: true
                    ) {
                        dismiss()
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 24)
            }
        }
        .background(AppPalette.background.ignoresSafeArea())
    }

    private func openUpdate() {
        guard let url = updates.installerURL ?? updates.releaseURL else {
            return
        }
        openURL(url)
    }
}
