import Darwin
import Foundation

/// MCP `tools/call` 요청을 일반 macOS 로그인 세션에서 직접 실행하고 표준 `content` + `isError` 페이로드로 응답합니다.
enum ToolExecutor {
    static func execute(
        toolName: String,
        arguments: [String: JSONValue],
        port: UInt16 = MCPHTTPServer.defaultPort
    ) -> JSONValue {
        switch toolName {
        case "run_command":
            return executeRunCommand(arguments: arguments)
        case "manage_app":
            return executeManageApp(arguments: arguments)
        case "wda_screenshot":
            return executeWDAScreenshot(arguments: arguments, port: port)
        case "wda_act":
            return executeWDAAct(arguments: arguments, port: port)
        default:
            return toolResult(text: "알 수 없는 도구입니다: \(toolName)", isError: true)
        }
    }

    // MARK: - 0. check_status

    static func executeCheckStatus(port: UInt16, isPaused: Bool) -> JSONValue {
        let settings = AppSettingsStore.load()
        let statusLabel = isPaused ? "연결됨 (일시 차단 상태 — 메뉴바에서 차단 해제 필요)" : "연결됨 (정상 대기 중)"
        let rulesSummary: String
        if settings.folderRules.isEmpty {
            rulesSummary = "없음"
        } else if settings.folderRules.count <= 4 {
            rulesSummary = settings.folderRules
                .map { "\(PathAccessPolicy.displayPath($0.path))(\($0.access.displayName))" }
                .joined(separator: ", ")
        } else {
            rulesSummary = "\(settings.folderRules.count)개"
        }
        let authStatus = settings.requireAuthToken ? "토큰 인증 사용 중" : "미사용"
        let text = """
            상태: \(statusLabel)
            엔드포인트: http://\(MCPHTTPServer.defaultHost):\(port)/mcp
            앱: GCMD \(MCPServer.displayVersion) (PID: \(Darwin.getpid()))
            세션: \(HostEnvironment.realUserName) (\(HostEnvironment.realUserHomePath))
            인증: \(authStatus)
            폴더별 규칙: \(rulesSummary)
            """
        return toolResult(text: text, isError: false)
    }

    // MARK: - 1. run_command

    private static func executeRunCommand(arguments: [String: JSONValue]) -> JSONValue {
        guard let command = arguments["command"]?.stringValue else {
            return toolResult(text: "필수 인자 'command'가 누락되었습니다.", isError: true)
        }
        if let blockedReason = CommandSafetyPolicy.validate(command: command) {
            return toolResult(text: "보안 정책 차단: \(blockedReason)", isError: true)
        }

        let settings = AppSettingsStore.load()
        let cwd = PathAccessPolicy.normalizePath(
            arguments["cwd"]?.stringValue ?? HostEnvironment.realUserHomePath
        )
        guard isExistingDirectory(atPath: cwd) else {
            return toolResult(text: "작업 디렉터리가 존재하지 않습니다: \(cwd)", isError: true)
        }
        if let accessError = PathAccessPolicy.validateCommand(command, cwd: cwd, settings: settings) {
            return toolResult(text: "접근 권한 차단: \(accessError)", isError: true)
        }

        let timeout = arguments["timeout_seconds"]?.intValue ?? settings.defaultCommandTimeoutSeconds
        do {
            let result = try ProcessRunner.run(
                executablePath: "/bin/zsh",
                arguments: ["-c", command],
                workingDirectory: cwd,
                environment: HostEnvironment.buildCleanEnvironment(),
                timeoutSeconds: timeout
            )
            return formatExecutionSummary(header: command, cwd: cwd, result: result)
        } catch {
            return toolResult(text: "명령 실행 실패: \(error.localizedDescription)", isError: true)
        }
    }

    static func isExistingDirectory(atPath path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    static func formatExecutionSummary(
        header: String,
        cwd: String,
        result: ProcessRunner.ExecutionResult
    ) -> JSONValue {
        let elapsedFormatted = result.durationSeconds.formatted(
            .number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(2))
        )
        var sections: [String] = [
            "Command: \(header)",
            "Working Directory: \(cwd)",
            "Exit Code: \(result.exitCode)\(result.didTimeOut ? " (TIMED OUT)" : "")",
            "Duration: \(elapsedFormatted)s"
        ]
        if !result.stdout.isEmpty {
            sections.append("--- STDOUT ---\n\(result.stdout)")
        }
        if !result.stderr.isEmpty {
            sections.append("--- STDERR ---\n\(result.stderr)")
        }
        let isError = result.didTimeOut || result.exitCode != 0
        return toolResult(text: sections.joined(separator: "\n"), isError: isError)
    }

    static func toolResult(text: String, isError: Bool) -> JSONValue {
        toolResult(content: [textContent(text)], isError: isError)
    }

    static func toolResult(content: [JSONValue], isError: Bool) -> JSONValue {
        .object([
            "content": .array(content),
            "isError": .bool(isError)
        ])
    }

    static func textContent(_ text: String) -> JSONValue {
        .object([
            "type": .string("text"),
            "text": .string(text)
        ])
    }

    static func imageContent(base64Data: String, mimeType: String) -> JSONValue {
        .object([
            "type": .string("image"),
            "data": .string(base64Data),
            "mimeType": .string(mimeType)
        ])
    }
}
