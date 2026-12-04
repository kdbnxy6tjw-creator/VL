# 云构建与安装（macOS 14.8）

这份构建脚本把源码放到 GitHub 的 macOS 机器上编译，
本机不需要 Xcode 26，也不需要开发者证书。

## 一、为什么需要云构建

- 源码要求 `swift-tools-version 6.2`，只有 Xcode 26 起才带这个 Swift 版本；
- Xcode 26 要求 macOS 15.6 以上，macOS 14.8 装不了；
- 因此本机只能编译出旧工具链的结果，必须让 GitHub 的 `macos-26` 机器来编。

App 的部署目标是 14.8，编出来的包可以直接在这台机器上运行。

## 二、触发构建

1. 把仓库推到 GitHub（`main` 分支或任意 tag）。
2. 打开仓库的 Actions 页面，选择 **Build macOS 14.8 app**。
3. 点 **Run workflow**。
   - `runner` 默认 `macos-26`，需要换镜像时改这里；
   - `run_tests` 勾上会额外跑 `swift test`。
4. 构建完成后在运行记录的 **Artifacts** 里下载
   `VoltWarden-v1.7-arm64-<commit>.zip`，旁边还有 sha256 校验文件。

推 `v*` 形式的 tag 时，同一个 workflow 会直接把 zip 发到 Releases。

## 三、安装

1. 解压得到 `VoltWarden.app`，拖进 `/Applications`。
2. 因为是自己构建、没有苹果公证，首次打开前去掉隔离标记：

   ```bash
   xattr -dr com.apple.quarantine /Applications/VoltWarden.app
   ```

3. 双击打开，菜单栏出现电池图标（Dock 里没有图标是正常的）。
4. 点菜单栏图标 → 设置 → 充电管理，打开「管理充电」。
5. 系统会弹一次要管理员密码的窗口。**注意：弹窗标题是「osascript 想要做出更改」**，
   这是 macOS 对脚本授权窗口的固定叫法，输本机密码即可。
   这一步会安装常驻的充电服务：

   - 可执行文件：`/Library/Application Support/VoltWarden/charging-helper`
   - 启动配置：`/Library/LaunchDaemons/com.srimanachanta.stasis.charging-helper.native.plist`

   装完之后随系统自动启动，不会再要求授权，也不需要到「登录项与扩展」里批准。

6. 回到设置，把滑块拖到目标电量（例如 75%）。

## 四、怎么确认限充真的生效

装好服务之后，可以直接用助手自带的调试命令确认硬件到底吃不吃这条命令：

```bash
sudo "/Library/Application Support/VoltWarden/charging-helper" --probe
sudo "/Library/Application Support/VoltWarden/charging-helper" --test-pause
sudo "/Library/Application Support/VoltWarden/charging-helper" --test-resume
```

- `--probe` 打印这台机器走的是哪条控制后端（`CHTE` 还是 `CH0B+CH0C`）、
  以及强制放电是否支持；
- `--test-pause` 停充并回读校验，退出码 0 表示硬件确实写进去了；
- `--test-resume` 恢复充电。

再配合日志看运行状态：

```bash
launchctl print system/com.srimanachanta.stasis.charging-helper.native | head -20
log show --last 10m --predicate 'subsystem == "com.srimanachanta.stasis"' | tail -40
```

- 电量到目标后，插着电也会显示「已停止充电」，`pmset -g batt` 里电流降到接近 0；
- 助手日志里能看到 `Requested charging inhibited: true`。

这台 M1（MacBookAir10,1 / macOS 14.8.9）实测的 SMC 键：
`CHTE` 存在（ui32），`CH0B`、`CH0C`、`CH0I`、`BCLM`、`CHWA` 都不存在，
`CHIE` 存在。所以限充只能走 `CHTE` 这一条路，代码里已经按这个顺序判断。

## 五、卸载充电服务

设置里关掉「管理充电」会同时删除守护进程和可执行文件。
如果 App 已经删了，手动清理：

```bash
sudo launchctl bootout system/com.srimanachanta.stasis.charging-helper.native
sudo rm -f /Library/LaunchDaemons/com.srimanachanta.stasis.charging-helper.native.plist
sudo rm -rf "/Library/Application Support/VoltWarden"
```

## 六、要正式签名发布时

在仓库 Secrets 里配置下面几项，workflow 会自动切换成正式签名：

| Secret | 用途 |
| --- | --- |
| `MACOS_CERTIFICATE_P12` | 导出的 .p12，base64 编码 |
| `MACOS_CERTIFICATE_PASSWORD` | .p12 密码 |
| `SIGN_IDENTITY` | 例如 `Developer ID Application: Your Name (TEAMID)` |

没配置时用 ad-hoc 签名（`-`），功能和正式签名一致，
只是别人下载后需要手动去隔离标记。
