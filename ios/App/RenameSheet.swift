import SwiftUI

struct RenameSheet: View {
    @ObservedObject var vpn: VPNManager
    let profileID: String
    let currentName: String

    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(vpn: VPNManager, profileID: String, currentName: String) {
        self.vpn = vpn
        self.profileID = profileID
        self.currentName = currentName
        _name = State(initialValue: currentName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("编辑名称")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppPalette.ink)
                Spacer()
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

            Text("连接名称")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppPalette.muted)
                .padding(.top, 18)
            TextField("请输入连接名称", text: $name)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .openVPNInput()
                .padding(.top, 6)

            HStack(spacing: 10) {
                TextActionButton(
                    title: "取消",
                    icon: nil,
                    tint: AppPalette.muted,
                    filled: false
                ) {
                    dismiss()
                }
                TextActionButton(
                    title: "保存",
                    icon: "checkmark",
                    tint: AppPalette.accent,
                    filled: true
                ) {
                    vpn.renameProfile(profileID: profileID, name: name)
                    dismiss()
                }
                .opacity(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 20)
        }
        .padding(22)
        .background(AppPalette.surface)
        .presentationDetents([.height(240)])
        .presentationDragIndicator(.visible)
    }
}
