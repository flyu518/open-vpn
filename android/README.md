# Android 侧载客户端

当前版本是 Android 单连接 MVP，使用原生 `VpnService` + JNI 复用仓库内的
OpenVPN3 核心。支持导入一个 `.ovpn` / `.conf` 配置、输入用户名密码、连接和断开。

## 首次准备

在仓库根目录运行：

```powershell
powershell -ExecutionPolicy Bypass -File platform\android\prepare.ps1 `
  -VcpkgExe "C:\path\to\vcpkg.exe"
```

脚本会安装 Android SDK/NDK、检出锁定版 OpenVPN3，并为 `arm64-v8a` 和
`x86_64` 安装 OpenSSL、asio、fmt、jsoncpp、lz4、xxhash。

## 构建 APK

```powershell
cd android
.\gradlew.bat assembleDebug
```

APK 输出到 `android\app\build\outputs\apk\debug\app-debug.apk`。

## 侧载

```powershell
adb install -r android\app\build\outputs\apk\debug\app-debug.apk
```

连接前 Android 会显示系统 VPN 授权确认。当前版本不持久化密码；配置文件保存在
应用私有目录，卸载应用会一并删除。

## 当前限制

- 仅支持单个配置文件、单条活动 VPN；
- 证书和私钥必须内联在 `.ovpn` / `.conf` 中（`<ca>`、`<cert>`、`<key>`）；
  引用外部 `cert` / `key` 文件路径的配置暂不支持；
- 不保存密码；暂不支持多配置管理、自动重连和按域名分流；
- 仅提供侧载 APK，不上架应用商店；iOS 版本尚未实现。
