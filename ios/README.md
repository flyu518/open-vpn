# OpenVPN iOS 客户端

独立的 iOS 客户端，不修改 Windows/macOS 桌面端的 daemon、安装包或托盘代码。iOS 端使用
`SwiftUI` 主界面、`NEPacketTunnelProvider` 扩展和 OpenVPN3 C++ 核心。

## 目录

- `App/`：配置导入、Keychain 凭据、VPN 管理和 SwiftUI 界面；
- `Tunnel/`：Packet Tunnel 扩展和 `NEPacketTunnelFlow` 转发；
- `Core/`：OpenVPN3 Objective-C++ 桥接，以及上游 `ovpncli.cpp` 的 iOS 编译入口；
- `Shared/`：App 与扩展共用的 App Group/Keychain 模型；
- `third_party/xxhash/`：OpenVPN3 需要的 xxHash 单头文件；
- `scripts/build_openssl.sh`：构建 iOS 设备与模拟器使用的 OpenSSL 静态库；
- `project.yml`：XcodeGen 工程定义，生成 `OpenVPNiOS.xcodeproj`。

## 当前状态

- 已实现：多配置导入与 SHA-256 去重、配置卡片、单连接互斥、用户名自动读取、按配置保存 Keychain
  凭据、连接成功后才保存密码、配置详情、流量走势、重命名、导出、删除凭据和删除配置；
- 已实现与桌面端一致的关于页和 GitHub Releases 手动更新检查：只接受正式三段版本号，按数字逐段
  比较；有带 SHA-256 摘要的 IPA 资产时提供下载入口，否则打开发布页；
- 应用图标使用与 macOS 相同的主图形，`App/AppIcons/` 提供 iPhone、iPad 和 1024 图标文件；
- Packet Tunnel 扩展、OpenVPN3 核心、IPv4/IPv6 地址、包含/排除路由、DNS、搜索域和 MTU 映射沿用
  原有实现，并根据选中的 `profileID` 加载对应配置；
- 已验证：设备 Debug/Release 与模拟器双架构均无签名编译通过；OpenSSL 3.x 静态库可重复构建；
- 未验证：真机连接。需要 Apple 开发者账号、Network Extension 权限、描述文件和真实设备；
- 只支持自包含配置：证书和密钥需要内联在 `.ovpn` 中，引用外部证书文件的配置暂不支持；
- 证书校验使用配置内联的 CA；依赖系统 CA 或 `<peer-fingerprint>` 的配置需要另行适配；
- OpenSSL 使用默认 provider，BF-CBC/DES 等 legacy 算法需要单独调整 OpenSSL 构建配置；
- 未实现：OTP/二次认证、加密私钥、外部 PKI、按 App/按域名分流 DNS、On-Demand、日志导出。

## 构建

依赖：

- macOS、Xcode（当前用 Xcode 26.5 / iOS SDK 26.5 验证，最低部署 iOS 16）；
- XcodeGen：`brew install xcodegen`；
- asio、fmt：`brew install asio fmt`；
- OpenSSL 3.x 源码（不提交到仓库）。

```bash
export OPENSSL_SOURCE_DIR=/path/to/openssl-3.5.x
ios/scripts/build_openssl.sh

cd ios
xcodegen generate
xcodebuild -project OpenVPNiOS.xcodeproj -target OpenVPNiOS \
  -configuration Debug -sdk iphoneos SYMROOT="$PWD/build" \
  CODE_SIGNING_ALLOWED=NO build
```

也可以在 OpenSSL 就绪后直接运行 `ios/scripts/build_ios.sh` 完成同样的无签名编译。
无签名编译使用 target 而非 scheme destination，避免本机 iOS 平台 destination 注册异常时无法构建。

当前构建通过 `Info.plist` 的 `CFBundleIcons` 使用 `App/AppIcons/` 中的标准尺寸 PNG，避免在没有安装
iOS Simulator Runtime 的机器上触发 Xcode 26 `actool` 的运行时依赖。`App/Assets.xcassets` 保留为
1024 图标源文件，不参与当前 Target 构建。

更换 OpenSSL 版本或修改 `IOS_DEPLOYMENT_TARGET` 后，先删除 `ios/build/openssl` 再运行脚本，
否则会复用旧的静态库。

`ios/build/` 是本地编译产物，已被 `.gitignore` 忽略。完整构建产物也可以用
`open ios/OpenVPNiOS.xcodeproj` 在 Xcode 中生成。

## Bundle ID 与能力

当前默认值：

- App：`com.openvpn.ios`
- 扩展：`com.openvpn.ios.tunnel`
- App Group：`group.com.openvpn.ios`
- Keychain Sharing：`com.openvpn.ios.shared`

如果是第一次注册，`com.openvpn.ios` 或对应的 App Group 可能已被占用。需要统一替换时，修改：

1. `project.yml` 中两个 `PRODUCT_BUNDLE_IDENTIFIER`；
2. `Shared/AppConstants.swift` 中的 `identifier` 和 `tunnelBundleIdentifier`；
3. `Config/OpenVPNiOS.entitlements`、`Config/OpenVPNTunnel.entitlements` 中的 App Group 和
   `keychain-access-groups`；
4. `App/Info.plist`、`Tunnel/Info.plist` 中 `KeychainAccessGroup` 的 `com.openvpn.ios.shared` 后缀。

两个 Target 都需要配置 App Groups、Keychain Sharing 和 Network Extensions；扩展的 App ID 需要勾选
Packet Tunnel Provider。`project.yml` 里的 `DEVELOPMENT_TEAM` 默认为空，首次打开 Xcode 后为两个
Target 选择同一个开发团队。如果之后还会重新执行 `xcodegen generate`，建议直接把 Team ID 填到
`project.yml` 的 `DEVELOPMENT_TEAM`，否则 Xcode 里手选的团队会被重新生成的工程覆盖。

签名构建后可以检查 `OpenVPN.app/Info.plist` 的 `KeychainAccessGroup`，正常应展开为
`<TeamID>.com.openvpn.ios.shared`。如果变成 `.com.openvpn.ios.shared`，说明构建时没有设置
`DEVELOPMENT_TEAM`。这里假设 App ID Prefix 与 Team ID 相同（绝大多数账号如此）；如果是历史账号且
Prefix 不同，请把两个 `Info.plist` 的值改成实际的 `<AppIDPrefix>.com.openvpn.ios.shared`。

## 真机签名

Network Extension 不能使用免费个人团队，需要付费的 Apple Developer Program。建议创建两个 Explicit
App ID：

- `com.openvpn.ios`：开启 App Groups、Keychain Sharing、Network Extensions；
- `com.openvpn.ios.tunnel`：开启 App Groups、Keychain Sharing、Network Extensions（Packet Tunnel）。

把测试设备加入描述文件后，在 Xcode 中直接 Run 到设备即可。首次连接时系统会弹出 VPN 配置授权。

## 线下安装

- 开发调试：数据线连接 iPhone，Xcode 直接安装；
- Ad Hoc：注册测试设备 UDID（每年上限 100 台），Archive 后导出 `.ipa`，通过 Apple Configurator、
  Finder 或 MDM 安装；描述文件必须覆盖设备；
- 企业内部分发：需要 Apple Developer Enterprise Program，且不能公开分发；
- iOS 不能像 Windows `.exe` 一样把安装包直接发给用户双击安装，签名和描述文件必须匹配设备。

## 联调步骤

1. 点击右下角 `+` 导入一个或多个 `.ovpn` / `.conf` 配置；
2. 用户名会从配置的 `OVPN_ACCESS_SERVER_USERNAME` 或 `<auth-user-pass>` 自动填充；密码在连接前
   输入，连接成功后才按当前配置保存到 Keychain；
3. 点击某张卡片的“连接”并允许系统 VPN 授权；同一时间只能有一个活动连接；
4. 点击卡片查看详情、最近 60 秒流量走势、服务器/用户名/密码状态/累计流量/连接时长和路由摘要，
   并可编辑名称、导出原始配置、删除凭据或删除配置；
5. 点击右上角信息按钮打开“关于”，手动检查 GitHub Releases；
6. 用浏览器确认出口 IP、DNS 和分流路由；
7. 调试扩展：Xcode 选择 `Debug > Attach to Process > OpenVPNTunnel`，或在 Console.app 中过滤
   subsystem `com.openvpn.ios`、category `tunnel`。桥接层只上报状态和致命错误，不把 OpenVPN
   日志写入系统日志，避免泄露凭据。

## 与 Android/Windows 并行开发

`ios/` 是纯新增目录，没有修改 `core/`、`packaging/windows/` 或桌面业务代码。与 Android 分支合并时，
共享文件的改动只有根 `.gitignore` 和 README 的移动端说明，预计冲突面很小，保留双方条目即可。

如果 Android 分支升级了 `third_party/openvpn3` 或修改了 OpenVPN3 核心源码，合并后必须重新执行 iOS
构建；重点检查 `Core/OpenVPNClientBridge.mm` 和 `Core/ovpncli_ios.mm` 的 API 兼容性。仅新增
`android/` 目录或 Windows 安装包代码不会影响 iOS 工程。
