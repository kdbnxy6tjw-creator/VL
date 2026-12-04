# VoltWarden 1.7 交接文档

> 给接手的 AI / 开发者：这份文档是当前进度的唯一事实来源。
> 时间：2026-12-04。目标机器：MacBookAir10,1（M1），macOS 14.8.9 / 23J631，arm64。

---

## 0. 项目位置

| 项 | 绝对路径 |
| --- | --- |
| 工作副本 | `/Users/koi/Documents/deepseek-harness/default-workspace/vw/VoltWarden-main` |
| 原始压缩包 | `/Users/koi/Downloads/VoltWarden-main.zip` |
| 解压残留（忽略） | `/Users/koi/Documents/deepseek-harness/default-workspace/vw/__MACOSX` |

- 上游项目：Stasis / VoltWarden，包名 `StasisCustom`，Bundle ID `com.srimanachanta.stasis`。
- 已 `git init -b main`，**尚无任何 commit**，未配置 git user.name / user.email。
- 本机工具链：Xcode 15.4 / Swift 5.10 / macOS 14.5 SDK —— **编不动本仓库**（要求 `swift-tools-version: 6.2`）。必须走 GitHub 云构建。
- 本机无 `gh` CLI，`security find-identity -v -p codesigning` 为 0 个证书。

---

## 1. 已验证的根因（不要再重复排查）

### 1.1 限充无效

用项目自带 `Vendor/SMCKit/Sources/SMC/smc.c` 编了个只读探针（`/tmp/smcprobe`，源码见下），在本机 uid=501 下运行结果：

```
uid=501 SMCOpen kr=0x0
CHTE  type=ui32 len=4 data=00 00 00 00     ← 存在，限充走这条
CH0B  read failed (smc=132)                ← 不存在
CH0C  read failed (smc=132)                ← 不存在
CH0I  read failed (smc=132)                ← 不存在
CHIE  type=hex_ len=1 data=00              ← 存在（强制放电）
BCLM / CHWA / ACEN / BFCL                  ← 都不存在
```

**结论**：非 root 读 SMC 正常，`CHTE` 存在。限充失效不是硬件不支持，而是**充电助手装不上 + XPC 拒绝连接**：

1. 助手原先用 `SMAppService.daemon` 注册，ad-hoc 签名注册失败；
2. 助手 `ServiceDelegate` 硬性要求客户端带 TeamIdentifier，ad-hoc 签名没有 Team ID → `return false`，一条消息都进不去；
3. macOS 14.8 无 Manual Charge Limit，`NativeChargeLimitBackend` 的 5 处 `#available(macOS 26.0, *)` 全落空，只剩 SMC 老路径一条命。

### 1.2 菜单掉帧

打开菜单瞬间三件事抢主线程：
1. `GlassStyle` 在 14/15 走 `.thinMaterial`，9 张卡片各开一层实时背景模糊 + 外阴影；
2. `PowerSankeyView` 的 `TimelineView(.animation(minimumInterval: 1/30))` 从第一帧就开跑；
3. `NSPopover` 首开做淡入动画，同时主线程同步跑 `ioKitService.refreshMetrics()`（`BatteryService.swift` 轮询循环在 MainActor 上）。

---

## 2. 已完成的改动（13 个文件）

### 2.1 限充修复

| 文件（相对 `VoltWarden-main/`） | 改动 |
| --- | --- |
| `Stasis/Services/ChargingHelperManager.swift` | **核心改动**。移除 `ServiceManagement` / `SMAppService`，改为标准 LaunchDaemon 安装：可执行文件装到 `/Library/Application Support/VoltWarden/charging-helper`，plist 装到 `/Library/LaunchDaemons/com.srimanachanta.stasis.charging-helper.native.plist`，用 `osascript ... with administrator privileges` 提权（弹窗标题是「osascript 想要做出更改」）。`install()` / `uninstall()` 均改为 `async throws`。新增 `ChargingHelperInstallError`（`nonisolated`）。 |
| `ChargingHelper/main.swift` | 新增 `ServiceDelegate.teamIdentifier()`；有 Team ID 仍用 `anchor apple generic + certificate leaf[subject.OU]` 严格校验，没有则退回 `identifier "com.srimanachanta.stasis"`，不再一刀切拒绝。 |
| `Stasis/Views/Settings/ChargingSettingsView.swift` | `toggleManageCharging` 改写为 `Task { }` + `try await`，配套新的 async 接口；卡片副标题改为「首次启用会在系统弹窗里要求一次管理员密码……不需要再批准」。 |
| `Stasis/AppDelegate.swift` | 两行改为 `try await helperManager.uninstall()` / `install()`。 |
| `Packaging/App-Info.plist` | `CFBundleShortVersionString` 1.6 → **1.7**，`CFBundleVersion` 2026092905 → **2026120401**（换 build 号才会触发助手重装）。 |

### 2.2 掉帧与轻量化（统一毛玻璃）

| 文件 | 改动 |
| --- | --- |
| `Stasis/Views/GlassStyle.swift` | **重写**。删除 `Glass.regular` / `.glassEffect` / 26 专属分支。新 API 只有两个：`stasisFrosted(cornerRadius:tint:)`（卡片：半透明底 `controlBackgroundColor.opacity(0.45)` + 渐变描边，零模糊零阴影）和 `stasisFrostedPanel()`（容器：唯一一层 `.ultraThinMaterial`）。保留 `accessibilityReduceTransparency` 分支。 |
| `Stasis/Views/MenuViews.swift` | 删除 `GlassEffectContainer(spacing: 14)` 分支；根容器加 `.stasisFrostedPanel()`；5 处 `stasisGlass(` → `stasisFrosted(`。 |
| `Stasis/Views/PowerSankeyView.swift` | `TimelineView` 30fps → 20fps；新增 `@State flowsAnimated`，`onAppear` / `onChange(of: isPanelVisible)` 触发 `scheduleFlowAnimation(for:)`，延迟 320ms 才启动流动动画；1 处 `stasisGlass(` → `stasisFrosted(`。 |
| `Stasis/StatusBarManager.swift` | `NSHostingController` 复用（`contentController` 缓存，`AnyView` 包装）；新增 `prepareForFirstPresentation()` 首帧预热排版；`showPopover()` 首次不做淡入（`popover.animates = hasPresentedOnce`）。 |
| `Stasis/Views/Settings/SettingsComponents.swift` | 删除 `.glass` / `.glassProminent` 分支，统一 `.bordered` / `.borderedProminent`。 |

### 2.3 云构建

| 文件 | 说明 |
| --- | --- |
| `.github/workflows/build-macos14.yml` | **新增**。`runs-on: macos-26`（可用 `workflow_dispatch` 的 `runner` 输入覆盖）。步骤：checkout → 选最新 Xcode → 校验 Swift ≥ 6.2（不满足直接 `::error::` 失败）→ 可选导入证书（`MACOS_CERTIFICATE_P12` / `MACOS_CERTIFICATE_PASSWORD`）→ 调 `scripts/package-app.sh` → 可选 `swift test` → 验证 bundle（`vtool` / `lipo` / `codesign --verify --deep --strict` / `plutil`）→ ditto 打 zip + sha256 → `upload-artifact@v4` → 仅 tag 推送时 `gh release create`。签名身份默认 `-`（ad-hoc），配了 `SIGN_IDENTITY` secret 自动切正式签名。 |
| `docs/cloud-build.zh-CN.md` | **新增**。云构建、安装、验证、卸载、正式签名配置说明。 |
| `README.md` | 兼容性段落后插入「自建版本（macOS 14.8 可用）」提示块。 |

---

## 3. 进度状态

| 项 | 状态 |
| --- | --- |
| 根因定位（限充 / 掉帧） | ✅ 已用实机探针证实 |
| 代码修改（限充、掉帧、轻量化、云构建） | ✅ 完成 |
| `swiftc -parse` 语法检查 | ✅ 全量通过（`Stasis` / `SMCPower` / `ChargingHelper` / `Helper` 所有 .swift） |
| `plutil -lint Packaging/App-Info.plist` | ✅ OK |
| workflow YAML 解析 | ✅ Ruby YAML 通过（1 job / 11 steps） |
| **真实类型检查 / 编译** | ❌ **未做**，本机 Swift 5.10 编不了，需云构建回答 |
| git 提交 | ❌ 未做（`git init` 已执行，0 commit，未配 user.name/email） |
| 推送到 GitHub | ❌ 未做（需要用户账号） |
| 云构建实跑 | ❌ 未做 |
| 装机验证限充 | ❌ 未做（需 root 写 SMC，本机 sudo 需密码，未擅自改动电源状态） |

---

## 4. 下一步待办（按顺序）

1. **git 提交**：配 `user.name` / `user.email` → `git add -A` → commit。
2. **推 GitHub**：用户建 Public 仓库（私有仓库 macOS runner 耗额度快），HTTPS + PAT（需 `repo` + `workflow` 权限）推送。
3. **跑 Actions**：`Build macOS 14.8 app` → Run workflow。观察两个最可能失败的点：
   - `macos-26` 镜像不存在或 Xcode 版本不带 Swift 6.2；
   - `.defaultIsolation(MainActor.self)` 等 Swift 6.2 特性带来的类型检查错误（本机无法预检）。
4. **修复编译错误**（若出现），优先看 `ChargingHelperManager.swift` 的 async/sendable 相关报错。
5. **装机验证**：
   ```bash
   sudo "/Library/Application Support/VoltWarden/charging-helper" --probe
   sudo "/Library/Application Support/VoltWarden/charging-helper" --test-pause   # 退出码 0 = 硬件写入成功
   sudo "/Library/Application Support/VoltWarden/charging-helper" --test-resume
   launchctl print system/com.srimanachanta.stasis.charging-helper.native | head -20
   ```
6. **掉帧复测**：`Instruments` 的 SwiftUI 模板或 `sudo powermetrics`，重点看首开 320ms 内。

---

## 5. 约束与注意事项（必须遵守）

- **仓库根 `CLAUDE.md` 的编码规范**：`@MainActor`、禁止 `!` 强制解包、用 `Task`/`async await` 而非 GCD、SMC 操作只能在特权助手内做、优先改现有文件而不是新建小文件。
- **SMC 键名**已确认：本机只有 `CHTE`（ui32，`01 00 00 00`=停充，`00 00 00 00`=允许充电）和 `CHIE`（hex_，1 字节）。**不要**再写 `CH0B` / `CH0C` 路径的假设。
- **不要**恢复 `ServiceManagement`：没有签名身份时它必然失败，且会让限充重新回到「装不上」的状态。
- **不要**恢复 Liquid Glass（`glassEffect` / `GlassEffectContainer` / `.glass` buttonStyle）：用户明确要求全部换毛玻璃，且它只在 macOS 26 生效，与本机无关还增加复杂度。
- **版本号**改动 `CFBundleVersion` 是刻意的：AppDelegate 用「已注册 build 号 ≠ 当前 build 号」触发助手重装，改代码后如果又动了助手，记得再提 build 号。
- 打包脚本 `scripts/package-app.sh` 会硬性校验「链接的 SDK 版本 == `xcrun --show-sdk-version`」，在 CI 上必须用同一个 Xcode 的 SDK，不要手工改这行。
- 探针源码备份在 `/tmp/smcprobe.c`，若被清掉可按第 1.1 节结果重新编译：`clang -O1 -w -o smcprobe smcprobe.c "$SRC/smc.c" -I"$SRC/include" -I"$SRC" -framework IOKit -framework CoreFoundation`，其中 `$SRC=Vendor/SMCKit/Sources/SMC`。

---

## 6. 关键代码位置速查

| 想找什么 | 位置 |
| --- | --- |
| 限充决策（到达上限停充） | `Stasis/Services/ChargeManager.swift:822` 起（`evaluate` 的 At / Above Limit 分支） |
| SMC 写入 CHTE | `SMCPower/SMCBattery.swift:403` 起（Legacy firmware: CH0B + CH0C 之后的 CHTE 写入分支） |
| 能力探测 | `SMCPower/SMCBattery.swift:78`（`probe()`） |
| 助手 XPC 校验 | `ChargingHelper/main.swift:195` 起（`teamIdentifier()` + 监听器校验） |
| 助手安装/卸载 | `Stasis/Services/ChargingHelperManager.swift:121`（`install()`）/ `:160` 起（`uninstall()`） |
| 毛玻璃表面 | `Stasis/Views/GlassStyle.swift` |
| Sankey 动画 | `Stasis/Views/PowerSankeyView.swift:55-95` |
| 弹窗显示 | `Stasis/StatusBarManager.swift:40-110` |
| 轮询节奏 | `Stasis/Services/BatteryService.swift:6-18`（`PowerPollingCadence`） |
