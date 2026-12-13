# VPN 协议 v1

本文档描述桌面界面、会话管理器、OpenVPN3 引擎和平台适配层之间的共享契约。机器可读摘要位于 `schemas/protocol-v1.json`。

## 能力

| 能力 | 活动会话数 | 当前目标平台 |
| --- | ---: | --- |
| `DESKTOP_MULTI` | 大于 1 | Windows、macOS |
| `MOBILE_SINGLE` | 1 | Android；iOS 计划接入 |

桌面客户端默认使用分流和兼容冲突模式，重叠路由保留先连接会话的所有权，后连接会话跳过冲突项；严格模式才拒绝冲突。全隧道策略与其他活动会话互斥。底层路由校验 API 默认采用严格模式，不应与桌面默认值混淆。

平台适配层统一提供 `prepare`、`establish`、`applyRoutes`、`applyDns` 和
`destroy` 阶段。Windows/macOS 当前返回桌面多连接能力；Android 生产连接通过
原生 `VpnService` + JNI 复用 OpenVPN3 核心，并由系统 VPN 能力限制为单活动会话；
iOS 仍处于源码和适配器预留阶段。

`platform/*/adapter_contract.h` 是能力边界与占位调用的测试接口，其中桌面占位函数仍返回未接入；
`platform/*/adapter/` 提供离线路由状态模型。生产桌面连接走共享 OpenVPN3 会话引擎及各平台
agent/helper，不调用这些占位函数；相关契约/模型测试不替代原生网络验收。

## 对外 C ABI

`core/include/vpn_engine.h` 只暴露不透明句柄和固定宽度的 C 类型，不允许 C++ OpenVPN3 类型穿过这层边界。

- `vpn_engine_create`：创建指定平台能力的引擎句柄
- `vpn_engine_destroy`：释放引擎句柄
- `vpn_engine_capability`：读取当前能力
- `vpn_engine_max_active_sessions`：读取能力允许的最大活动会话数

该 C ABI 用于共享能力探测和平台边界；桌面实际连接由 OpenVPN3 会话引擎和平台适配层负责。

## 会话状态

会话状态按以下顺序流转：`idle` → `connecting` → `connected` →
`disconnecting` → `disconnected`。连接失败时进入 `failed`。每个状态变化都带有会话标识，界面只能更新对应的会话卡片。

## 错误码

- `VPN_ERR_CAPABILITY_SINGLE_ACTIVE_VPN`（`1001`）：移动端已有活动系统 VPN。
- `VPN_ERR_ROUTE_CONFLICT`（`1002`）：候选路由与活动路由重叠。
- `VPN_ERR_FULL_TUNNEL_EXCLUSIVE`（`1003`）：请求建立第二条默认路由连接。
- `INVALID_ROUTE`（内部决策码）：路由不是合法的 IPv4/IPv6 CIDR。
- `VPN_ERR_DUPLICATE_SESSION`（`1005`）：会话标识已经存在。

## 路由策略

每个会话携带一个 `RoutePolicy`：

- `Split`：只添加配置中明确允许的网段。
- `Full`：接管默认路由，并且与其他活动会话互斥。

桌面界面的连接顺序使用 `priority` 表示：列表第一项为 `1`，数字越小越优先；拖动卡片会同步更新该值。
当前 v1 的核心冲突校验仍以活动会话和冲突模式为准，`priority` 先作为界面排序和策略元数据保存，
不会绕过严格模式的冲突拒绝。

IPv4 和 IPv6 的网段包含关系都算作冲突；被拒绝的候选策略不能改变已有活动会话。

## 向前兼容

读取方必须忽略未知字段；新增必填字段时必须升级协议版本。密码、私钥和挑战响应不能出现在普通会话快照或日志中。

## 桌面本地 daemon

macOS 桌面界面通过用户权限 Unix socket 与 `openvpn_daemon` 通信，默认路径为
`/tmp/openvpn-ui.sock`。Windows 界面通过 `\\.\pipe\openvpn-ui` 与用户权限
`openvpn_windows_daemon` 通信；它与高权限 agent 管道分离。两端采用同一套一行一个 JSON 对象的协议：

- `{"command":"ping"}`：检查 daemon 是否可用。
- `{"command":"snapshot"}`：读取全部会话快照。
- `{"command":"connect","sessionId":"...","profileId":"...","name":"...","profile":"...","credentials":{...},"rememberCredentials":false}`：提交连接请求。省略凭据时由 daemon 从系统安全存储读取（macOS Keychain / Windows Credential Manager）。
- `{"command":"disconnect","sessionId":"..."}`：断开指定会话。
- `{"command":"forgetCredentials","profileId":"..."}`：删除指定 profile 的系统安全存储凭据。

连接请求可以附带 `routeStrategy`：

```json
{
  "conflictMode": "compatible",
  "priority": 10,
  "rules": [
    {"type": "cidr", "pattern": "10.20.0.0/16", "action": "prefer", "enabled": true},
    {"type": "ip", "pattern": "192.168.10.4", "action": "exclude", "enabled": true},
    {"type": "domainSuffix", "pattern": "*.corp.example.com", "enabled": true}
  ]
}
```

`compatible` 默认保留先连接会话的路由所有权，并跳过后连接会话的冲突路由；
`strict` 遇到冲突直接拒绝；旧 `ask` 值当前按严格模式处理，不代表存在单独的交互协商流程。当前 helper 已执行
冲突模式；`ip`/`cidr` 的 `exclude` 会在当前会话安装路由前过滤匹配网段，`prefer`
会要求用户断开冲突连接后重新连接当前会话。域名和域名后缀规则会加入当前 VPN 的系统
分流 DNS 范围（macOS scoped DNS / Windows NRPT）；当前 VPN 未提供 DNS 服务器时，域名规则不会生效，实际 IP 路由仍以服务器
下发的 IP/CIDR 为准。

daemon 只在内存中接收凭据，响应和事件经过脱敏；macOS socket 默认权限为当前用户可读写，Windows UI 管道使用当前用户访问控制。
真正的 profile 密码应优先由 Keychain/Credential Manager 读取，不能由界面长期保存。

两端建立连接的超时及认证重试策略统一读取构建时生成的共享配置，来源为
[project-config.json](../project-config.json)，不是按平台维护的协议常量。
