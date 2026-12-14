import Foundation
import Network

/// `127.0.0.1` 루프백 전용 MCP Streamable HTTP 서버 (`http://127.0.0.1:38080/mcp`)입니다.
final class MCPHTTPServer: @unchecked Sendable {
    static let defaultHost = "127.0.0.1"
    static let defaultPort: UInt16 = 38_080

    struct EventHandlers: Sendable {
        let onRequestStarted: @Sendable (String, String) -> Void
        let onRequestFinished: @Sendable (ExecutionLogEntry) -> Void
    }

    enum ServerError: LocalizedError {
        case invalidPort(UInt16)
        case listenerFailed(String)
        case startTimedOut

        var errorDescription: String? {
            switch self {
            case .invalidPort(let port):
                return "유효하지 않은 포트 번호입니다: \(port)"
            case .listenerFailed(let message):
                return "HTTP 서버 시작 실패: \(message)"
            case .startTimedOut:
                return "HTTP 서버 시작 대기 시간이 초과되었습니다."
            }
        }
    }

    private final class StartupLatch: @unchecked Sendable {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private var finished = false
        private var result: Result<UInt16, Error>?

        func complete(_ value: Result<UInt16, Error>) {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            result = value
            lock.unlock()
            semaphore.signal()
        }

        func wait(timeout: DispatchTime) -> Result<UInt16, Error>? {
            guard semaphore.wait(timeout: timeout) == .success else { return nil }
            lock.lock()
            defer { lock.unlock() }
            return result
        }
    }

    private let handlers: EventHandlers?
    private let lock = NSLock()
    private let listenerQueue = DispatchQueue(label: "com.shock.gcmd.http.listener")
    private let workerQueue = DispatchQueue(label: "com.shock.gcmd.http.worker", attributes: .concurrent)

    private var listener: NWListener?
    private var currentPort: UInt16 = defaultPort
    private var paused = false

    init(handlers: EventHandlers? = nil) {
        self.handlers = handlers
    }

    func setPaused(_ paused: Bool) {
        lock.lock()
        self.paused = paused
        lock.unlock()
    }

    private func currentSnapshot() -> (port: UInt16, isPaused: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (currentPort, paused)
    }

    @discardableResult
    func start(port: UInt16) throws -> UInt16 {
        stop()

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw ServerError.invalidPort(port)
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(
            host: NWEndpoint.Host(Self.defaultHost),
            port: nwPort
        )

        let newListener = try NWListener(using: parameters)
        let latch = StartupLatch()

        newListener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                let boundPort = newListener.port?.rawValue ?? port
                latch.complete(.success(boundPort))
            case .failed(let error):
                latch.complete(.failure(ServerError.listenerFailed(error.localizedDescription)))
            case .cancelled:
                latch.complete(.failure(ServerError.listenerFailed("리스너가 취소되었습니다.")))
            default:
                break
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        newListener.start(queue: listenerQueue)

        guard let outcome = latch.wait(timeout: .now() + .seconds(3)) else {
            newListener.cancel()
            throw ServerError.startTimedOut
        }

        switch outcome {
        case .success(let boundPort):
            lock.lock()
            self.listener = newListener
            self.currentPort = boundPort
            lock.unlock()
            return boundPort
        case .failure(let error):
            newListener.cancel()
            throw error
        }
    }

    func stop() {
        lock.lock()
        let active = listener
        listener = nil
        lock.unlock()
        active?.cancel()
    }

    // MARK: - Connection & HTTP Parsing

    private struct HTTPRequest: Sendable {
        let method: String
        let path: String
        let queryItems: [String: String]
        let headers: [String: String]
        let body: Data
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: listenerQueue)
        receiveLoop(connection: connection, buffer: Data())
    }

    private func receiveLoop(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data, !data.isEmpty {
                accumulated.append(data)
            }

            switch Self.parseRequest(from: accumulated) {
            case .complete(let request):
                let isLoopbackClient = Self.isLoopbackEndpoint(connection.endpoint)
                self.workerQueue.async {
                    let responseData = self.route(request: request, isLoopbackClient: isLoopbackClient)
                    self.sendAndClose(responseData, over: connection)
                }
            case .incomplete:
                if isComplete || accumulated.count > 16 * 1024 * 1024 {
                    let bad = Self.buildHTTPResponse(
                        status: "400 Bad Request",
                        contentType: "application/json; charset=utf-8",
                        body: Data(#"{"error":"Incomplete or oversized HTTP request"}"#.utf8)
                    )
                    self.sendAndClose(bad, over: connection)
                } else {
                    self.receiveLoop(connection: connection, buffer: accumulated)
                }
            case .invalid(let message):
                let bad = Self.buildHTTPResponse(
                    status: "400 Bad Request",
                    contentType: "application/json; charset=utf-8",
                    body: Data(#"{"error":"\#(message)"}"#.utf8)
                )
                self.sendAndClose(bad, over: connection)
            }
        }
    }

    private enum ParseOutcome {
        case complete(HTTPRequest)
        case incomplete
        case invalid(String)
    }

    private static func parseRequest(from data: Data) -> ParseOutcome {
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        guard let headerEnd = data.range(of: separator) else {
            return .incomplete
        }

        let headerData = data[..<headerEnd.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            return .invalid("Invalid UTF-8 headers")
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return .invalid("Empty request line")
        }

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            return .invalid("Malformed request line")
        }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let targetParts = rawTarget.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = targetParts.first.map(String.init) ?? rawTarget
        var queryItems: [String: String] = [:]
        if targetParts.count == 2 {
            let queryString = String(targetParts[1])
            if let components = URLComponents(string: "http://localhost?\(queryString)"),
               let items = components.queryItems {
                for item in items {
                    queryItems[item.name] = item.value ?? ""
                }
            }
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerEnd.upperBound
        let availableBodyCount = data.count - bodyStart
        if availableBodyCount < contentLength {
            return .incomplete
        }

        let body = contentLength > 0
            ? data[bodyStart..<(bodyStart + contentLength)]
            : Data()

        return .complete(HTTPRequest(method: method, path: path, queryItems: queryItems, headers: headers, body: Data(body)))
    }

    // MARK: - Routing

    private func route(request: HTTPRequest, isLoopbackClient: Bool) -> Data {
        if let origin = request.headers["origin"], !Self.isAllowedOrigin(origin) {
            return Self.buildHTTPResponse(
                status: "403 Forbidden",
                contentType: "application/json; charset=utf-8",
                body: Data(#"{"error":"Origin not allowed"}"#.utf8)
            )
        }

        if request.method == "OPTIONS" {
            return Self.buildHTTPResponse(
                status: "204 No Content",
                contentType: nil,
                extraHeaders: [
                    "Allow": "POST, GET, DELETE, OPTIONS",
                    "Access-Control-Allow-Origin": request.headers["origin"] ?? "*",
                    "Access-Control-Allow-Methods": "POST, GET, DELETE, OPTIONS",
                    "Access-Control-Allow-Headers": "Authorization, Content-Type, Accept, MCP-Protocol-Version, Mcp-Session-Id"
                ],
                body: Data()
            )
        }

        let snapshot = currentSnapshot()

        if request.method == "GET", request.path == "/health" {
            let payload: [String: Any] = [
                "status": snapshot.isPaused ? "paused" : "ok",
                "server": MCPServer.serverName,
                "version": MCPServer.serverVersion,
                "port": Int(snapshot.port)
            ]
            let body = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
            return Self.buildHTTPResponse(
                status: "200 OK",
                contentType: "application/json; charset=utf-8",
                body: body
            )
        }

        if request.path.hasPrefix("/screenshots/") {
            guard request.method == "GET" else {
                return Self.buildHTTPResponse(
                    status: "405 Method Not Allowed",
                    contentType: "application/json; charset=utf-8",
                    extraHeaders: ["Allow": "GET"],
                    body: Data(#"{"error":"Method not allowed"}"#.utf8)
                )
            }
            guard isLoopbackClient, Self.isLoopbackHostHeader(request.headers["host"]) else {
                return Self.buildHTTPResponse(
                    status: "403 Forbidden",
                    contentType: "application/json; charset=utf-8",
                    body: Data(#"{"error":"Forbidden: localhost only"}"#.utf8)
                )
            }
            if snapshot.isPaused {
                return Self.buildHTTPResponse(
                    status: "503 Service Unavailable",
                    contentType: "application/json; charset=utf-8",
                    extraHeaders: ["Cache-Control": "no-store"],
                    body: Data(#"{"error":"Server is paused"}"#.utf8)
                )
            }
            let fileName = String(request.path.dropFirst("/screenshots/".count))
            guard let loaded = WDAScreenshotStore.shared.load(fileName: fileName) else {
                return Self.buildHTTPResponse(
                    status: "404 Not Found",
                    contentType: "application/json; charset=utf-8",
                    extraHeaders: ["Cache-Control": "no-store"],
                    body: Data(#"{"error":"Screenshot not found"}"#.utf8)
                )
            }
            return Self.buildHTTPResponse(
                status: "200 OK",
                contentType: loaded.mimeType,
                extraHeaders: [
                    "Cache-Control": "no-store, no-cache, must-revalidate",
                    "X-Content-Type-Options": "nosniff"
                ],
                body: loaded.data
            )
        }

        guard request.path == "/mcp" || request.path == "/" else {
            return Self.buildHTTPResponse(
                status: "404 Not Found",
                contentType: "application/json; charset=utf-8",
                body: Data(#"{"error":"Not found"}"#.utf8)
            )
        }

        if !Self.isAuthorized(request: request) {
            return Self.buildHTTPResponse(
                status: "401 Unauthorized",
                contentType: "application/json; charset=utf-8",
                extraHeaders: ["WWW-Authenticate": "Bearer"],
                body: Data(#"{"error":"Unauthorized: valid token required"}"#.utf8)
            )
        }

        switch request.method {
        case "GET":
            return Self.buildHTTPResponse(
                status: "405 Method Not Allowed",
                contentType: "application/json; charset=utf-8",
                extraHeaders: ["Allow": "POST, DELETE, OPTIONS"],
                body: Data(#"{"error":"SSE GET stream is not enabled; use POST /mcp"}"#.utf8)
            )

        case "DELETE":
            return Self.buildHTTPResponse(
                status: "204 No Content",
                contentType: nil,
                body: Data()
            )

        case "POST":
            return handleMCPPost(body: request.body, snapshot: snapshot)

        default:
            return Self.buildHTTPResponse(
                status: "405 Method Not Allowed",
                contentType: "application/json; charset=utf-8",
                extraHeaders: ["Allow": "POST, DELETE, OPTIONS"],
                body: Data(#"{"error":"Method not allowed"}"#.utf8)
            )
        }
    }

    private func handleMCPPost(body: Data, snapshot: (port: UInt16, isPaused: Bool)) -> Data {
        let message: JSONValue
        do {
            message = try JSONDecoder().decode(JSONValue.self, from: body)
        } catch {
            let rpcError = MCPServer.makeErrorResponse(
                id: .null,
                code: -32700,
                message: "Parse error: \(error.localizedDescription)"
            )
            let data = (try? JSONEncoder().encode(rpcError)) ?? Data()
            return Self.buildHTTPResponse(
                status: "400 Bad Request",
                contentType: "application/json; charset=utf-8",
                body: data
            )
        }

        let context = MCPServer.ExecutionContext(
            port: snapshot.port,
            isPaused: snapshot.isPaused,
            onRequestStarted: { [handlers] toolName, summary in
                handlers?.onRequestStarted(toolName, summary)
            },
            onRequestFinished: { [handlers] entry in
                handlers?.onRequestFinished(entry)
            }
        )

        guard let response = MCPServer.handleIncoming(message, context: context) else {
            return Self.buildHTTPResponse(
                status: "202 Accepted",
                contentType: nil,
                body: Data()
            )
        }

        let encoded = (try? JSONEncoder().encode(response)) ?? Data("{}".utf8)
        return Self.buildHTTPResponse(
            status: "200 OK",
            contentType: "application/json; charset=utf-8",
            body: encoded
        )
    }

    private static func isAuthorized(request: HTTPRequest) -> Bool {
        let settings = AppSettingsStore.load()
        guard settings.requireAuthToken else { return true }
        let expected = settings.authToken
        guard !expected.isEmpty else { return true }

        if let queryToken = request.queryItems["token"], constantTimeEquals(queryToken, expected) {
            return true
        }
        if let authHeader = request.headers["authorization"] {
            let prefix = "bearer "
            if authHeader.lowercased().hasPrefix(prefix) {
                let bearerToken = String(authHeader.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespaces)
                if constantTimeEquals(bearerToken, expected) {
                    return true
                }
            }
        }
        return false
    }

    private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    private static func isAllowedOrigin(_ origin: String) -> Bool {
        if origin == "null" { return true }
        guard let url = URL(string: origin), let host = url.host()?.lowercased() else {
            return false
        }
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }

    private static func isLoopbackEndpoint(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else {
            return false
        }
        switch host {
        case .ipv4(let address):
            return address == .loopback
        case .ipv6(let address):
            if address == .loopback { return true }
            if let mapped = address.asIPv4 { return mapped == .loopback }
            return false
        case .name(let name, _):
            let lower = name.lowercased()
            return lower == "127.0.0.1" || lower == "localhost" || lower == "::1"
        @unknown default:
            return false
        }
    }

    private static func isLoopbackHostHeader(_ hostHeader: String?) -> Bool {
        guard let raw = hostHeader?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return true
        }
        let lower = raw.lowercased()
        if lower == "127.0.0.1" || lower.hasPrefix("127.0.0.1:") { return true }
        if lower == "localhost" || lower.hasPrefix("localhost:") { return true }
        if lower == "[::1]" || lower.hasPrefix("[::1]:") { return true }
        return false
    }

    private static func buildHTTPResponse(
        status: String,
        contentType: String?,
        extraHeaders: [String: String] = [:],
        body: Data
    ) -> Data {
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Length: \(body.count)",
            "Connection: close"
        ]
        if let contentType {
            headerLines.append("Content-Type: \(contentType)")
        }
        for (key, value) in extraHeaders {
            headerLines.append("\(key): \(value)")
        }
        var data = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        data.append(body)
        return data
    }

    private func sendAndClose(_ data: Data, over connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
