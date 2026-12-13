# Android 平台适配器

Android 侧载客户端已实现，入口位于仓库根目录的 `android/`。它使用原生
`VpnService` 创建系统 TUN，并通过 JNI 将 `VpnService.Builder`、DNS、路由和
socket `protect()` 注入共享 OpenVPN3 核心。

- `native/android_tun_bridge.*`：JNI 到 OpenVPN3 `TunBridge` 的桥接；
- `native/jni_bridge.cpp`：移动端会话、连接状态和流量接口；
- `../android/`：Gradle 应用、连接界面和 `OpenVpnService`；
- 当前能力边界为 `MOBILE_SINGLE`，配置文件和密码不会上传到应用外部。

构建与侧载步骤见 [Android 构建说明](../../android/README.md)。
