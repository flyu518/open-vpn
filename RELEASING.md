# OpenVPN 多平台更新与发布约定

macOS、Windows 和 Android 使用同一套更新顺序、产品版本、验收标准和 Release。平台差异只限于构建工具、安装包格式、系统授权和底层网络适配，不分别维护多套产品版本。

适用范围：Windows x64、macOS Apple Silicon 和 Intel，以及 Android APK。Android 只允许一条活动系统 VPN，不能宣称具有桌面端的多连接能力；iOS 尚未纳入正式发布范围。

## 统一操作顺序

所有平台都按下面的顺序执行，不能跳过安装包实测：

1. 同步代码，确认工作区和待验收提交。
2. 由发行负责人统一确定版本和发布范围。
3. 修复问题，补充测试，提交源码，冻结候选提交。
4. 各平台从同一候选提交构建应用、后台服务和安装包。
5. 各平台使用安装后的应用完成对应的验收清单。
6. 汇总提交号、测试结果、安装包版本、哈希和已知限制。
7. 所有目标平台通过后创建版本标签。每个平台独立运行 `packaging/release/submit_release_asset.py` 提交自己的已验收安装包；脚本会自动创建或复用该版本的 Release 草稿，不需要等待另一平台先操作。全部必需包上传后运行汇总工作流，核验哈希并发布。

任一阶段发现问题，回到第 3 步。代码修复会产生新的候选提交；所有平台必须重新构建该提交并完成对应回归，不能沿用另一个提交的验收结果。

## 跨机器交接与候选验收

平台之间没有固定的提交或上传顺序。无论哪个平台先完成，都使用同一套步骤：

1. 准备共享源码候选。开发修改的一方提交并推送到共享分支；其他平台快进同步后确认完整 SHA 一致、工作区干净及共享配置正确。推送分支时显式关闭附带标签推送：

   ```text
   git status --short
   git remote -v
   git -c push.followTags=false push origin main
   git rev-parse HEAD
   ```

2. 每个平台分别从该候选构建最终安装包，在目标系统安装并验收；记录完整源码 SHA、安装包文件名和 SHA-256。Mac Intel 是否纳入发布范围由发行范围决定；未验收的架构不要上传。
3. 任一平台发现问题都可以先修复并推送新候选；新 SHA 需要所有目标平台重新构建并完成对应回归。仅追加验收文档的提交不改变已测源码 SHA，但必须保留源码 SHA 与包哈希的对应关系。
4. 所有目标平台及纳入范围的架构全部通过后，由发行负责人创建唯一标签。每个平台在本机运行共同的资产提交脚本；脚本自动创建或复用同一 Release 草稿，各平台不需要互相等待。

提交脚本上传验收过的原始安装包字节，并校验文件哈希、版本标签和源码提交。不得重新打包或重编译已验收文件。

### 提交单个平台安装包

每个平台只需提交自己的包，不需要等待另一平台。需安装 GitHub CLI，并使用有仓库写权限的账号登录：

```text
gh auth login
gh auth status
```

Windows PowerShell：

```powershell
python packaging/release/submit_release_asset.py `
  --candidate-sha (git rev-parse HEAD) `
  --platform windows-x64 `
  --package "dist/OpenVPN-<版本>-windows-x64.exe" `
  --sha256 "<Windows 验收记录中的 SHA-256>"
```

macOS：

```bash
python3 packaging/release/submit_release_asset.py \
  --candidate-sha "$(git rev-parse HEAD)" \
  --platform macos-arm64 \
  --package "/path/to/OpenVPN-<版本>-macos-arm64.pkg" \
  --sha256 "<macOS 验收记录中的 SHA-256>"
```

Intel Mac 使用 `--platform macos-x86_64`。将路径和 SHA 替换为各自已验收的原始安装包及记录值。脚本从 `project-config.json` 读取版本，检查远端 tag 指向的提交及本地包哈希；若 Release 尚不存在则自动创建，若已有草稿则复用。相同资产和哈希的重复提交为 no-op；已有同名不同哈希资产会报错，不会覆盖。所有必需平台包提交完成后，再运行汇总发布工作流。

Android：

```bash
python3 packaging/release/submit_release_asset.py \
  --candidate-sha "$(git rev-parse HEAD)" \
  --platform android \
  --package "/path/to/OpenVPN-<版本>-android.apk" \
  --sha256 "<Android 验收记录中的 SHA-256>"
```

Android 使用 `android` 平台标识，上传 Android APK；APK 必须来自同一候选提交，并记录版本号和构建号。

### 已验收安装包先归档到草稿

平台不需要等到全部完成才保存安装包。某个平台的最终包已经安装、验收并记录哈希后，应立即把该原始文件提交到同版本的 Release 草稿，避免后续换机器或等待其他平台时丢失交付物：

1. 确认安装包来自已冻结的候选提交，且版本标签指向该提交。
2. 运行对应平台的 `submit_release_asset.py`。Release 不存在时脚本创建草稿；已存在时复用，不会覆盖同名同哈希资产。
3. 记录草稿中的资产名、大小和 `sha256:` digest，并与验收记录逐项比对。
4. 其他平台后续对同一版本补传自己的包；平台提交顺序不限。

核对草稿时执行：

```bash
gh release view "v<版本>" --json isDraft,tagName,assets
```

输出必须满足 `isDraft=true`、`tagName` 为对应版本，且每个已经验收的包名称和 digest 正确。GitHub 对尚未发布的草稿可能显示 `untagged-...` 页面地址，这是正常现象，以 `tagName` 为准。

草稿默认只有仓库维护者可见，不属于公开下载，也不会成为客户端的“最新正式版”。只有全部必需平台资产、验收哈希和发布说明齐全后，才运行汇总发布工作流。草稿阶段发现源码需要修改时，不得替换已有同名文件；应重新构建并重新验收，按新候选提交处理。

不要先打标签再开始第一次打包，也不要任一平台测过就直接发布、随后再补其他平台包。需要先验收的对象是最终将要上传的安装包，而不只是构建目录中的程序。

## 产品版本与构建编号

首个统一版本 `1.0.0` 已发布。后续版本按下表递增；版本统一不等于把旧 Mac 包改名，或将已测试的 Windows 包直接重标为新版本。

| 变更 | 版本处理 | 平台处理 |
| --- | --- | --- |
| 仅 Windows 修复 Bug | `1.0.0` 升到 `1.0.1` | 各平台版本都为 `1.0.1`，其他平台无功能变更也重新构建和验收 |
| 仅 macOS 修复 Bug | `1.0.1` 升到 `1.0.2` | 各平台版本都为 `1.0.2`，其他平台同步构建和验收 |
| 共享核心或 UI 修复 | 增加修订号 | 各平台重点回归相同行为和资源清理 |
| 向后兼容的新功能 | 例如 `1.1.0` | 各平台同步发布，明确各平台支持范围 |
| 配置格式或公开接口不兼容 | 例如 `2.0.0` | 提供迁移说明，验证已有配置和凭据的处理 |

- 不把一次重编译、一次测试或一次安装当作一次正式发版。
- 未发布构建使用独立的构建编号和 Git 提交号区分，例如“产品 1.0.1，构建 3，提交 abc1234”；安装包放在不同目录，避免覆盖测试对象。
- 已发布安装包的内容有变化就必须发布新产品版本，包括安装器、签名和随包依赖的修复；不得用同一个正式版本替换旧包。
- 未受影响平台可以在发布说明中标注“无功能变更”，其用户不强制升级。
- 应用版本统一使用三段数字格式，并与对应版本标签及共享配置保持一致。

## 版本来源与当前实现

根目录 [project-config.json](project-config.json) 是产品版本和共享连接策略的唯一来源。发行负责人修改一次并提交，其他平台同步后读取，不在各机器上重复改版本，也不另建 `VERSION` 文件。

| 配置项 | 当前值 | 使用范围 |
| --- | --- | --- |
| `schemaVersion` | `1` | 配置格式版本，不是产品版本 |
| `version` | `1.0.1` | Qt 项目、Android、关于、Mac Bundle、各平台安装包和发布工作流 |
| `buildNumber` | `9` | Android versionCode、Windows 文件版本、macOS CFBundleVersion 和关于页构建号 |
| `connectionTimeoutSeconds` | `30` | 各平台 OpenVPN3 建立连接的超时秒数，允许 1 到 3600 的整数 |
| `retryOnAuthFailed` | `false` | 各平台认证失败后不无限自动重试，返回凭据处理流程 |

`version` 是对外产品版本，`buildNumber` 是同一产品版本下的候选构建号。候选未公开发布时只递增 `buildNumber`；已经公开发布后，任何影响安装包内容的修改都必须递增补丁版本，不能再替换同一产品版本的包。Android 的 `versionCode`、Windows 文件版本第四段和 macOS `CFBundleVersion` 都读取该构建号。为兼容 Windows 的 16 位文件版本字段，`buildNumber` 必须在 `1` 到 `65535` 之间。

Windows 和 macOS 在仓库根目录执行完全相同的命令即可读取或验证配置，需 CMake 3.21 或更新版本：

```text
cmake -DOPENVPN_CONFIG_KEY=version -P cmake/ProjectConfig.cmake
cmake -DOPENVPN_CONFIG_KEY=buildNumber -P cmake/ProjectConfig.cmake
cmake -DOPENVPN_CONFIG_KEY=connectionTimeoutSeconds -P cmake/ProjectConfig.cmake
cmake -DOPENVPN_CONFIG_KEY=retryOnAuthFailed -P cmake/ProjectConfig.cmake
cmake -P tests/config/test_project_config.cmake
```

CMake 在构建时生成 C++ 常量，共享核心使用生成的值；程序运行时不读取外部 JSON。因此修改配置后必须重新构建、打包和验收，不会改变已经安装或正在运行的旧版。

Windows/macOS 打包脚本默认读取配置。保留的 `-Version`、Mac 版本位置参数和 `OPENVPN_VERSION` 只用于一致性确认，不是第二个版本来源；指定不同版本会在构建或安装操作之前失败。旧 Qt 缓存版本不一致时会明确报错；重新配置时加 `-UOPENVPN_APP_VERSION` 清理该缓存，打包脚本已处理此步骤。

发布工作流会核对标签、版本配置、平台资产及验收哈希。各平台构建和安装验收在目标系统完成，资产提交与跨平台发布按本文流程执行。

## 同步代码与冻结候选提交

Windows/macOS 在仓库根目录执行以下只读检查：

```text
git status --short
git branch --show-current
git remote -v
```

工作区不干净时，先审查并提交或妥善保存自己的修改；不得自动丢弃、强制重置或覆盖其他平台的工作。确认工作区干净后，再同步各平台约定的共享分支，例如 `main`：

```text
git fetch origin
git switch main
git merge --ff-only origin/main
git rev-parse HEAD
git status --short
```

存在分叉就停止快进操作，先审查并解决；不要为通过检查而强推。每台机器记录完整的候选提交 SHA；仅分支名称相同不代表源码相同。

需要带到另一台机器的源码、测试和文档必须先提交，并在确认远程和范围后推送共享分支。只提交本约定文档不会把本机尚未提交的 Windows 修复带到 Mac。验收中的本地代码不能被当作远程候选提交。

## 构建与自动化测试

共同要求：锁定 `third_party/openvpn3.lock` 指定的源码提交，记录 Qt、编译器、依赖版本及目标架构。正式候选使用新的构建目录；不得混入旧版本的 daemon、helper、service、驱动或动态库。所有命令都从仓库根目录执行，任一命令失败就停止，不能继续使用残留产物。

下面以候选版本 `1.0.0` 为例，并不执行发布。工具路径需替换为本机实际位置。命令不同不改变共同流程或验收要求。

### Windows 构建命令

先按本机 MSVC 和依赖环境配置一个新的 core 构建目录，并确认它使用真实 OpenVPN3、官方签名 Wintun 及完整运行时。具体依赖说明见 [Windows 打包说明](packaging/windows/README.md)。以下假设配置后的目录为 `build/core-release-windows`。

```powershell
$releaseVersion = cmake -DOPENVPN_CONFIG_KEY=version -P cmake/ProjectConfig.cmake
$releaseCoreDir = 'build/core-release-windows'
$releaseQtDir = 'build/qt-release-windows'

cmake --build $releaseCoreDir --config Release
ctest --test-dir $releaseCoreDir -C Release --output-on-failure

./packaging/windows/build-qt-package.ps1 `
  -Version $releaseVersion `
  -BuildDir $releaseQtDir `
  -QtDir 'C:/Qt/6.8.3/msvc2022_64' `
  -BuildInstaller `
  -VcRedist 'C:/deps/VC_redist.x64.exe' `
  -Output "dist/OpenVPN-$releaseVersion-windows-x64.exe" `
  -WindowsDaemon "$releaseCoreDir/Release/openvpn_windows_daemon.exe" `
  -WindowsDaemonLauncher "$releaseCoreDir/Release/openvpn_windows_daemon_launcher.exe" `
  -WindowsService "$releaseCoreDir/Release/openvpn_windows_service.exe" `
  -WintunDll "$releaseCoreDir/Release/wintun.dll" `
  -RuntimeDllDir "$releaseCoreDir/Release"

cmake --build $releaseQtDir --config Release
ctest --test-dir $releaseQtDir -C Release --output-on-failure
```

PowerShell 中原生命令失败不一定自动终止会话，每条命令都必须检查退出码为 0；脚本编排时应显式检查 `$LASTEXITCODE`。打包脚本只负责构建桌面目标，不能把“打包成功”当作 Qt 测试已通过。

只交付标准安装 EXE；便携 ZIP 和测试 Wintun 替身不得作为正式安装包。构建命令不要求用管理员身份运行桌面应用，安装服务时的 Windows UAC 由操作者确认。

### macOS 构建命令

在对应原生架构机器上准备 Qt 和依赖，不能把 Windows 构建目录或另一架构的 Homebrew 库复制过来使用。具体环境说明见 [macOS 打包说明](packaging/macos/README.md)。

```bash
release_version=$(cmake -DOPENVPN_CONFIG_KEY=version -P cmake/ProjectConfig.cmake)
release_arch=$(uname -m)
release_brew_prefix=$(brew --prefix)
release_build_dir=$(mktemp -d /tmp/openvpn-release.XXXXXX)
release_qt_root=/替换为本机Qt目录/macos

./packaging/macos/build-release.sh \
  "$release_qt_root" \
  "$release_build_dir" \
  "$release_version" \
  "$(brew --prefix xxhash)" \
  "$release_arch" \
  "$release_brew_prefix"
```

该脚本构建并测试 core 与 Qt，再打包 app、daemon 和 helper；退出码必须为 0。Intel 使用 `x86_64` 和对应 Intel 依赖，Apple Silicon 使用 `arm64` 和对应 ARM 依赖。一个架构通过不能代替另一个架构的验收。

本地安装生成的 `OpenVPN-1.0.0-macos-<架构>.pkg`，然后打开 `/Applications/OpenVPN.app`。不能只运行构建目录的应用就认为 PKG 通过。签名、公证、安装权限和最低系统版本应按实际分发环境验证。

### Android 构建命令

Android SDK、NDK、OpenVPN3 源码和 `arm64-v8a`/`x86_64` 依赖按 [Android 构建说明](android/README.md)
准备完成后，从仓库根目录执行：

```bash
cd android
./gradlew assembleDebug
cd ..

/path/to/Android/Sdk/build-tools/<版本>/aapt dump badging \
  android/app/build/outputs/apk/debug/app-debug.apk
```

构建必须读取共享 `project-config.json`，并确认 APK 的 `versionName`、`versionCode` 与产品版本、构建号一致。
发布时把已验收的原始 APK 以 `OpenVPN-<版本>-android.apk` 资产名上传，不重新打包或改名后冒充另一个文件。

## 安装包实机验收

每个平台都必须安装本次候选包，并在“关于”核对版本。记录实际启动路径，确认运行的不是旧版或构建目录程序。升级安装应关闭本产品旧进程、更新服务并保留配置，不影响其他官方 OpenVPN 产品。

### Windows 和 macOS

- [ ] 首次安装和从上一正式版本升级；后台服务可用、没有意外命令行窗口、重复实例或旧进程占用。
- [ ] 导入和取消导入、重复或无效配置提示、重命名、导出、拖拽排序；测试数据与真实配置分开。
- [ ] 设置、自启动开关、关于、检查更新、提示关闭，以及所有确认框的确认和取消；失败原因可读，按钮没有被提示遮挡。
- [ ] 状态栏或托盘的打开、连接、取消、断开、刷新、设置、关于、退出；没有整栏反复刷新、闪烁或点击失效。
- [ ] 两条真实配置同时连接，不只看 UI 状态，还检查独立网卡、地址、路由、DNS，以及双方约定的业务目标可达性。
- [ ] 单条断开和重连不改变另一条连接的地址、路由或状态；凭据保存后可重新读取，取消或认证失败可以恢复。
- [ ] 兼容模式保留先连接者的重叠路由，严格模式拒绝冲突；修改策略按既有逻辑重连后生效。
- [ ] 错误密码、不可达服务端、取消、共享连接超时、daemon 或 helper/service 异常均有明确结果，不无限停在连接中。
- [ ] 详情、流量、诊断、滚动、不同窗口尺寸、关闭窗口与退出界面的行为和原有 macOS 约定一致。
- [ ] 最终断开后清理本次网卡、专属路由、DNS 和共享防泄漏状态；原有网络、配置顺序与用户设置恢复。

### Android

- [ ] 首次安装、覆盖升级和卸载；版本号、构建号和应用图标与发布资产一致。
- [ ] 导入、取消导入、重复或无效配置提示、重命名、导出和删除；测试配置与真实配置分开。
- [ ] 系统 VPN 授权、授权取消、单条连接、断开、重试和启动时已有活动 VPN 的提示。
- [ ] 用户名自动读取、保存凭据、凭据复用、认证失败重新输入和删除凭据。
- [ ] 详情、流量走势、连接记录、路由摘要、关于页和离线/在线更新检查。
- [ ] 最终断开后系统 VPN 释放，应用退到后台或重新打开时状态与凭据行为符合约定。

Mock 和本地测试服务端用于回归失败路径，不能代替真实连接和业务数据面的验收。密码只在本机输入，不进入聊天、参数、文件或日志。破坏性测试只操作明确的测试目标；会影响用户网络或数据时先协调测试窗口。

共享核心和 Qt UI 在两端保持同一套业务逻辑，不为修复 Windows 问题擅自改变 macOS 交互。平台差异放在适配层。自动化、人工操作、用户代操作和未测项目分别记录，不把一端或一种测试的通过当作全部通过。

## 汇总验收记录

各平台填写相同字段，统一保存在该次发布的记录中，例如 `docs/releases/1.0.0.md`。不要把密码、真实私钥、原始配置或未脱敏日志提交到仓库。

```text
产品版本：
候选提交完整 SHA：
平台、系统版本与架构：
构建编号与工具版本：
安装包文件名、大小与 SHA-256：
应用实际启动路径与关于版本：
平台自动化测试命令、退出码、通过数量：
安装、升级、真实连接与业务目标验证结果：
各平台 UI 和系统入口的操作结果：
断开和异常退出后的资源清理结果：
操作者与日期：
已知限制、失败和未测项：
验收结论：通过或阻止发布
```

记录必须绑定实际安装的包；包重新生成后应重新校验和安装复测，不能沿用旧包哈希。各平台记录的候选 SHA 不一致时，不能进入正式发布。

如果 CI 根据标签重新构建，即使源码 SHA 和版本完全相同，也不能假定二进制与本机已测包一致。应让 CI 复用已验收且哈希一致的候选资产；否则必须下载 CI 新产物，重新安装验收并记录哈希，再允许发布。仅追加验收文档的提交与用于构建的候选源码 SHA 应分别记录，不能因补交记录而把标签悄悄改指向未经各平台确认的提交。

## 标签与 Release

统一发行资产命名：

```text
OpenVPN-1.0.0-windows-x64.exe
OpenVPN-1.0.0-macos-arm64.pkg
OpenVPN-1.0.0-macos-x86_64.pkg
OpenVPN-1.0.0-android.apk
SHA256SUMS
```

`SHA256SUMS` 包含全部安装包的 SHA-256。应用更新器还依赖 GitHub Release 资产的 `digest`（`sha256:...`）和大小校验，只有额外的校验文本文件并不能代替客户端需要的资产元数据。

发布说明使用同一个版本标题，分别列出“共享改动”“Windows”“macOS”“Android”“升级与兼容性”“已知限制”。只有 Windows 修复时，其他平台写明“无功能变更，同步版本”，而不是创建 Windows 专属版本标签。

Release 由发行负责人统一发布；平台资产提交不限定先后：

1. 确认所有目标平台、纳入范围的架构及验收记录已经通过，并冻结源码提交。
2. 确认发布工作流包含跨平台资产和哈希校验。
3. 创建 `v1.0.0` 形式的唯一版本标签，指向验收的候选提交；同名标签已存在就停止，不移动或强推标签。
4. 各平台分别运行 `packaging/release/submit_release_asset.py`，上传各自已验收安装包。脚本会自动创建或复用同一版本 Release 草稿；平台提交顺序不限。
5. 所有必需安装包上传后，运行 `.github/workflows/publish-release.yml`，输入标签所指源码 SHA、Windows、macOS ARM64 和 Android 的安装包 SHA-256，并确认验收对象与上传资产一致；若加入 Intel 包，也必须提供其验收哈希。
6. 汇总工作流检查草稿状态、必需资产、候选 SHA 与标签提交一致性，并逐个比对草稿包和验收哈希；成功后生成 `SHA256SUMS`、`SOURCE-COMMIT.txt` 并公开 Release。之后验证各平台“检查更新”能匹配各自平台和架构的包。

`.github/workflows/release-macos.yml` 在 tag 触发或手动运行时构建并上传 Actions 产物，不创建或发布 Release。Actions 产物若用于发布，必须先安装验收该确切文件并提供其哈希；不能套用其他文件的验收结果。

macOS、Windows 或 Android 包可在不同时间准备和上传。统一汇总工作流只在全部必需平台资产、同一候选 SHA 与验收哈希齐备后才能发布；不得验收后无记录地重编译或替换。

当前客户端只读取全局最新 Release。不要只上传单个平台资产就发布，否则其他平台可能收到更新提示却没有对应安装包。若要支持平台独立发布，需先设计按平台选择最新可用版本的更新协议。

发现已发布版本有问题时，明确标注受影响版本和处理方式，修复后发布下一个版本；不复用旧标签，也不静默替换旧安装包。

## 旧版本内容与清理边界

判断残留时，以生产构建是否仍引用它为准，不按搜索到旧版本号就全部替换或删除：

- `docs/desktop-acceptance.md`、`docs/windows-acceptance.md` 的旧版本号对应历史实测，保留原版本及结论，不能改成当前候选。
- 更新检查测试中的旧版本号用于验证版本比较，不是产品版本来源；QML 模块版本、协议版本、配置格式版本也不随产品版本统一修改。
- Windows 安装器删除旧 `install-iexpress.cmd`、打包脚本排除旧脚本和测试产物的逻辑属于升级兼容保护，必须保留。当前正式路径为 Inno Setup EXE，不再生成旧自解压安装器。
- `platform/*/adapter_contract.h` 的桌面占位函数用于能力契约测试，`platform/*/adapter/` 是离线路由状态模型；它们不是生产 OpenVPN3 agent 的连接入口。不要把占位诊断当作当前桌面端未实现，也不要把离线模型通过当作原生隧道通过。
- 本机 `build/`、`dist/`、`tmp/` 中的旧包、日志和试验数据均不随 Git 交接。正式交付只选择验收记录中的准确文件和哈希，不使用整个 `dist` 目录通配上传，也不把 ZIP 当安装器上传。
- 清理本机旧产物前，核对是否仍被测试、回退或验收记录使用；真实配置、凭据和原始日志不能作为“旧文件”自动删除。需要清理时先明确目录和保留范围，优先归档而非不可恢复删除。

## 提交与跨机器交接

- 提交前运行 `git diff --check`，审查源码、测试、版本和文档的范围；仅暂存本次需要提交的文件，不使用 `git add .` 混入无关修改。
- 提交说明写清功能或修复及平台范围，保存验证命令和结果；文档提交不能冒充源码已提交、安装包已发布。
- 提交与推送分开报告；本地提交成功不等于另一台机器已能拉取。只有确认共享分支和远程后才推送，不顺带推送版本标签或触发 Release。
- Mac 接手时从本文“同步代码与冻结候选提交”开始，核对完整 SHA，再执行共同构建、安装和验收步骤；不能只因为 Windows 已通过而跳过 Mac 验收。
- 在 Mac 上发现共享问题，也按同样流程修复、补测试、提交新候选，再让 Windows 对相同候选回归。不要在两台机器各自改版本或各发一个正式 Release。

详细平台资料：[桌面验收](docs/desktop-acceptance.md)、[Windows 验收](docs/windows-acceptance.md)、[Windows 打包](packaging/windows/README.md)、[macOS 打包](packaging/macos/README.md)。
