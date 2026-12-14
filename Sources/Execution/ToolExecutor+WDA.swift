import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// `output_mode`가 `file` 또는 `both`일 때만 고유 ID로 스크린샷을 등록해 `/screenshots/<id>.<ext>`로 서빙하고,
/// 자동 생성된 임시 파일이 누적되지 않도록 최대 개수 제한 및 종료 시 정리를 담당하는 스레드 안전 저장소입니다.
final class WDAScreenshotStore: @unchecked Sendable {
    struct Entry: Sendable {
        let fileName: String
        let filePath: String
        let mimeType: String
        let isManagedTempFile: Bool
    }

    static let shared = WDAScreenshotStore()

    private let lock = NSLock()
    private let maxEntries = 30
    private var entriesByName: [String: Entry] = [:]
    private var insertionOrder: [String] = []

    private init() {
        purgeStaleTempFilesOnDisk()
    }

    static func makeUniqueID() -> String {
        let timestampMs = Int64(Date().timeIntervalSince1970 * 1000)
        let randomPart = UInt64.random(in: 0...0xFFFF_FFFF_FFFF)
        return String(format: "%lld-%012llx", timestampMs, randomPart)
    }

    func register(
        id: String,
        fileExtension: String,
        imageData: Data,
        filePath: String,
        mimeType: String,
        isManagedTempFile: Bool
    ) -> String {
        let fileName = "\(id).\(fileExtension)"
        let servedPath: String
        let servedIsManagedTemp: Bool

        if isManagedTempFile {
            servedPath = filePath
            servedIsManagedTemp = true
        } else {
            // 명시적 save_path를 반복 재사용해 덮어쓰더라도 기존 ID가 새 이미지로 바뀌지 않도록 별도 임시 스냅샷을 보관한다.
            let snapshotURL = FileManager.default.temporaryDirectory
                .appending(path: "gcmd-wda-\(fileName)")
            if (try? imageData.write(to: snapshotURL, options: .atomic)) != nil {
                servedPath = PathAccessPolicy.normalizePath(snapshotURL.path(percentEncoded: false))
                servedIsManagedTemp = true
            } else {
                servedPath = filePath
                servedIsManagedTemp = false
            }
        }

        let entry = Entry(
            fileName: fileName,
            filePath: servedPath,
            mimeType: mimeType,
            isManagedTempFile: servedIsManagedTemp
        )

        var evictedPaths: [String] = []
        lock.lock()
        if !servedIsManagedTemp {
            // 임시 사본 생성이 불가능한 예외 상황에서는 동일 경로를 가리키던 이전 ID를 만료시켜 덮어쓴 이미지를 서빙하지 않게 한다.
            let staleNames = entriesByName.values
                .filter { $0.filePath == servedPath && $0.fileName != fileName }
                .map(\.fileName)
            for stale in staleNames {
                entriesByName.removeValue(forKey: stale)
                insertionOrder.removeAll { $0 == stale }
            }
        }
        if let existing = entriesByName[fileName], existing.isManagedTempFile, existing.filePath != servedPath {
            evictedPaths.append(existing.filePath)
        }
        entriesByName[fileName] = entry
        insertionOrder.removeAll { $0 == fileName }
        insertionOrder.append(fileName)

        while insertionOrder.count > maxEntries {
            let oldestName = insertionOrder.removeFirst()
            if let removed = entriesByName.removeValue(forKey: oldestName), removed.isManagedTempFile {
                evictedPaths.append(removed.filePath)
            }
        }
        lock.unlock()

        for path in evictedPaths {
            try? FileManager.default.removeItem(atPath: path)
        }
        return fileName
    }

    func load(fileName: String) -> (data: Data, mimeType: String)? {
        guard Self.isSafeServedFileName(fileName) else { return nil }

        lock.lock()
        let entry = entriesByName[fileName]
        lock.unlock()

        guard let entry else { return nil }
        guard let data = try? Data(contentsOf: URL(filePath: entry.filePath)), !data.isEmpty else {
            return nil
        }
        return (data, entry.mimeType)
    }

    func cleanupAll() {
        var pathsToDelete: [String] = []
        lock.lock()
        for entry in entriesByName.values where entry.isManagedTempFile {
            pathsToDelete.append(entry.filePath)
        }
        entriesByName.removeAll()
        insertionOrder.removeAll()
        lock.unlock()

        for path in pathsToDelete {
            try? FileManager.default.removeItem(atPath: path)
        }
        purgeStaleTempFilesOnDisk()
    }

    private static func isSafeServedFileName(_ name: String) -> Bool {
        guard !name.isEmpty,
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains("..") else {
            return false
        }
        let allowed = CharacterSet(charactersIn: "0123456789abcdef-.")
        guard name.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return false
        }
        return name.hasSuffix(".jpg") || name.hasSuffix(".png")
    }

    private func purgeStaleTempFilesOnDisk() {
        let tempDir = FileManager.default.temporaryDirectory
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: tempDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in items {
            let name = url.lastPathComponent
            if name == "gcmd-wda-latest.jpg"
                || name.hasPrefix("gcmd-wda-screenshot-")
                || name.hasPrefix("gcmd-wda-") {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}

/// `ToolExecutor`의 WebDriverAgent(WDA) 스크린샷 조회(`wda_screenshot`) 및 공용 WDA 유틸리티 확장입니다.
extension ToolExecutor {
    enum WDAScreenshotFormat: String {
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

    enum WDAOutputMode: String {
        case image
        case file
        case both
    }

    enum WDASimpleError: Error {
        case message(String)

        var text: String {
            switch self {
            case .message(let msg): return msg
            }
        }
    }

    final class WDAHTTPResponseLatch: @unchecked Sendable {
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

    struct WDAEncodedImage {
        let data: Data
        let width: Int
        let height: Int
        let format: WDAScreenshotFormat
    }

    struct WDAScreenshotCaptureOutcome {
        let encoded: WDAEncodedImage
        let outputMode: WDAOutputMode
        let savedPath: String?
        let imageURL: String?
        let sizeLabel: String

        var dimensionLabel: String { "\(encoded.width)x\(encoded.height)" }
    }

    private struct ResolvedSaveDestination {
        let id: String
        let path: String
        let isManagedTempFile: Bool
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
        guard let format = WDAScreenshotFormat(rawValue: formatRaw) else {
            return toolResult(text: "지원하지 않는 format 값입니다(jpeg 또는 png): \(formatRaw)", isError: true)
        }

        let outputModeRaw = (arguments["output_mode"]?.stringValue ?? "image").lowercased()
        guard let outputMode = WDAOutputMode(rawValue: outputModeRaw) else {
            return toolResult(text: "지원하지 않는 output_mode 값입니다(image, file, both): \(outputModeRaw)", isError: true)
        }

        let maxDimension = wdaClamp(arguments["max_dimension"]?.intValue ?? 1280, min: 0, max: 4096)
        let quality = wdaClamp(arguments["quality"]?.intValue ?? 80, min: 10, max: 100)
        let timeoutSeconds = wdaClamp(arguments["timeout_seconds"]?.intValue ?? 15, min: 3, max: 60)

        let capture: WDAScreenshotCaptureOutcome
        switch captureWDAScreenshot(
            targetURL: targetURL,
            format: format,
            outputMode: outputMode,
            maxDimension: maxDimension,
            quality: quality,
            timeoutSeconds: timeoutSeconds,
            rawSavePath: arguments["save_path"]?.stringValue,
            port: port
        ) {
        case .success(let outcome):
            capture = outcome
        case .failure(let error):
            return toolResult(text: error.text, isError: true)
        }

        switch capture.outputMode {
        case .image:
            let caption = "WDA screenshot captured (\(capture.dimensionLabel), \(capture.encoded.format.mimeType), \(capture.sizeLabel))"
            return toolResult(
                content: [
                    imageContent(base64Data: capture.encoded.data.base64EncodedString(), mimeType: capture.encoded.format.mimeType),
                    textContent(caption)
                ],
                isError: false
            )
        case .file:
            let pathText = capture.savedPath ?? ""
            var caption = "Saved WDA screenshot: \(pathText) (\(capture.dimensionLabel), \(capture.encoded.format.mimeType), \(capture.sizeLabel))"
            if let imageURL = capture.imageURL {
                caption += "\nURL: \(imageURL)"
            }
            return toolResult(text: caption, isError: false)
        case .both:
            let pathText = capture.savedPath ?? ""
            var caption = "WDA screenshot captured & saved: \(pathText) (\(capture.dimensionLabel), \(capture.encoded.format.mimeType), \(capture.sizeLabel))"
            if let imageURL = capture.imageURL {
                caption += "\nURL: \(imageURL)"
            }
            return toolResult(
                content: [
                    imageContent(base64Data: capture.encoded.data.base64EncodedString(), mimeType: capture.encoded.format.mimeType),
                    textContent(caption)
                ],
                isError: false
            )
        }
    }

    static func captureWDAScreenshot(
        targetURL: URL,
        format: WDAScreenshotFormat,
        outputMode: WDAOutputMode,
        maxDimension: Int,
        quality: Int,
        timeoutSeconds: Int,
        rawSavePath: String?,
        port: UInt16
    ) -> Result<WDAScreenshotCaptureOutcome, WDASimpleError> {
        let saveDestination: ResolvedSaveDestination?
        if outputMode == .file || outputMode == .both {
            switch resolveAndValidateSavePath(rawSavePath: rawSavePath, format: format) {
            case .success(let destination):
                saveDestination = destination
            case .failure(let error):
                return .failure(error)
            }
        } else {
            saveDestination = nil
        }

        let rawImageData: Data
        switch fetchWDAScreenshotData(from: targetURL, timeoutSeconds: timeoutSeconds) {
        case .success(let data):
            rawImageData = data
        case .failure(let error):
            return .failure(error)
        }

        let encoded: WDAEncodedImage
        switch transcodeScreenshot(rawImageData, format: format, maxDimension: maxDimension, quality: quality) {
        case .success(let result):
            encoded = result
        case .failure(let error):
            return .failure(error)
        }

        var savedPathDescription: String?
        var servedImageURL: String?
        if let destination = saveDestination {
            do {
                let saveURL = URL(filePath: destination.path)
                try FileManager.default.createDirectory(
                    at: saveURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try encoded.data.write(to: saveURL, options: .atomic)
                savedPathDescription = destination.path
                let servedName = WDAScreenshotStore.shared.register(
                    id: destination.id,
                    fileExtension: format.fileExtension,
                    imageData: encoded.data,
                    filePath: destination.path,
                    mimeType: format.mimeType,
                    isManagedTempFile: destination.isManagedTempFile
                )
                servedImageURL = "http://\(MCPHTTPServer.defaultHost):\(port)/screenshots/\(servedName)"
            } catch {
                return .failure(.message("스크린샷 파일 저장 실패(\(destination.path)): \(error.localizedDescription)"))
            }
        }

        return .success(WDAScreenshotCaptureOutcome(
            encoded: encoded,
            outputMode: outputMode,
            savedPath: savedPathDescription,
            imageURL: servedImageURL,
            sizeLabel: wdaFormatByteCount(encoded.data.count)
        ))
    }

    // MARK: - URL Normalization

    /// `wda_url`에서 `/screenshot`, `/session/...`, 끝 슬래시를 제거한 정규화된 WDA 베이스 URL을 반환합니다.
    static func buildWDABaseURL(rawURL: String) -> URL? {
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
        if let sessionRange = normalizedPath.range(of: "/session/") {
            normalizedPath = String(normalizedPath[..<sessionRange.lowerBound])
        }
        if normalizedPath.hasSuffix("/screenshot") {
            normalizedPath = String(normalizedPath.dropLast("/screenshot".count))
        }
        while normalizedPath.hasSuffix("/") {
            normalizedPath.removeLast()
        }
        components.path = normalizedPath
        components.query = nil
        components.fragment = nil
        return components.url
    }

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
        format: WDAScreenshotFormat
    ) -> Result<ResolvedSaveDestination, WDASimpleError> {
        let settings = AppSettingsStore.load()
        let uniqueID = WDAScreenshotStore.makeUniqueID()
        let isDefaultTempPath: Bool
        let candidatePath: String

        if let raw = rawSavePath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            isDefaultTempPath = false
            candidatePath = PathAccessPolicy.normalizePath(raw)
        } else {
            isDefaultTempPath = true
            let fileName = "gcmd-wda-\(uniqueID).\(format.fileExtension)"
            let tempFileURL = FileManager.default.temporaryDirectory.appending(path: fileName)
            candidatePath = PathAccessPolicy.normalizePath(tempFileURL.path(percentEncoded: false))
        }

        // 앱 임시 디렉터리(및 /tmp, /private/tmp)는 명시적 금지 규칙이 없는 한 쓰기를 허용합니다.
        if isDefaultTempPath || isSafeTempScreenshotPath(candidatePath) {
            if isExplicitlyDeniedTempPath(candidatePath, settings: settings) {
                return .failure(.message("접근 권한 차단: 임시 경로가 명시적으로 금지되어 있습니다: \(candidatePath)"))
            }
            return .success(ResolvedSaveDestination(
                id: uniqueID,
                path: candidatePath,
                isManagedTempFile: isDefaultTempPath
            ))
        }

        if let accessError = PathAccessPolicy.validatePathAccess(candidatePath, requiresWrite: true, settings: settings) {
            return .failure(.message("접근 권한 차단: \(accessError)"))
        }
        return .success(ResolvedSaveDestination(
            id: uniqueID,
            path: candidatePath,
            isManagedTempFile: false
        ))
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

    static func performWDAHTTPRequest(
        url: URL,
        method: String = "GET",
        jsonBody: JSONValue? = nil,
        accept: String = "application/json",
        timeoutSeconds: Int
    ) -> Result<(Data, HTTPURLResponse), WDASimpleError> {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = TimeInterval(timeoutSeconds)
        config.timeoutIntervalForResource = TimeInterval(timeoutSeconds)
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let jsonBody {
            do {
                request.httpBody = try JSONEncoder().encode(jsonBody)
                request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            } catch {
                return .failure(.message("WDA 요청 JSON 인코딩 실패: \(error.localizedDescription)"))
            }
        }

        let latch = WDAHTTPResponseLatch()
        let task = session.dataTask(with: request) { data, response, error in
            if let error {
                latch.complete(.failure(error))
                return
            }
            guard let httpResponse = response as? HTTPURLResponse, let data else {
                latch.complete(.failure(WDASimpleError.message("WDA로부터 유효한 HTTP 응답을 받지 못했습니다.")))
                return
            }
            latch.complete(.success((data, httpResponse)))
        }
        task.resume()

        guard let outcome = latch.wait(timeoutSeconds: timeoutSeconds + 2) else {
            task.cancel()
            return .failure(.message("WDA 요청 시간이 초과되었습니다(\(timeoutSeconds)초): \(url.absoluteString)"))
        }

        switch outcome {
        case .failure(let error):
            return .failure(.message("WDA 요청 실패(\(url.absoluteString)): \(error.localizedDescription)"))
        case .success(let pair):
            return .success(pair)
        }
    }

    private static func fetchWDAScreenshotData(
        from url: URL,
        timeoutSeconds: Int
    ) -> Result<Data, WDASimpleError> {
        switch performWDAHTTPRequest(
            url: url,
            method: "GET",
            accept: "application/json, image/*",
            timeoutSeconds: timeoutSeconds
        ) {
        case .failure(let error):
            return .failure(error)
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
        format: WDAScreenshotFormat,
        maxDimension: Int,
        quality: Int
    ) -> Result<WDAEncodedImage, WDASimpleError> {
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

        return .success(WDAEncodedImage(
            data: outputData as Data,
            width: image.width,
            height: image.height,
            format: format
        ))
    }

    // MARK: - Helpers

    static func wdaClamp(_ value: Int, min lower: Int, max upper: Int) -> Int {
        Swift.min(Swift.max(value, lower), upper)
    }

    static func wdaFormatByteCount(_ bytes: Int) -> String {
        if bytes >= 1024 * 1024 {
            let mb = Double(bytes) / (1024.0 * 1024.0)
            return String(format: "%.2f MB", mb)
        }
        let kb = max(1, bytes / 1024)
        return "\(kb) KB"
    }
}
