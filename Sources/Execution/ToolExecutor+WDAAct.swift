import CoreGraphics
import Foundation

/// `wda_url`별 활성 WDA 세션 ID와 논리 해상도(pt)를 캐싱하는 스레드 안전 저장소입니다.
final class WDASessionCache: @unchecked Sendable {
    struct Entry: Sendable {
        let sessionID: String
        let windowSizePt: CGSize?
    }

    static let shared = WDASessionCache()

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    private init() {}

    func get(baseURL: URL) -> Entry? {
        let key = baseURL.absoluteString
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    func set(baseURL: URL, entry: Entry) {
        let key = baseURL.absoluteString
        lock.lock()
        entries[key] = entry
        lock.unlock()
    }

    func invalidate(baseURL: URL) {
        let key = baseURL.absoluteString
        lock.lock()
        entries.removeValue(forKey: key)
        lock.unlock()
    }
}

/// `ToolExecutor`의 WebDriverAgent(WDA) 배치 조작(`wda_act`) 확장입니다.
extension ToolExecutor {
    private enum WDAAction {
        case tapPoint(x: Double, y: Double)
        case tapLabel(label: String, matchContains: Bool)
        case swipe(fromX: Double, fromY: Double, toX: Double, toY: Double, durationMs: Int)
        case typeText(text: String)
        case wait(ms: Int)

        var shortDescription: String {
            switch self {
            case .tapPoint(let x, let y):
                return "tap(\(Int(x.rounded())), \(Int(y.rounded())) pt)"
            case .tapLabel(let label, let contains):
                return "tap(label\(contains ? "~" : "=")\"\(label)\")"
            case .swipe(let x1, let y1, let x2, let y2, let ms):
                return "swipe(\(Int(x1.rounded())),\(Int(y1.rounded()))->\(Int(x2.rounded())),\(Int(y2.rounded())) pt, \(ms)ms)"
            case .typeText(let text):
                let preview = text.count > 24 ? String(text.prefix(24)) + "…" : text
                return "type_text(\"\(preview)\")"
            case .wait(let ms):
                return "wait(\(ms)ms)"
            }
        }
    }

    private enum WDAActionError: Error {
        case sessionExpired(String)
        case failed(String)

        var text: String {
            switch self {
            case .sessionExpired(let msg), .failed(let msg):
                return msg
            }
        }
    }

    static func executeWDAAct(arguments: [String: JSONValue], port: UInt16 = MCPHTTPServer.defaultPort) -> JSONValue {
        guard let rawURL = arguments["wda_url"]?.stringValue,
              !rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return toolResult(text: "필수 인자 'wda_url'이 누락되었습니다.", isError: true)
        }

        guard let baseURL = buildWDABaseURL(rawURL: rawURL) else {
            return toolResult(text: "유효하지 않은 WDA URL입니다(http/https만 허용): \(rawURL)", isError: true)
        }

        let explicitSessionID = arguments["session_id"]?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionOverride = (explicitSessionID?.isEmpty == false) ? explicitSessionID : nil

        let rawActions = arguments["actions"]?.arrayValue ?? []
        var parsedActions: [WDAAction] = []
        parsedActions.reserveCapacity(rawActions.count)
        for (index, item) in rawActions.enumerated() {
            switch parseWDAAction(item, index: index + 1) {
            case .success(let action):
                parsedActions.append(action)
            case .failure(let error):
                return toolResult(text: error.text, isError: true)
            }
        }

        let settleMs = wdaClamp(arguments["settle_ms"]?.intValue ?? 300, min: 0, max: 5000)
        let explicitReturnScreenshot = arguments["return_screenshot"]?.boolValue
        let returnUISummary = arguments["return_ui_summary"]?.boolValue ?? true
        let uiSummaryLimit = wdaClamp(arguments["ui_summary_limit"]?.intValue ?? 40, min: 1, max: 120)
        let timeoutSeconds = wdaClamp(arguments["timeout_seconds"]?.intValue ?? 15, min: 3, max: 60)

        let formatRaw = (arguments["format"]?.stringValue ?? "jpeg").lowercased()
        guard let format = WDAScreenshotFormat(rawValue: formatRaw) else {
            return toolResult(text: "지원하지 않는 format 값입니다(jpeg 또는 png): \(formatRaw)", isError: true)
        }

        let outputModeRaw = (arguments["output_mode"]?.stringValue ?? "image").lowercased()
        guard let outputMode = WDAOutputMode(rawValue: outputModeRaw) else {
            return toolResult(text: "지원하지 않는 output_mode 값입니다(image, file, both): \(outputModeRaw)", isError: true)
        }

        let maxDimension = wdaClamp(arguments["max_dimension"]?.intValue ?? 1280, min: 0, max: 4096)
        let quality = wdaClamp(arguments["quality"]?.intValue ?? 80, min: 10, max: 100)
        let rawSavePath = arguments["save_path"]?.stringValue

        let totalStarted = ContinuousClock.now
        var sessionEntry: WDASessionCache.Entry
        switch resolveWDASession(baseURL: baseURL, explicitSessionID: sessionOverride, timeoutSeconds: timeoutSeconds) {
        case .success(let entry):
            sessionEntry = entry
        case .failure(let error):
            return toolResult(text: error.text, isError: true)
        }

        let sessionMs = elapsedMs(since: totalStarted)
        var completedDescriptions: [String] = []
        var failedMessage: String?
        let actionsStarted = ContinuousClock.now

        for (index, action) in parsedActions.enumerated() {
            let stepNumber = index + 1
            let stepStarted = ContinuousClock.now
            let stepOutcome = runActionWithSessionRecovery(
                action: action,
                baseURL: baseURL,
                sessionEntry: &sessionEntry,
                allowSessionRecovery: sessionOverride == nil,
                timeoutSeconds: timeoutSeconds
            )
            switch stepOutcome {
            case .success:
                completedDescriptions.append("#\(stepNumber) \(action.shortDescription) \(elapsedMs(since: stepStarted))ms")
            case .failure(let error):
                failedMessage = "Step \(stepNumber)/\(parsedActions.count) 실패 [\(action.shortDescription)]: \(error.text)"
                break
            }
            if failedMessage != nil {
                break
            }
        }

        let actionsMs = elapsedMs(since: actionsStarted)
        var actualSettleMs = 0
        if failedMessage == nil, !parsedActions.isEmpty, settleMs > 0 {
            let settleStarted = ContinuousClock.now
            Thread.sleep(forTimeInterval: Double(settleMs) / 1000.0)
            actualSettleMs = elapsedMs(since: settleStarted)
        }

        // 기본값(nil)일 때는 성공 시 스크린샷을 생략하고, 실패 시에는 원인 확인용 스크린샷을 자동 캡처한다.
        let shouldCaptureScreenshot = explicitReturnScreenshot ?? (failedMessage != nil)
        let screenshotStarted = ContinuousClock.now

        var captureOutcome: WDAScreenshotCaptureOutcome?
        var captureWarning: String?
        if shouldCaptureScreenshot {
            if let shotURL = buildWDAScreenshotURL(rawURL: baseURL.absoluteString, sessionID: sessionEntry.sessionID) {
                switch captureWDAScreenshot(
                    targetURL: shotURL,
                    format: format,
                    outputMode: outputMode,
                    maxDimension: maxDimension,
                    quality: quality,
                    timeoutSeconds: timeoutSeconds,
                    rawSavePath: rawSavePath,
                    port: port
                ) {
                case .success(let outcome):
                    captureOutcome = outcome
                case .failure(let error):
                    captureWarning = "스크린샷 캡처 실패: \(error.text)"
                }
            }
        }

        let screenshotMs = shouldCaptureScreenshot ? elapsedMs(since: screenshotStarted) : 0
        let summaryStarted = ContinuousClock.now
        var uiSummaryText: String?
        var uiSummaryWarning: String?
        if returnUISummary {
            switch fetchCompactUISummary(baseURL: baseURL, sessionID: sessionEntry.sessionID, timeoutSeconds: timeoutSeconds, limit: uiSummaryLimit) {
            case .success(let summary):
                uiSummaryText = summary
            case .failure(let error):
                uiSummaryWarning = "UI 트리 요약 실패: \(error.text)"
            }
        }

        let summaryMs = returnUISummary ? elapsedMs(since: summaryStarted) : 0
        var lines: [String] = []
        lines.append("Timing: total \(elapsedMs(since: totalStarted))ms (session \(sessionMs)ms, actions \(actionsMs)ms, settle \(actualSettleMs)ms, screenshot \(screenshotMs)ms, ui_summary \(summaryMs)ms)")
        if let failedMessage {
            lines.append("Status: FAILED (\(completedDescriptions.count)/\(parsedActions.count) completed)")
            lines.append("Error: \(failedMessage)")
        } else {
            lines.append("Status: OK (\(completedDescriptions.count)/\(parsedActions.count) actions)")
        }

        if !completedDescriptions.isEmpty {
            lines.append("Executed: \(completedDescriptions.joined(separator: " -> "))")
        }

        let ptLabel: String
        if let size = sessionEntry.windowSizePt {
            ptLabel = "\(Int(size.width.rounded()))x\(Int(size.height.rounded())) pt"
        } else {
            ptLabel = "unknown pt"
        }

        if let capture = captureOutcome {
            lines.append("Coordinate Space: logical \(ptLabel) | Screenshot: \(capture.dimensionLabel) px (\(capture.encoded.format.mimeType), \(capture.sizeLabel)) — use logical pt for tap/swipe.")
            if let savedPath = capture.savedPath {
                lines.append("Saved: \(savedPath)")
            }
            if let imageURL = capture.imageURL {
                lines.append("URL: \(imageURL)")
            }
        } else {
            lines.append("Coordinate Space: logical \(ptLabel) — use logical pt for tap/swipe.")
        }

        if let captureWarning {
            lines.append("Warning: \(captureWarning)")
        }
        if let uiSummaryWarning {
            lines.append("Warning: \(uiSummaryWarning)")
        }
        if let uiSummaryText {
            lines.append("")
            lines.append("UI Summary (visible elements, center in logical pt):")
            lines.append(uiSummaryText)
        }

        let caption = lines.joined(separator: "\n")
        let isError = failedMessage != nil

        var contentBlocks: [JSONValue] = []
        if let capture = captureOutcome, capture.outputMode == .image || capture.outputMode == .both {
            contentBlocks.append(
                imageContent(
                    base64Data: capture.encoded.data.base64EncodedString(),
                    mimeType: capture.encoded.format.mimeType
                )
            )
        }
        contentBlocks.append(textContent(caption))

        return toolResult(content: contentBlocks, isError: isError)
    }

    // MARK: - Action Parsing

    private static func parseWDAAction(_ item: JSONValue, index: Int) -> Result<WDAAction, WDASimpleError> {
        guard let obj = item.objectValue else {
            return .failure(.message("actions[\(index)]는 JSON 객체여야 합니다."))
        }
        guard let rawType = obj["type"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawType.isEmpty else {
            return .failure(.message("actions[\(index)]에 'type' 필드가 필요합니다(tap, swipe, type_text, wait)."))
        }

        switch rawType {
        case "tap":
            if let label = obj["label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                let matchMode = (obj["match"]?.stringValue ?? "exact").lowercased()
                return .success(.tapLabel(label: label, matchContains: matchMode == "contains"))
            }
            if let x = obj["x"]?.doubleValue, let y = obj["y"]?.doubleValue {
                return .success(.tapPoint(x: x, y: y))
            }
            return .failure(.message("actions[\(index)] tap에는 (x, y) 좌표 또는 'label'이 필요합니다."))

        case "swipe":
            let fromPair = extractCoordinatePair(obj["from"]) ?? extractXY(obj, xKey: "from_x", yKey: "from_y")
            let toPair = extractCoordinatePair(obj["to"]) ?? extractXY(obj, xKey: "to_x", yKey: "to_y")
            guard let from = fromPair, let to = toPair else {
                return .failure(.message("actions[\(index)] swipe에는 from:[x,y], to:[x,y] 좌표가 필요합니다."))
            }
            let durationMs = wdaClamp(obj["duration_ms"]?.intValue ?? 300, min: 50, max: 5000)
            return .success(.swipe(fromX: from.0, fromY: from.1, toX: to.0, toY: to.1, durationMs: durationMs))

        case "type_text":
            guard let text = obj["text"]?.stringValue else {
                return .failure(.message("actions[\(index)] type_text에는 'text' 문자열이 필요합니다."))
            }
            return .success(.typeText(text: text))

        case "wait":
            let ms = wdaClamp(obj["ms"]?.intValue ?? 300, min: 0, max: 10000)
            return .success(.wait(ms: ms))

        default:
            return .failure(.message("actions[\(index)]에서 지원하지 않는 type입니다(tap, swipe, type_text, wait): \(rawType)"))
        }
    }

    private static func extractCoordinatePair(_ value: JSONValue?) -> (Double, Double)? {
        guard let arr = value?.arrayValue, arr.count == 2,
              let x = arr[0].doubleValue, let y = arr[1].doubleValue else {
            return nil
        }
        return (x, y)
    }

    private static func extractXY(_ obj: [String: JSONValue], xKey: String, yKey: String) -> (Double, Double)? {
        guard let x = obj[xKey]?.doubleValue, let y = obj[yKey]?.doubleValue else {
            return nil
        }
        return (x, y)
    }

    // MARK: - Session Management

    private static func resolveWDASession(
        baseURL: URL,
        explicitSessionID: String?,
        timeoutSeconds: Int
    ) -> Result<WDASessionCache.Entry, WDASimpleError> {
        if let explicitSessionID {
            let cached = WDASessionCache.shared.get(baseURL: baseURL)
            if let cached, cached.sessionID == explicitSessionID, cached.windowSizePt != nil {
                return .success(cached)
            }
            let size = fetchWindowSizePt(baseURL: baseURL, sessionID: explicitSessionID, timeoutSeconds: timeoutSeconds)
            let entry = WDASessionCache.Entry(sessionID: explicitSessionID, windowSizePt: size)
            WDASessionCache.shared.set(baseURL: baseURL, entry: entry)
            return .success(entry)
        }

        if let cached = WDASessionCache.shared.get(baseURL: baseURL) {
            return .success(cached)
        }

        // 1. /status에서 기존 활성 sessionId 재사용 시도
        if let statusURL = appendWDAPath(baseURL, path: "/status"),
           case .success(let (data, response)) = performWDAHTTPRequest(url: statusURL, timeoutSeconds: timeoutSeconds),
           (200..<300).contains(response.statusCode),
           let json = try? JSONDecoder().decode(JSONValue.self, from: data),
           let activeSID = json["sessionId"]?.stringValue,
           !activeSID.isEmpty {
            let size = fetchWindowSizePt(baseURL: baseURL, sessionID: activeSID, timeoutSeconds: timeoutSeconds)
            let entry = WDASessionCache.Entry(sessionID: activeSID, windowSizePt: size)
            WDASessionCache.shared.set(baseURL: baseURL, entry: entry)
            return .success(entry)
        }

        // 2. 활성 세션이 없으면 POST /session으로 새 세션 생성
        guard let createURL = appendWDAPath(baseURL, path: "/session") else {
            return .failure(.message("WDA 세션 URL 생성 실패: \(baseURL.absoluteString)"))
        }
        let body: JSONValue = .object([
            "capabilities": .object([
                "alwaysMatch": .object([:])
            ])
        ])
        switch performWDAHTTPRequest(url: createURL, method: "POST", jsonBody: body, timeoutSeconds: timeoutSeconds) {
        case .failure(let error):
            return .failure(error)
        case .success(let (data, response)):
            guard (200..<300).contains(response.statusCode) else {
                let preview = String(data: data.prefix(300), encoding: .utf8) ?? ""
                return .failure(.message("WDA 세션 생성 실패 (HTTP \(response.statusCode)): \(preview)"))
            }
            guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
                return .failure(.message("WDA 세션 응답 JSON 파싱 실패"))
            }
            let sid = json["sessionId"]?.stringValue ?? json["value"]?["sessionId"]?.stringValue
            guard let sid, !sid.isEmpty else {
                return .failure(.message("WDA 세션 응답에서 sessionId를 찾을 수 없습니다."))
            }
            let size = fetchWindowSizePt(baseURL: baseURL, sessionID: sid, timeoutSeconds: timeoutSeconds)
            let entry = WDASessionCache.Entry(sessionID: sid, windowSizePt: size)
            WDASessionCache.shared.set(baseURL: baseURL, entry: entry)
            return .success(entry)
        }
    }

    private static func fetchWindowSizePt(baseURL: URL, sessionID: String, timeoutSeconds: Int) -> CGSize? {
        let encodedSID = encodePathSegment(sessionID)
        guard let sizeURL = appendWDAPath(baseURL, path: "/session/\(encodedSID)/window/size") else {
            return nil
        }
        guard case .success(let (data, response)) = performWDAHTTPRequest(url: sizeURL, timeoutSeconds: min(timeoutSeconds, 8)),
              (200..<300).contains(response.statusCode),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let val = json["value"],
              let width = val["width"]?.doubleValue,
              let height = val["height"]?.doubleValue,
              width > 0, height > 0 else {
            return nil
        }
        return CGSize(width: width, height: height)
    }

    // MARK: - Action Execution

    private static func runActionWithSessionRecovery(
        action: WDAAction,
        baseURL: URL,
        sessionEntry: inout WDASessionCache.Entry,
        allowSessionRecovery: Bool,
        timeoutSeconds: Int
    ) -> Result<Void, WDAActionError> {
        let firstAttempt = performSingleAction(
            action: action,
            baseURL: baseURL,
            sessionID: sessionEntry.sessionID,
            timeoutSeconds: timeoutSeconds
        )
        if case .failure(.sessionExpired) = firstAttempt, allowSessionRecovery {
            WDASessionCache.shared.invalidate(baseURL: baseURL)
            switch resolveWDASession(baseURL: baseURL, explicitSessionID: nil, timeoutSeconds: timeoutSeconds) {
            case .success(let refreshed):
                sessionEntry = refreshed
                return performSingleAction(
                    action: action,
                    baseURL: baseURL,
                    sessionID: sessionEntry.sessionID,
                    timeoutSeconds: timeoutSeconds
                )
            case .failure(let error):
                return .failure(.failed("세션 자동 복구 실패: \(error.text)"))
            }
        }
        return firstAttempt
    }

    private static func performSingleAction(
        action: WDAAction,
        baseURL: URL,
        sessionID: String,
        timeoutSeconds: Int
    ) -> Result<Void, WDAActionError> {
        let encodedSID = encodePathSegment(sessionID)

        switch action {
        case .wait(let ms):
            if ms > 0 {
                Thread.sleep(forTimeInterval: Double(ms) / 1000.0)
            }
            return .success(())

        case .tapPoint(let x, let y):
            let ix = Int64(x.rounded())
            let iy = Int64(y.rounded())
            let w3cBody: JSONValue = .object([
                "actions": .array([
                    .object([
                        "type": .string("pointer"),
                        "id": .string("finger1"),
                        "parameters": .object(["pointerType": .string("touch")]),
                        "actions": .array([
                            .object(["type": .string("pointerMove"), "duration": .int(0), "x": .int(ix), "y": .int(iy)]),
                            .object(["type": .string("pointerDown"), "button": .int(0)]),
                            .object(["type": .string("pause"), "duration": .int(50)]),
                            .object(["type": .string("pointerUp"), "button": .int(0)])
                        ])
                    ])
                ])
            ])
            return postWDACommand(
                baseURL: baseURL,
                path: "/session/\(encodedSID)/actions",
                body: w3cBody,
                timeoutSeconds: timeoutSeconds
            )

        case .tapLabel(let label, let matchContains):
            let escaped = escapePredicateString(label)
            let predicate: String
            if matchContains {
                predicate = "(label CONTAINS[c] \"\(escaped)\" OR name CONTAINS[c] \"\(escaped)\") AND visible == 1"
            } else {
                predicate = "(label == \"\(escaped)\" OR name == \"\(escaped)\") AND visible == 1"
            }
            let searchBody: JSONValue = .object([
                "using": .string("predicate string"),
                "value": .string(predicate)
            ])
            guard let searchURL = appendWDAPath(baseURL, path: "/session/\(encodedSID)/elements") else {
                return .failure(.failed("WDA 요소 검색 URL 생성 실패"))
            }
            let searchResult = performWDAJSONPost(url: searchURL, body: searchBody, timeoutSeconds: timeoutSeconds)
            let elementID: String
            switch searchResult {
            case .failure(let error):
                return .failure(error)
            case .success(let json):
                guard let elements = json["value"]?.arrayValue,
                      let first = elements.first,
                      let foundID = first["ELEMENT"]?.stringValue
                        ?? first["element-6066-11e4-a52e-4f735466cecf"]?.stringValue,
                      !foundID.isEmpty else {
                    return .failure(.failed("화면에 표시 중인 라벨 '\(label)' 요소를 찾지 못했습니다. UI Summary의 논리 pt 좌표로 tap하거나 match: \"contains\"를 사용해 보세요."))
                }
                elementID = foundID
            }
            let encodedElemID = encodePathSegment(elementID)
            return postWDACommand(
                baseURL: baseURL,
                path: "/session/\(encodedSID)/element/\(encodedElemID)/click",
                body: .object([:]),
                timeoutSeconds: timeoutSeconds
            )

        case .swipe(let fromX, let fromY, let toX, let toY, let durationMs):
            let x1 = Int64(fromX.rounded())
            let y1 = Int64(fromY.rounded())
            let x2 = Int64(toX.rounded())
            let y2 = Int64(toY.rounded())
            let w3cBody: JSONValue = .object([
                "actions": .array([
                    .object([
                        "type": .string("pointer"),
                        "id": .string("finger1"),
                        "parameters": .object(["pointerType": .string("touch")]),
                        "actions": .array([
                            .object(["type": .string("pointerMove"), "duration": .int(0), "x": .int(x1), "y": .int(y1)]),
                            .object(["type": .string("pointerDown"), "button": .int(0)]),
                            .object(["type": .string("pause"), "duration": .int(50)]),
                            .object(["type": .string("pointerMove"), "duration": .int(Int64(durationMs)), "x": .int(x2), "y": .int(y2)]),
                            .object(["type": .string("pointerUp"), "button": .int(0)])
                        ])
                    ])
                ])
            ])
            return postWDACommand(
                baseURL: baseURL,
                path: "/session/\(encodedSID)/actions",
                body: w3cBody,
                timeoutSeconds: timeoutSeconds
            )

        case .typeText(let text):
            let chars = text.map { JSONValue.string(String($0)) }
            let keysBody: JSONValue = .object(["value": .array(chars)])
            return postWDACommand(
                baseURL: baseURL,
                path: "/session/\(encodedSID)/wda/keys",
                body: keysBody,
                timeoutSeconds: timeoutSeconds
            )
        }
    }

    private static func postWDACommand(
        baseURL: URL,
        path: String,
        body: JSONValue,
        timeoutSeconds: Int
    ) -> Result<Void, WDAActionError> {
        guard let url = appendWDAPath(baseURL, path: path) else {
            return .failure(.failed("WDA URL 생성 실패: \(path)"))
        }
        switch performWDAJSONPost(url: url, body: body, timeoutSeconds: timeoutSeconds) {
        case .success:
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }

    private static func performWDAJSONPost(
        url: URL,
        body: JSONValue,
        timeoutSeconds: Int
    ) -> Result<JSONValue, WDAActionError> {
        switch performWDAHTTPRequest(url: url, method: "POST", jsonBody: body, timeoutSeconds: timeoutSeconds) {
        case .failure(let error):
            return .failure(.failed(error.text))
        case .success(let (data, response)):
            let parsed = try? JSONDecoder().decode(JSONValue.self, from: data)
            let wdaErrorCode = parsed?["value"]?["error"]?.stringValue?.lowercased() ?? ""
            let wdaErrorMsg = parsed?["value"]?["message"]?.stringValue ?? ""
            let rawPreview = String(data: data.prefix(300), encoding: .utf8) ?? ""

            if response.statusCode == 404
                || wdaErrorCode.contains("invalid session")
                || wdaErrorMsg.lowercased().contains("session does not exist")
                || rawPreview.lowercased().contains("invalid session id") {
                return .failure(.sessionExpired("WDA 세션 만료(HTTP \(response.statusCode)): \(wdaErrorMsg.isEmpty ? rawPreview : wdaErrorMsg)"))
            }

            guard (200..<300).contains(response.statusCode) else {
                let detail = wdaErrorMsg.isEmpty ? rawPreview : "\(wdaErrorCode): \(wdaErrorMsg)"
                return .failure(.failed("WDA HTTP 오류 (\(response.statusCode)): \(detail)"))
            }

            if !wdaErrorCode.isEmpty {
                return .failure(.failed("WDA 오류 (\(wdaErrorCode)): \(wdaErrorMsg)"))
            }

            return .success(parsed ?? .object([:]))
        }
    }

    // MARK: - Compact UI Tree Summary

    private static let interactiveElementTypes: Set<String> = [
        "Button", "Switch", "Slider", "TextField", "SecureTextField",
        "SearchField", "Cell", "Link", "SegmentedControl", "PickerWheel",
        "Stepper", "Tab", "MenuItem", "TextView"
    ]

    private static func fetchCompactUISummary(
        baseURL: URL,
        sessionID: String,
        timeoutSeconds: Int,
        limit: Int = 40
    ) -> Result<String, WDASimpleError> {
        let encodedSID = encodePathSegment(sessionID)
        let candidatePaths = [
            "/session/\(encodedSID)/source?format=json",
            "/source?format=json"
        ]

        var lastError = "UI 소스 조회 실패"
        for path in candidatePaths {
            guard let url = appendWDAPathWithQuery(baseURL, pathAndQuery: path) else { continue }
            switch performWDAHTTPRequest(url: url, method: "GET", timeoutSeconds: timeoutSeconds) {
            case .failure(let error):
                lastError = error.text
            case .success(let (data, response)):
                guard (200..<300).contains(response.statusCode) else {
                    lastError = "HTTP \(response.statusCode)"
                    continue
                }
                guard let json = try? JSONDecoder().decode(JSONValue.self, from: data),
                      let root = json["value"] else {
                    lastError = "UI 트리 JSON 파싱 실패"
                    continue
                }
                var collected: [String] = []
                var seenKeys: Set<String> = []
                collectVisibleUIElements(node: root, into: &collected, seenKeys: &seenKeys, limit: limit)
                if collected.isEmpty {
                    return .success("(표시 중인 주요 접근성 요소 없음)")
                }
                return .success(collected.joined(separator: "\n"))
            }
        }
        return .failure(.message(lastError))
    }

    private static func collectVisibleUIElements(
        node: JSONValue,
        into results: inout [String],
        seenKeys: inout Set<String>,
        limit: Int
    ) {
        guard results.count < limit, let obj = node.objectValue else { return }

        let isVisible: Bool = {
            if let b = obj["isVisible"]?.boolValue { return b }
            if let s = obj["isVisible"]?.stringValue { return s == "1" || s.lowercased() == "true" }
            if let i = obj["isVisible"]?.intValue { return i != 0 }
            return false
        }()

        if isVisible, let rect = obj["rect"]?.objectValue,
           let x = rect["x"]?.doubleValue,
           let y = rect["y"]?.doubleValue,
           let w = rect["width"]?.doubleValue,
           let h = rect["height"]?.doubleValue,
           w > 0, h > 0 {
            let rawType = obj["type"]?.stringValue ?? ""
            let shortType = rawType.hasPrefix("XCUIElementType")
                ? String(rawType.dropFirst("XCUIElementType".count))
                : rawType
            let label = (obj["label"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (obj["name"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let valueStr = (obj["value"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let displayLabel = !label.isEmpty ? label : name

            let isInteractive = interactiveElementTypes.contains(shortType)
            let isUsefulStatic = (shortType == "StaticText" || shortType == "NavigationBar") && !displayLabel.isEmpty

            if isInteractive || isUsefulStatic {
                let cx = Int((x + w / 2.0).rounded())
                let cy = Int((y + h / 2.0).rounded())
                let clippedLabel = displayLabel.count > 28 ? String(displayLabel.prefix(28)) + "…" : displayLabel
                let clippedVal = (valueStr != displayLabel)
                    ? (valueStr.count > 24 ? String(valueStr.prefix(24)) + "…" : valueStr)
                    : ""
                let dedupKey = "\(shortType)|\(clippedLabel)|\(clippedVal)|\(cx),\(cy)"
                if seenKeys.insert(dedupKey).inserted {
                    var entry = "[\(results.count + 1)] \(shortType)"
                    if !clippedLabel.isEmpty {
                        entry += " \"\(clippedLabel)\""
                    }
                    if !clippedVal.isEmpty {
                        entry += " val=\(clippedVal)"
                    }
                    entry += " @(\(cx), \(cy))"
                    results.append(entry)
                }
            }
        }

        if let children = obj["children"]?.arrayValue {
            for child in children {
                guard results.count < limit else { break }
                collectVisibleUIElements(node: child, into: &results, seenKeys: &seenKeys, limit: limit)
            }
        }
    }

    // MARK: - Helpers

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: ContinuousClock.now)
        return Int(duration.components.seconds) * 1000
            + Int(duration.components.attoseconds / 1_000_000_000_000_000)
    }

    private static func appendWDAPath(_ baseURL: URL, path: String) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        let cleanPath = path.hasPrefix("/") ? path : "/" + path
        components.path = basePath + cleanPath
        return components.url
    }

    private static func appendWDAPathWithQuery(_ baseURL: URL, pathAndQuery: String) -> URL? {
        let parts = pathAndQuery.split(separator: "?", maxSplits: 1).map(String.init)
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        let cleanPath = parts[0].hasPrefix("/") ? parts[0] : "/" + parts[0]
        components.path = basePath + cleanPath
        if parts.count == 2 {
            components.percentEncodedQuery = parts[1]
        }
        return components.url
    }

    private static func encodePathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    private static func escapePredicateString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
