import Darwin
import Foundation

/// `ToolExecutor`의 macOS `.app` 번들 실행·종료·상태 조회(`manage_app`) 확장입니다.
extension ToolExecutor {
    static func executeManageApp(arguments: [String: JSONValue]) -> JSONValue {
        guard let action = arguments["action"]?.stringValue,
              let rawTarget = arguments["target"]?.stringValue else {
            return toolResult(text: "필수 인자 'action' 또는 'target'이 누락되었습니다.", isError: true)
        }

        let expandedTarget = HostEnvironment.expandPath(rawTarget)
        let isBundlePath = expandedTarget.hasSuffix(".app") || expandedTarget.contains("/")
        if isBundlePath,
           let accessError = PathAccessPolicy.validatePathAccess(expandedTarget, requiresWrite: false) {
            return toolResult(text: "접근 권한 차단: \(accessError)", isError: true)
        }
        let appName = isBundlePath
            ? URL(filePath: expandedTarget).deletingPathExtension().lastPathComponent
            : expandedTarget
        let env = HostEnvironment.buildCleanEnvironment()
        let bundleOpt = isBundlePath ? expandedTarget : nil

        switch action {
        case "launch":
            return launchTargetApp(
                expandedTarget: expandedTarget,
                appName: appName,
                isBundlePath: isBundlePath,
                newInstance: arguments["new_instance"]?.boolValue == true,
                env: env
            )
        case "quit":
            return quitTargetApp(appName: appName, env: env)
        case "status":
            return toolResult(text: inspectAppStatus(appName: appName, bundlePath: bundleOpt, env: env), isError: false)
        default:
            return toolResult(text: "지원하지 않는 action입니다: \(action)", isError: true)
        }
    }

    private static func launchTargetApp(
        expandedTarget: String,
        appName: String,
        isBundlePath: Bool,
        newInstance: Bool,
        env: [String: String]
    ) -> JSONValue {
        if isBundlePath, !FileManager.default.fileExists(atPath: expandedTarget) {
            return toolResult(text: "실행할 앱 번들을 찾을 수 없습니다: \(expandedTarget)", isError: true)
        }
        var openArgs = newInstance ? ["-n"] : []
        if isBundlePath {
            openArgs.append(expandedTarget)
        } else {
            openArgs.append(contentsOf: ["-a", appName])
        }
        do {
            let home = HostEnvironment.realUserHomePath
            let launchRes = try ProcessRunner.run(
                executablePath: "/usr/bin/open",
                arguments: openArgs,
                workingDirectory: home,
                environment: env,
                timeoutSeconds: 15
            )
            guard launchRes.exitCode == 0 else {
                return formatExecutionSummary(
                    header: "open \(openArgs.joined(separator: " "))",
                    cwd: home,
                    result: launchRes
                )
            }
            usleep(600_000)
            let statusText = inspectAppStatus(
                appName: appName,
                bundlePath: isBundlePath ? expandedTarget : nil,
                env: env
            )
            return toolResult(text: "앱 실행 완료 (\(expandedTarget))\n\(statusText)", isError: false)
        } catch {
            return toolResult(text: "앱 실행 실패: \(error.localizedDescription)", isError: true)
        }
    }

    private static func quitTargetApp(appName: String, env: [String: String]) -> JSONValue {
        let home = HostEnvironment.realUserHomePath
        let escapedAppName = appName
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let quitScript = "if application \"\(escapedAppName)\" is running then tell application \"\(escapedAppName)\" to quit"
        _ = try? ProcessRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", quitScript],
            workingDirectory: home,
            environment: env,
            timeoutSeconds: 10
        )
        usleep(600_000)
        let uidString = String(Darwin.getuid())
        let check = try? ProcessRunner.run(
            executablePath: "/usr/bin/pgrep",
            arguments: ["-u", uidString, "-x", appName],
            workingDirectory: home,
            environment: env,
            timeoutSeconds: 5
        )
        if check?.exitCode == 0 {
            _ = try? ProcessRunner.run(
                executablePath: "/usr/bin/pkill",
                arguments: ["-TERM", "-u", uidString, "-x", appName],
                workingDirectory: home,
                environment: env,
                timeoutSeconds: 5
            )
        }
        return toolResult(text: "'\(appName)' 종료 요청을 완료했습니다.", isError: false)
    }

    private static func inspectAppStatus(appName: String, bundlePath: String?, env: [String: String]) -> String {
        let uidString = String(Darwin.getuid())
        let pidResult = try? ProcessRunner.run(
            executablePath: "/usr/bin/pgrep",
            arguments: ["-u", uidString, "-x", appName],
            workingDirectory: HostEnvironment.realUserHomePath,
            environment: env,
            timeoutSeconds: 5
        )
        let pids = (pidResult?.stdout ?? "")
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .joined(separator: ", ")

        var lines = ["프로세스 상태: \(pids.isEmpty ? "미실행" : "실행 중 (PID: \(pids))")"]
        if let bundlePath, let bundleSummary = readBundleSummary(atPath: bundlePath) {
            lines.append("번들 정보: \(bundleSummary)")
        }
        return lines.joined(separator: "\n")
    }

    private static func readBundleSummary(atPath bundlePath: String) -> String? {
        let infoPlistURL = URL(filePath: bundlePath, directoryHint: .isDirectory)
            .appending(path: "Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let raw = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
              let plist = raw as? [String: Any] else {
            return nil
        }
        let shortVer = plist["CFBundleShortVersionString"] as? String ?? "?"
        let buildVer = plist["CFBundleVersion"] as? String ?? "?"
        let bundleID = plist["CFBundleIdentifier"] as? String ?? "?"
        return "\(bundleID) v\(shortVer) (Build \(buildVer))"
    }
}
