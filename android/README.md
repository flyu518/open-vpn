# Android 客户端

当前产品版本 `1.0.1`、构建号 `9` 使用原生 `VpnService` + JNI 复用仓库内的 OpenVPN3 核心。支持导入
多个 `.ovpn` / `.conf` 配置，每个配置卡片独立连接、断开或重试；同一时间只
允许一个活动 VPN 连接。

## 首次准备

在仓库根目录运行：

```powershell
powershell -ExecutionPolicy Bypass -File platform\android\prepare.ps1 `
  -VcpkgExe "C:\path\to\vcpkg.exe"
```

脚本会安装 Android SDK/NDK、检出锁定版 OpenVPN3，并为 `arm64-v8a` 和
`x86_64` 安装 OpenSSL、asio、fmt、jsoncpp、lz4、xxhash。

## 构建 APK

Windows：

```powershell
cd android
.\gradlew.bat assembleDebug
```

macOS / Linux（确保 `JAVA_HOME` 指向 JDK 17 或 21；当前 Gradle 8.9 不支持 JDK 25，
并已安装 Android SDK/NDK）：

```bash
cd android
./gradlew assembleDebug
```

APK 输出到 `android/app/build/outputs/apk/debug/app-debug.apk`。

## 安装 APK

```powershell
adb install -r android\app\build\outputs\apk\debug\app-debug.apk
```

连接前 Android 会显示系统 VPN 授权确认。用户名会从配置自动读取；勾选保存后，
账号密码会在连接成功时使用 Android Keystore 按配置分别加密保存。后续连接直接
复用已保存凭据，不再重复弹框。认证失败时会重新要求输入，并保留用户名自动填充。
旧版保存的用户名会自动迁移到加密存储。

点击配置卡片可打开详情页：查看服务器、用户名、密码保存状态、上下行总流量、
连接时长、连接次数、配置行数、路由摘要和最近 60 秒流量走势，并可编辑名称、
导出配置、删除凭据或删除配置。删除凭据和删除配置都会二次确认；删除配置会同时
删除对应凭据。

配置文件保存在应用私有目录，卸载应用会一并删除。

右上角“关于”显示当前版本，并可手动检查 GitHub Releases。检查规则与桌面端一致：
只接受正式的三段版本号，按数字逐段比较；如果发布资产中有带 SHA-256 摘要的 Android
APK（`OpenVPN-<版本>-android.apk`），则提供下载入口，否则打开发布页。应用启动图标、自适应图标和单色图标均使用与
macOS 相同的主图形。

## 当前限制

- 支持多个配置文件，但同一时间只能有一个活动 VPN；
- 证书和私钥必须内联在 `.ovpn` / `.conf` 中（`<ca>`、`<cert>`、`<key>`）；
  引用外部 `cert` / `key` 文件路径的配置暂不支持；
- 暂不支持自动重连和按域名分流；
- 提供 Android APK 直接下载安装，不上架应用商店；iOS 版本位于 `ios/`，与本客户端独立构建。
