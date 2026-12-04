import Foundation
import Observation
import os.log

enum ChargingHelperStatus {
    case notInstalled
    case requiresApproval
    case installed
}

nonisolated enum ChargingHelperInstallError: LocalizedError {
    case bundledHelperMissing(String)
    case commandFailed(Int32, String)
    case verificationFailed

    var errorDescription: String? {
        switch self {
        case let .bundledHelperMissing(path):
            return "App 包内的充电助手缺失：\(path)"
        case let .commandFailed(code, message):
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "安装充电服务失败（退出码 \(code)）。"
                : "安装充电服务失败（退出码 \(code)）：\(detail)"
        case .verificationFailed:
            return "充电服务安装后未通过校验，请重试。"
        }
    }
}

enum ChargingHelperRefreshPolicy {
    static func shouldRefresh(manageCharging: Bool, hasObservedPowerSource: Bool,
                              adapterConnected: Bool, registeredBuild: String?,
                              currentBuild: String) -> Bool {
        manageCharging && hasObservedPowerSource && !adapterConnected &&
            registeredBuild != currentBuild
    }
}

@MainActor
@Observable
class ChargingHelperManager {

    static let shared =
        ChargingHelperManager()

    // MARK: - Constants

    private static let machServiceName =
        "com.srimanachanta.stasis.charging-helper.native"

    private static let daemonLabel =
        "com.srimanachanta.stasis.charging-helper.native"

    private static let daemonDirectory =
        "/Library/Application Support/VoltWarden"

    private static let installedHelperPath =
        "/Library/Application Support/VoltWarden/charging-helper"

    private static let installedPlistPath =
        "/Library/LaunchDaemons/com.srimanachanta.stasis.charging-helper.native.plist"

    private static let bundledHelperRelativePath =
        "Contents/Library/LaunchDaemons/charging-helper"

    // MARK: - State

    private var connection:
        NSXPCConnection?

    private let logger = Logger(
        subsystem:
            "com.srimanachanta.stasis",
        category:
            "ChargingHelperManager"
    )

    private(set) var helperStatus:
        ChargingHelperStatus

    // MARK: - Status

    /*
     这里不再使用 ServiceManagement。

     本地构建和云构建出来的是 ad-hoc 签名的 App，
     SMAppService 既要求可用的签名身份，
     守护进程这一侧还会用 Team ID 校验客户端，
     两边都满足不了，充电助手就永远装不上，
     充电上限也就永远不会生效。

     改成普通的 /Library/LaunchDaemons 服务：
     安装需要一次管理员授权，
     之后登录即随系统启动，不再需要额外批准。
     */

    var isInstalled: Bool {
        Self.daemonFilesInstalled()
    }

    var isRegistered: Bool {
        Self.daemonFilesInstalled()
    }

    private static func daemonFilesInstalled() -> Bool {
        let manager = FileManager.default
        return manager.isExecutableFile(atPath: installedHelperPath)
            && manager.fileExists(atPath: installedPlistPath)
    }

    // MARK: - Init

    private init() {
        helperStatus =
            Self.daemonFilesInstalled() ? .installed : .notInstalled
    }

    // MARK: - Install

    func install() async throws {

        logger.info(
            "Installing charging helper launch daemon"
        )

        guard
            let helperSource = Self.bundledHelperURL()
        else {
            throw ChargingHelperInstallError.bundledHelperMissing(
                Self.bundledHelperRelativePath
            )
        }

        let plistURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("voltwarden-daemon-\(UUID().uuidString).plist")
        try Self.daemonPlist.write(to: plistURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: plistURL) }

        try await Self.runPrivilegedShell(
            Self.installScript(
                helperSource: helperSource.path,
                plistSource: plistURL.path
            )
        )

        refreshStatus()

        guard helperStatus == .installed else {
            throw ChargingHelperInstallError.verificationFailed
        }

        logger.info(
            "Charging helper launch daemon installed"
        )
    }

    // MARK: - Uninstall

    func uninstall() async throws {

        logger.info(
            "Removing charging helper launch daemon"
        )

        disconnect()

        try await Self.runPrivilegedShell(
            Self.uninstallScript()
        )

        helperStatus =
            .notInstalled
    }

    // MARK: - Refresh Status

    func refreshStatus() {
        helperStatus =
            Self.daemonFilesInstalled() ? .installed : .notInstalled
    }

    // MARK: - Daemon Installation

    private static func bundledHelperURL() -> URL? {
        let manager = FileManager.default
        let bundled = Bundle.main.bundleURL
            .appendingPathComponent(bundledHelperRelativePath)

        if manager.isExecutableFile(atPath: bundled.path) {
            return bundled
        }

        // swift run 时没有 App 包，退回到可执行文件同目录。
        if let executable = Bundle.main.executableURL {
            let sibling = executable
                .deletingLastPathComponent()
                .appendingPathComponent("charging-helper")

            if manager.isExecutableFile(atPath: sibling.path) {
                return sibling
            }
        }

        return nil
    }

    private static var daemonPlist: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        <key>Label</key><string>\(daemonLabel)</string>
        <key>ProgramArguments</key><array><string>\(installedHelperPath)</string></array>
        <key>MachServices</key><dict><key>\(daemonLabel)</key><true/></dict>
        <key>RunAtLoad</key><false/>
        <key>ThrottleInterval</key><integer>1</integer>
        </dict>
        </plist>
        """
    }

    private static func installScript(
        helperSource: String,
        plistSource: String
    ) -> String {
        """
        #!/bin/bash
        set -eu

        HELPER_SOURCE=\(shellQuoted(helperSource))
        PLIST_SOURCE=\(shellQuoted(plistSource))
        HELPER_DIRECTORY=\(shellQuoted(daemonDirectory))
        HELPER_DESTINATION=\(shellQuoted(installedHelperPath))
        PLIST_DESTINATION=\(shellQuoted(installedPlistPath))
        LABEL=\(shellQuoted(daemonLabel))

        /bin/mkdir -p "$HELPER_DIRECTORY"
        /usr/sbin/chown root:wheel "$HELPER_DIRECTORY"
        /bin/chmod 0755 "$HELPER_DIRECTORY"

        /usr/bin/install -m 0755 -o root -g wheel "$HELPER_SOURCE" "$HELPER_DESTINATION"
        /usr/bin/install -m 0644 -o root -g wheel "$PLIST_SOURCE" "$PLIST_DESTINATION"

        /bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
        /bin/launchctl bootstrap system "$PLIST_DESTINATION"
        /bin/launchctl enable "system/$LABEL" >/dev/null 2>&1 || true

        exit 0
        """
    }

    private static func uninstallScript() -> String {
        """
        #!/bin/bash
        set -u

        HELPER_DIRECTORY=\(shellQuoted(daemonDirectory))
        HELPER_DESTINATION=\(shellQuoted(installedHelperPath))
        PLIST_DESTINATION=\(shellQuoted(installedPlistPath))
        LABEL=\(shellQuoted(daemonLabel))

        /bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
        /bin/rm -f "$PLIST_DESTINATION"
        /bin/rm -f "$HELPER_DESTINATION"
        /bin/rmdir "$HELPER_DIRECTORY" >/dev/null 2>&1 || true

        exit 0
        """
    }

    private static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 通过系统管理员授权执行一段脚本；授权窗口由 macOS 自己弹出。
    nonisolated private static func runPrivilegedShell(
        _ script: String
    ) async throws {

        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("voltwarden-install-\(UUID().uuidString).sh")

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: scriptURL.path
        )
        defer { try? FileManager.default.removeItem(at: scriptURL) }

        let scriptPath = scriptURL.path
        let result = try await Task.detached(priority: .userInitiated) {
            () throws -> (status: Int32, output: String) in

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = [
                "-e", "on run argv",
                "-e", "do shell script \"/bin/bash \" & quoted form of item 1 of argv with administrator privileges",
                "-e", "end run",
                scriptPath,
            ]

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            try process.run()

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            return (
                process.terminationStatus,
                String(decoding: data, as: UTF8.self)
            )
        }.value

        guard result.status == 0 else {
            throw ChargingHelperInstallError.commandFailed(
                result.status,
                result.output
            )
        }
    }

    // MARK: - XPC Error Callback

    /// NSXPC invokes its error block on an internal XPC queue.
    /// Build the outer callback in a nonisolated context so Swift 6
    /// does not require the XPC queue itself to be MainActor.
    nonisolated private static func makeProxyErrorHandler(
        manager: ChargingHelperManager,
        errorHandler:
            @escaping @Sendable
            (Error) -> Void
    ) -> @Sendable (Error) -> Void {

        return {
            [weak manager]
            error in

            Task {
                @MainActor in

                manager?
                    .logger
                    .error(
                        """
                        Charging helper \
                        proxy error: \
                        \(error.localizedDescription)
                        """
                    )

                errorHandler(
                    error
                )
            }
        }
    }

    // MARK: - Get Helper

    func getHelper(
        errorHandler:
            @escaping @Sendable
            (Error) -> Void
    ) -> ChargingHelperProtocol? {

        if connection == nil {
            connect()
        }

        guard
            let connection
        else {
            logger.error(
                """
                Charging helper connection \
                is unavailable
                """
            )

            return nil
        }

        let proxyErrorHandler =
            Self.makeProxyErrorHandler(
                manager: self,
                errorHandler: errorHandler
            )

        return
            connection
            .remoteObjectProxyWithErrorHandler(
                proxyErrorHandler
            )
            as? ChargingHelperProtocol

    }

    // MARK: - Connect

    private func connect() {

        // 已经有有效连接时不要重复创建。

        guard connection == nil else {
            return
        }

        logger.info(
            """
            Setting up XPC connection \
            to charging helper daemon
            """
        )

        let newConnection =
            NSXPCConnection(
                machServiceName:
                    Self.machServiceName,

                options:
                    .privileged
            )

        newConnection
            .remoteObjectInterface =
            NSXPCInterface(
                with:
                    ChargingHelperProtocol.self
            )

        // MARK: Invalidation

        newConnection
            .invalidationHandler =
        { [weak self, weak newConnection] in

            Task {
                @MainActor in

                guard
                    let self
                else {
                    return
                }

                self.logger.warning(
                    """
                    Charging helper XPC \
                    connection invalidated
                    """
                )

                /*
                 非常重要：

                 只允许“当前仍然是这条连接”的
                 invalidation 回调清空 connection。

                 例如：

                 旧连接 A
                 ↓
                 新连接 B 已建立
                 ↓
                 A 的 invalidation 晚到一步

                 旧版：
                 self.connection = nil

                 会把 B 也误清掉。

                 现在：
                 只有 self.connection === A
                 才清除。
                 */

                guard
                    let newConnection,
                    self.connection
                        === newConnection
                else {
                    self.logger.debug(
                        """
                        Ignoring stale \
                        invalidation callback
                        """
                    )

                    return
                }

                self.connection =
                    nil
            }
        }

        // MARK: Interruption

        newConnection
            .interruptionHandler =
        { [weak self, weak newConnection] in

            Task {
                @MainActor in

                guard
                    let self
                else {
                    return
                }

                guard
                    let newConnection,
                    self.connection
                        === newConnection
                else {
                    return
                }

                /*
                 这里和旧版本最大的不同：

                 interruption
                 ≠
                 invalidation

                 interruption 有可能只是：

                 - 系统瞬时调度
                 - helper 暂时不可响应
                 - sleep / wake
                 - XPC 临时通信中断

                 NSXPCConnection 有机会自己恢复。

                 所以这里绝对不要：

                 self.connection = nil

                 否则可能人为制造一次真正的
                 connection invalidation。
                 */

                self.logger.warning(
                    """
                    Charging helper XPC \
                    connection interrupted; \
                    keeping connection alive
                    """
                )
            }
        }

        // 先保存引用，
        // 再 resume。

        connection =
            newConnection

        newConnection.resume()

        logger.info(
            """
            Charging helper XPC \
            connection resumed
            """
        )
    }

    // MARK: - Disconnect

    func disconnect() {

        guard
            let currentConnection =
                connection
        else {
            return
        }

        logger.info(
            """
            Disconnecting charging helper \
            XPC connection
            """
        )

        /*
         先把本地引用清空，
         再 invalidate。

         这样 invalidationHandler
         回来以后会识别为旧连接，
         不会再次影响新的连接。
         */

        connection =
            nil

        currentConnection
            .invalidationHandler =
            nil

        currentConnection
            .interruptionHandler =
            nil

        currentConnection
            .invalidate()
    }
}
