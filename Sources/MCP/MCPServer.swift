import Foundation

/// JSON-RPC 2.0 기반 Model Context Protocol(MCP) 요청 라우터입니다.
enum MCPServer {
    static let serverName = "GCMD"

    static var serverVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.1"
    }

    static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    static var displayVersion: String {
        "v\(serverVersion) (\(buildNumber))"
    }

    static var compactVersion: String {
        "v\(serverVersion)(\(buildNumber))"
    }

    struct ExecutionContext: Sendable {
        let port: UInt16
        let isPaused: Bool
        let onRequestStarted: @Sendable (String, String) -> Void
        let onRequestFinished: @Sendable (ExecutionLogEntry) -> Void
    }

    private static let supportedProtocolVersions: [String] = [
        "2025-06-18",
        "2025-03-26",
        "2024-11-05"
    ]

    static func handleIncoming(_ message: JSONValue, context: ExecutionContext) -> JSONValue? {
        if case .array(let batch) = message {
            let responses = batch.compactMap { handleSingleMessage($0, context: context) }
            return responses.isEmpty ? nil : .array(responses)
        }
        return handleSingleMessage(message, context: context)
    }

    private static func handleSingleMessage(
        _ message: JSONValue,
        context: ExecutionContext
    ) -> JSONValue? {
        guard let object = message.objectValue,
              let method = object["method"]?.stringValue else {
            if let id = message["id"] {
                return makeErrorResponse(id: id, code: -32600, message: "Invalid JSON-RPC request")
            }
            return nil
        }
        guard let requestID = object["id"] else {
            // Notification (응답 불필요)
            return nil
        }
        let params = object["params"]?.objectValue ?? [:]
        return dispatchRequest(id: requestID, method: method, params: params, context: context)
    }

    private static func dispatchRequest(
        id: JSONValue,
        method: String,
        params: [String: JSONValue],
        context: ExecutionContext
    ) -> JSONValue {
        switch method {
        case "initialize":
            return makeInitializeResponse(id: id, params: params)
        case "ping":
            return makeSuccessResponse(id: id, result: .object([:]))
        case "tools/list":
            return makeSuccessResponse(id: id, result: .object(["tools": ToolDefinitions.allTools]))
        case "tools/call":
            return handleToolCall(id: id, params: params, context: context)
        case "resources/list":
            return makeSuccessResponse(id: id, result: .object(["resources": .array([])]))
        case "prompts/list":
            return makeSuccessResponse(id: id, result: .object(["prompts": .array([])]))
        default:
            return makeErrorResponse(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private static func makeInitializeResponse(id: JSONValue, params: [String: JSONValue]) -> JSONValue {
        let requestedVersion = params["protocolVersion"]?.stringValue ?? "2025-03-26"
        let negotiatedVersion = Self.supportedProtocolVersions.contains(requestedVersion)
            ? requestedVersion
            : "2025-03-26"
        let guide = "macOS 로컬 프로젝트 빌드(./run.sh), Keychain 코드 서명, "
            + "앱 실행·종료, 로컬 명령 실행 및 WDA 제어·스크린샷 캡처를 담당하는 GCMD MCP 서버입니다. "
            + "WDA 화면 조작(tap/swipe/type_text/wait)에는 `wda_act`를, 단순 화면 캡처에는 `wda_screenshot`을 사용하세요. "
            + "사용자가 추가 지시나 파라미터 없이 호출하면 `check_status` 도구를 호출해 현재 접속 상태를 반환하세요."
        return makeSuccessResponse(
            id: id,
            result: .object([
                "protocolVersion": .string(negotiatedVersion),
                "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
                "serverInfo": .object([
                    "name": .string(Self.serverName),
                    "title": .string(Self.serverName),
                    "version": .string(Self.serverVersion)
                ]),
                "instructions": .string(guide)
            ])
        )
    }

    private static func handleToolCall(
        id: JSONValue,
        params: [String: JSONValue],
        context: ExecutionContext
    ) -> JSONValue {
        guard let toolName = params["name"]?.stringValue else {
            return makeErrorResponse(id: id, code: -32602, message: "Missing tool 'name' parameter")
        }
        let toolArgs = params["arguments"]?.objectValue ?? [:]

        if toolName == "check_status" {
            let statusResult = ToolExecutor.executeCheckStatus(port: context.port, isPaused: context.isPaused)
            return makeSuccessResponse(id: id, result: statusResult)
        }

        if context.isPaused {
            let blocked = ToolExecutor.toolResult(
                text: "GCMD 메뉴바 앱이 '일시 차단' 상태입니다. 메뉴바에서 차단을 해제한 뒤 다시 시도해 주세요.",
                isError: true
            )
            return makeSuccessResponse(id: id, result: blocked)
        }

        let summary = summarizeRequest(toolName: toolName, arguments: toolArgs)
        context.onRequestStarted(toolName, summary)
        let started = ContinuousClock.now
        let result = ToolExecutor.execute(toolName: toolName, arguments: toolArgs, port: context.port)
        let elapsed = started.duration(to: ContinuousClock.now)
        let durationSeconds = Double(elapsed.components.seconds) + (Double(elapsed.components.attoseconds) / 1e18)

        let entry = ExecutionLogEntry(
            toolName: toolName,
            summary: summary,
            durationSeconds: durationSeconds,
            isError: result["isError"]?.boolValue ?? false,
            outputPreview: extractTextPreview(from: result)
        )
        context.onRequestFinished(entry)
        return makeSuccessResponse(id: id, result: result)
    }

    private static func summarizeRequest(toolName: String, arguments: [String: JSONValue]) -> String {
        switch toolName {
        case "run_project":
            let path = arguments["project_path"]?.stringValue ?? ""
            let folder = URL(filePath: path).lastPathComponent
            let mode = arguments["mode"]?.stringValue ?? "debug"
            return "\(folder.isEmpty ? path : folder) (\(mode))"
        case "run_command":
            let cmd = arguments["command"]?.stringValue ?? ""
            return cmd.count > 48 ? String(cmd.prefix(48)) + "…" : cmd
        case "manage_app":
            let action = arguments["action"]?.stringValue ?? ""
            let target = arguments["target"]?.stringValue ?? ""
            return "\(action) · \(URL(filePath: target).lastPathComponent)"
        case "wda_screenshot":
            let rawURL = arguments["wda_url"]?.stringValue ?? ""
            let hostLabel = URL(string: rawURL)?.host() ?? rawURL
            let format = (arguments["format"]?.stringValue ?? "jpeg").lowercased()
            let mode = (arguments["output_mode"]?.stringValue ?? "image").lowercased()
            return "\(hostLabel) (\(format), \(mode))"
        case "wda_act":
            let rawURL = arguments["wda_url"]?.stringValue ?? ""
            let hostLabel = URL(string: rawURL)?.host() ?? rawURL
            let count = arguments["actions"]?.arrayValue?.count ?? 0
            let uiFlag = (arguments["return_ui_summary"]?.boolValue == true) ? ", ui" : ""
            return "\(hostLabel) (\(count) actions\(uiFlag))"
        default:
            return toolName
        }
    }

    private static func extractTextPreview(from toolResult: JSONValue) -> String {
        guard case .array(let items) = toolResult["content"] else {
            return ""
        }
        if let textBlock = items.first(where: { $0["type"]?.stringValue == "text" }),
           let firstText = textBlock["text"]?.stringValue {
            let trimmed = firstText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count > 600 {
                return String(trimmed.prefix(600)) + "\n…"
            }
            return trimmed
        }
        if let imageBlock = items.first(where: { $0["type"]?.stringValue == "image" }) {
            let mime = imageBlock["mimeType"]?.stringValue ?? "image"
            let approxBytes = (imageBlock["data"]?.stringValue?.count ?? 0) * 3 / 4
            let kb = max(1, approxBytes / 1024)
            return "[\(mime) · ~\(kb) KB]"
        }
        return ""
    }

    static func makeSuccessResponse(id: JSONValue, result: JSONValue) -> JSONValue {
        .object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "result": result
        ])
    }

    static func makeErrorResponse(id: JSONValue, code: Int64, message: String) -> JSONValue {
        .object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "error": .object([
                "code": .int(code),
                "message": .string(message)
            ])
        ])
    }
}
