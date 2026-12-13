import SwiftUI

struct CredentialsSheet: View {
    @ObservedObject var vpn: VPNManager
    let prompt: CredentialPrompt

    @Environment(\.dismiss) private var dismiss
    @State private var username: String
    @State private var password = ""
    @State private var rememberPassword = true

    init(vpn: VPNManager, prompt: CredentialPrompt) {
        self.vpn = vpn
        self.prompt = prompt
        _username = State(initialValue: prompt.username)
    }

    private var canSubmit: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("VPN 登录")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(AppPalette.ink)
                    Text(prompt.profileName)
                        .font(.system(size: 13))
                        .foregroundStyle(AppPalette.muted)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    vpn.cancelCredentialPrompt()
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

            if let reason = prompt.reason, !reason.isEmpty {
                Text(reason)
                    .font(.system(size: 13))
                    .foregroundStyle(AppPalette.red)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppPalette.errorBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(.top, 16)
            }

            Text("用户名")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppPalette.muted)
                .padding(.top, 18)
            TextField("请输入用户名", text: $username)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .openVPNInput()
                .padding(.top, 6)

            Text("密码")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppPalette.muted)
                .padding(.top, 14)
            SecureField("请输入密码", text: $password)
                .textContentType(.oneTimeCode)
                .openVPNInput()
                .padding(.top, 6)

            Button {
                rememberPassword.toggle()
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: rememberPassword ? "checkmark.square.fill" : "square")
                        .font(.system(size: 17))
                        .foregroundStyle(rememberPassword ? AppPalette.accent : AppPalette.muted)
                    Text("连接成功后保存密码（用户名自动填充）")
                        .font(.system(size: 13))
                        .foregroundStyle(AppPalette.ink)
                        .multilineTextAlignment(.leading)
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 16)

            Text("用户名会从配置自动读取；密码仅在连接成功后按当前配置加密保存。")
                .font(.system(size: 12))
                .foregroundStyle(AppPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            Spacer(minLength: 20)

            HStack(spacing: 10) {
                TextActionButton(
                    title: "取消",
                    icon: nil,
                    tint: AppPalette.muted,
                    filled: false
                ) {
                    vpn.cancelCredentialPrompt()
                    dismiss()
                }
                TextActionButton(
                    title: "登录并连接",
                    icon: "lock.open",
                    tint: AppPalette.accent,
                    filled: true
                ) {
                    vpn.submitCredentials(
                        profileID: prompt.profileID,
                        username: username,
                        password: password,
                        rememberPassword: rememberPassword
                    )
                    dismiss()
                }
                .opacity(canSubmit ? 1 : 0.45)
                .disabled(!canSubmit)
            }
        }
        .padding(22)
        .background(AppPalette.surface)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
