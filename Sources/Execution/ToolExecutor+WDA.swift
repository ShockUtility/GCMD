import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 최근 캡처된 WDA 스크린샷(JPEG)을 안전하게 보관하고 `/screenshots/latest.jpg`에만 제공하는 스레드 안전 저장소입니다.
final class WDALatestScreenshotStore: @unchecked Sendable {
    static let shared = WDALatestScreenshotStore()

    private let lock = NSLock()
    private var latestJPEGData: Data?
    private let latestFileURL: URL = FileManager.default.temporaryDirectory
        .appending(path: "gcmd-wda-latest.jpg")

    private init() {}

    func save(jpegData: Data) {
        lock.lock()
        latestJPEGData = jpegData
        lock.unlock()
        try? jpegData.write(to: latestFileURL, options: .atomic)
    }

    func loadJPEG() -> Data? {
        lock.lock()
        let cached = latestJPEGData
        lock.unlock()
        if let cached, !cached.isEmpty {
            return cached
        }
        guard let fileData = try? Data(contentsOf: latestFileURL), !fileData.isEmpty else {
            return nil
        }
        lock.lock()
        latestJPEGData = fileData
        lock.unlock()
        return fileData
    }
}

/// `ToolExecutor`의 WebDriverAgent(WDA) 스크린샷 조회(`wda_screenshot`) 확장입니다.
extension ToolExecutor {
    private enum ScreenshotFormat: String {
        case jpeg
        case png

        var mimeType: String {
            switch self {
            case .jpeg: return "image/jpeg"
            case .png: return "image/png"
            }
        }

        var fileExtension: String {
            switch self {
            case .jpeg: return "jpg"
            case .png: return "png"
            }
        }

        var utTypeIdentifier: CFString {
            switch self {
            case .jpeg: return UTType.jpeg.identifier as CFString
            case .png: return UTType.png.identifier as CFString
            }
        }
    }

    private enum OutputMode: String {
        case image
        case file
        case both
    }

    private enum SimpleError: Error {
        case message(String)

        var text: String {
            switch self {
            case .message(let msg): return msg
            }
        }
    }

    private final class HTTPResponseLatch: @unchecked Sendable {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private var finished = false
        private var outcome: Result<(Data, HTTPURLResponse), Error>?

        func complete(_ value: Result<(Data, HTTPURLResponse), Error>) {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            outcome = value
            lock.unlock()
            semaphore.signal()
        }

        func wait(timeoutSeconds: Int) -> Result<(Data, HTTPURLResponse), Error>? {
            guard semaphore.wait(timeout: .now() + .seconds(timeoutSeconds)) == .success else {
                return nil
            }
            lock.lock()
            defer { lock.unlock() }
            return outcome
        }
    }

    private struct EncodedImage {
        let data: Data
        let width: Int
        let height: Int
        let format: ScreenshotFormat
    }

    static func executeWDAScreenshot(arguments: [String: JSONValue], port: UInt16 = MCPHTTPServer.defaultPort) -> JSONValue {
        guard let rawURL = arguments["wda_url"]?.stringValue,
              !rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return toolResult(text: "필수 인자 'wda_url'이 누락되었습니다.", isError: true)
        }

        let sessionID = arguments["session_id"]?.stringValue
        guard let targetURL = buildWDAScreenshotURL(rawURL: rawURL, sessionID: sessionID) else {
            return toolResult(text: "유효하지 않은 WDA URL입니다(http/https만 허용): \(rawURL)", isError: true)
        }

        let formatRaw = (arguments["format"]?.stringValue ?? "jpeg").lowercased()
        guard let format = ScreenshotFormat(rawValue: formatRaw) else {
            return toolResult(text: "지원하지 않는 format 값입니다(jpeg 또는 png): \(formatRaw)", isError: true)
        }

        let outputModeRaw = (arguments["output_mode"]?.stringValue ?? "image").lowercased()
        guard let outputMode = OutputMode(rawValue: outputModeRaw) else {
            return toolResult(text: "지원하지 않는 output_mode 값입니다(image, file, both): \(outputModeRaw)", isError: true)
        }

        let maxDimension = clamp(arguments["max_dimension"]?.intValue ?? 1280, min: 0, max: 4096)
        let quality = clamp(arguments["quality"]?.intValue ?? 80, min: 10, max: 100)
        let timeoutSeconds = clamp(arguments["timeout_seconds"]?.intValue ?? 15, min: 3, max: 60)

        let resolvedSavePath: String?
        if outputMode == .file || outputMode == .both {
            switch resolveAndValidateSavePath(rawSavePath: arguments["save_path"]?.stringValue, format: format) {
            case .success(let path):
                resolvedSavePath = path
            case .failure(let error):
                return toolResult(text: error.text, isError: true)
            }
        } else {
            resolvedSavePath = nil
        }

        let rawImageData: Data
        switch fetchWDAScreenshotData(from: targetURL, timeoutSeconds: timeoutSeconds) {
        case .success(let data):
            rawImageData = data
        case .failure(let error):
            return toolResult(text: error.text, isError: true)
        }

        let encoded: EncodedImage
        switch transcodeScreenshot(rawImageData, format: format, maxDimension: maxDimension, quality: quality) {
        case .success(let result):
            encoded = result
        case .failure(let error):
            return toolResult(text: error.text, isError: true)
        }

        if format == .jpeg {
            WDALatestScreenshotStore.shared.save(jpegData: encoded.data)
        } else if case .success(let jpegEncoded) = transcodeScreenshot(
            rawImageData,
            format: .jpeg,
            maxDimension: maxDimension,
            quality: quality
        ) {
            WDALatestScreenshotStore.shared.save(jpegData: jpegEncoded.data)
        }

        let sizeLabel = formatByteCount(encoded.data.count)
        let dimensionLabel = "\(encoded.width)x\(encoded.height)"
        let latestImageURL = "http://\(MCPHTTPServer.defaultHost):\(port)/screenshots/latest.jpg"

        var savedPathDescription: String?
        if let savePath = resolvedSavePath {
            do {
                let saveURL = URL(filePath: savePath)
                try FileManager.default.createDirectory(
                    at: saveURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try encoded.data.write(to: saveURL, options: .atomic)
                savedPathDescription = savePath
            } catch {
                return toolResult(text: "스크린샷 파일 저장 실패(\(savePath)): \(error.localizedDescription)", isError: true)
            }
        }

        switch outputMode {
        case .image:
            let caption = "WDA screenshot captured (\(dimensionLabel), \(format.mimeType), \(sizeLabel))\nURL: \(latestImageURL)"
            return toolResult(
                content: [
                    imageContent(base64Data: encoded.data.base64EncodedString(), mimeType: format.mimeType),
                    textContent(caption)
                ],
                isError: false
            )
        case .file:
            let pathText = savedPathDescription ?? ""
            let caption = "Saved WDA screenshot: \(pathText) (\(dimensionLabel), \(format.mimeType), \(sizeLabel))\nURL: \(latestImageURL)"
            return toolResult(text: caption, isError: false)
        case .both:
            let pathText = savedPathDescription ?? ""
            let caption = "WDA screenshot captured & saved: \(pathText) (\(dimensionLabel), \(format.mimeType), \(sizeLabel))\nURL: \(latestImageURL)"
            return toolResult(
                content: [
                    imageContent(base64Data: encoded.data.base64EncodedString(), mimeType: format.mimeType),
                    textContent(caption)
                ],
                isError: false
            )
        }
    }

    // MARK: - URL Normalization

    /// `wda_url` 끝 슬래시 유무와 `session_id`에 관계없이 중복 슬래시(`//screenshot`) 없는 정규화된 URL을 생성합니다.
    static func buildWDAScreenshotURL(rawURL: String, sessionID: String?) -> URL? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }

        var normalizedPath = components.path
        while normalizedPath.contains("//") {
            normalizedPath = normalizedPath.replacingOccurrences(of: "//", with: "/")
        }
        while normalizedPath.hasSuffix("/") {
            normalizedPath.removeLast()
        }

        let trimmedSession = sessionID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let sid = trimmedSession, !sid.isEmpty {
            let encodedSID = sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid
            if normalizedPath.hasSuffix("/screenshot") {
                normalizedPath = String(normalizedPath.dropLast("/screenshot".count))
            }
            if let sessionRange = normalizedPath.range(of: "/session/") {
                normalizedPath = String(normalizedPath[..<sessionRange.lowerBound])
            }
            while normalizedPath.hasSuffix("/") {
                normalizedPath.removeLast()
            }
            normalizedPath += "/session/\(encodedSID)/screenshot"
        } else if !normalizedPath.hasSuffix("/screenshot") {
            normalizedPath += "/screenshot"
        }

        components.path = normalizedPath
        return components.url
    }

    // MARK: - Save Path Validation

    private static func resolveAndValidateSavePath(
        rawSavePath: String?,
        format: ScreenshotFormat
    ) -> Result<String, SimpleError> {
        let settings = AppSettingsStore.load()
        let isDefaultTempPath: Bool
        let candidatePath: String

        if let raw = rawSavePath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            isDefaultTempPath = false
            candidatePath = PathAccessPolicy.normalizePath(raw)
        } else {
            isDefaultTempPath = true
            let timestamp = Int(Date().timeIntervalSince1970 * 1000)
            let fileName = "gcmd-wda-screenshot-\(timestamp).\(format.fileExtension)"
            let tempFileURL = FileManager.default.temporaryDirectory.appending(path: fileName)
            candidatePath = PathAccessPolicy.normalizePath(tempFileURL.path(percentEncoded: false))
        }

        // 앱 임시 디렉터리(및 /tmp, /private/tmp)는 명시적 금지 규칙이 없는 한 쓰기를 허용합니다.
        if isDefaultTempPath || isSafeTempScreenshotPath(candidatePath) {
            if isExplicitlyDeniedTempPath(candidatePath, settings: settings) {
                return .failure(.message("접근 권한 차단: 임시 경로가 명시적으로 금지되어 있습니다: \(candidatePath)"))
            }
            return .success(candidatePath)
        }

        if let accessError = PathAccessPolicy.validatePathAccess(candidatePath, requiresWrite: true, settings: settings) {
            return .failure(.message("접근 권한 차단: \(accessError)"))
        }
        return .success(candidatePath)
    }

    private static func isSafeTempScreenshotPath(_ normalizedPath: String) -> Bool {
        let realPath = URL(filePath: normalizedPath).resolvingSymlinksInPath().path(percentEncoded: false)
        let appTempNormalized = PathAccessPolicy.normalizePath(
            FileManager.default.temporaryDirectory.path(percentEncoded: false)
        )
        let appTempReal = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path(percentEncoded: false)
        let allowedRoots = [appTempNormalized, appTempReal, "/tmp", "/private/tmp"]
        return allowedRoots.contains { root in
            let cleanRoot = PathAccessPolicy.normalizePath(root)
            return normalizedPath == cleanRoot || normalizedPath.hasPrefix(cleanRoot + "/")
                || realPath == cleanRoot || realPath.hasPrefix(cleanRoot + "/")
        }
    }

    private static func isExplicitlyDeniedTempPath(_ normalizedPath: String, settings: AppSettings) -> Bool {
        let realPath = URL(filePath: normalizedPath).resolvingSymlinksInPath().path(percentEncoded: false)
        for rule in settings.folderRules where rule.access == .deny {
            let rulePath = PathAccessPolicy.normalizePath(rule.path)
            if rulePath == "/" { continue }
            if normalizedPath == rulePath || normalizedPath.hasPrefix(rulePath + "/")
                || realPath == rulePath || realPath.hasPrefix(rulePath + "/") {
                return true
            }
        }
        return false
    }

    // MARK: - WDA HTTP Fetch

    private static func fetchWDAScreenshotData(
        from url: URL,
        timeoutSeconds: Int
    ) -> Result<Data, SimpleError> {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = TimeInterval(timeoutSeconds)
        config.timeoutIntervalForResource = TimeInterval(timeoutSeconds)
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json, image/*", forHTTPHeaderField: "Accept")

        let latch = HTTPResponseLatch()
        let task = session.dataTask(with: request) { data, response, error in
            if let error {
                latch.complete(.failure(error))
                return
            }
            guard let httpResponse = response as? HTTPURLResponse, let data else {
                latch.complete(.failure(SimpleError.message("WDA로부터 유효한 HTTP 응답을 받지 못했습니다.")))
                return
            }
            latch.complete(.success((data, httpResponse)))
        }
        task.resume()

        guard let outcome = latch.wait(timeoutSeconds: timeoutSeconds + 2) else {
            task.cancel()
            return .failure(.message("WDA 스크린샷 요청 시간이 초과되었습니다(\(timeoutSeconds)초): \(url.absoluteString)"))
        }

        switch outcome {
        case .failure(let error):
            return .failure(.message("WDA 요청 실패(\(url.absoluteString)): \(error.localizedDescription)"))
        case .success(let (data, httpResponse)):
            guard (200..<300).contains(httpResponse.statusCode) else {
                let preview = String(data: data.prefix(300), encoding: .utf8) ?? ""
                return .failure(.message("WDA HTTP 오류 (\(httpResponse.statusCode)): \(preview)"))
            }

            let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            if contentType.hasPrefix("image/") {
                return .success(data)
            }

            // 표준 WDA JSON 응답: {"value": "<base64 PNG>", "sessionId": "..."}
            guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
                return .failure(.message("WDA 응답을 JSON으로 파싱하지 못했습니다(\(url.absoluteString))."))
            }
            guard let base64Value = json["value"]?.stringValue, !base64Value.isEmpty else {
                let preview = String(data: data.prefix(300), encoding: .utf8) ?? ""
                return .failure(.message("WDA 응답에 base64 'value' 필드가 없습니다: \(preview)"))
            }
            guard let decoded = Data(base64Encoded: base64Value, options: .ignoreUnknownCharacters),
                  !decoded.isEmpty else {
                return .failure(.message("WDA 스크린샷 base64 디코딩에 실패했습니다."))
            }
            return .success(decoded)
        }
    }

    // MARK: - Image Resize & Compression

    private static func transcodeScreenshot(
        _ rawData: Data,
        format: ScreenshotFormat,
        maxDimension: Int,
        quality: Int
    ) -> Result<EncodedImage, SimpleError> {
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil) else {
            return .failure(.message("WDA에서 받은 데이터를 이미지로 디코딩하지 못했습니다."))
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let origWidth = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let origHeight = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let needsDownscale = maxDimension > 0 && max(origWidth, origHeight) > maxDimension

        let cgImage: CGImage?
        if needsDownscale {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDimension
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }

        guard let image = cgImage else {
            return .failure(.message("스크린샷 이미지 렌더링(리사이즈)에 실패했습니다."))
        }

        let outputData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            outputData,
            format.utTypeIdentifier,
            1,
            nil
        ) else {
            return .failure(.message("이미지 인코더(\(format.mimeType)) 초기화에 실패했습니다."))
        }

        var encodeOptions: [CFString: Any] = [:]
        if format == .jpeg {
            encodeOptions[kCGImageDestinationLossyCompressionQuality] = Double(quality) / 100.0
        }
        CGImageDestinationAddImage(destination, image, encodeOptions as CFDictionary)

        guard CGImageDestinationFinalize(destination) else {
            return .failure(.message("이미지 인코딩(\(format.mimeType))에 실패했습니다."))
        }

        return .success(EncodedImage(
            data: outputData as Data,
            width: image.width,
            height: image.height,
            format: format
        ))
    }

    // MARK: - Helpers

    private static func clamp(_ value: Int, min lower: Int, max upper: Int) -> Int {
        Swift.min(Swift.max(value, lower), upper)
    }

    private static func formatByteCount(_ bytes: Int) -> String {
        if bytes >= 1024 * 1024 {
            let mb = Double(bytes) / (1024.0 * 1024.0)
            return String(format: "%.2f MB", mb)
        }
        let kb = max(1, bytes / 1024)
        return "\(kb) KB"
    }
}
