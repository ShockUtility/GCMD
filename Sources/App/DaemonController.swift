import AppKit
import Foundation
import Observation
import ServiceManagement

/// 메뉴바 앱의 HTTP MCP 서버 수명주기, 언어, 폴더별 규칙·옵션 설정, 실행 로그, 일시 차단, 로그인 자동 실행을 관리합니다.
@MainActor
@Observable
final class DaemonController {
    private(set) var isRunning = false
    var isPaused = false
    private(set) var settings: AppSettings
    var portInput: String
    private(set) var activeRequestCount = 0
    private(set) var activeSummary: String?
    private(set) var recentLogs: [ExecutionLogEntry] = []
    private(set) var lastError: String?
    private(set) var didCopyEndpoint = false
    private(set) var didCopyToken = false
    var launchAtLogin = false

    private var server: MCPHTTPServer?

    init() {
        let loaded = AppSettingsStore.load()
        self.settings = loaded
        self.portInput = String(loaded.port)

        _ = WDAScreenshotStore.shared
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            WDAScreenshotStore.shared.cleanupAll()
        }

        refreshLaunchAtLoginState()
        startServer()
    }

    var language: AppLanguage {
        settings.language
    }

    var port: UInt16 {
        settings.port
    }

    var endpointURL: String {
        let base = "http://\(MCPHTTPServer.defaultHost):\(port)/mcp"
        if settings.requireAuthToken, !settings.authToken.isEmpty {
            return "\(base)?token=\(settings.authToken)"
        }
        return base
    }

    var menuBarSymbolName: String {
        if !isRunning {
            return "terminal"
        }
        if isPaused {
            return "pause.circle.fill"
        }
        if activeRequestCount > 0 {
            return "bolt.horizontal.circle.fill"
        }
        return "terminal.fill"
    }

    var statusText: String {
        if !isRunning {
            return L10n.statusStopped(language)
        }
        if isPaused {
            return L10n.statusPaused(language)
        }
        if activeRequestCount > 0 {
            return L10n.statusRunning(activeRequestCount, language)
        }
        return L10n.statusReady(port: port, language)
    }

    var accessPolicySummary: String {
        L10n.folderRulesSummary(count: settings.folderRules.count, language)
    }

    var isPortDirty: Bool {
        portInput.trimmingCharacters(in: .whitespaces) != String(port)
    }

    func startServer() {
        guard !isRunning else { return }
        lastError = nil

        let handlers = MCPHTTPServer.EventHandlers(
            onRequestStarted: { [weak self] _, summary in
                Task { @MainActor in
                    self?.activeRequestCount += 1
                    self?.activeSummary = summary
                }
            },
            onRequestFinished: { [weak self] entry in
                Task { @MainActor in
                    guard let self else { return }
                    self.activeRequestCount = max(0, self.activeRequestCount - 1)
                    if self.activeRequestCount == 0 {
                        self.activeSummary = nil
                    }
                    self.recentLogs.insert(entry, at: 0)
                    let limit = self.settings.maxLogCount
                    if self.recentLogs.count > limit {
                        self.recentLogs.removeLast(self.recentLogs.count - limit)
                    }
                }
            }
        )

        let newServer = MCPHTTPServer(handlers: handlers)
        newServer.setPaused(isPaused)
        do {
            _ = try newServer.start(port: port)
            server = newServer
            isRunning = true
        } catch {
            lastError = error.localizedDescription
            isRunning = false
        }
    }

    func stopServer() {
        server?.stop()
        server = nil
        isRunning = false
        activeRequestCount = 0
        activeSummary = nil
    }

    func toggleRunning() {
        if isRunning {
            stopServer()
        } else {
            startServer()
        }
    }

    func applyPauseState(_ paused: Bool) {
        server?.setPaused(paused)
    }

    /// 옵션 창에서 입력한 포트를 검증·저장하고 서버를 새 포트로 재시작합니다.
    func applyPortChange() {
        let trimmed = portInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed), parsed >= 1024, parsed <= 65_535 else {
            lastError = L10n.invalidPortError(language)
            portInput = String(port)
            return
        }

        let newPort = UInt16(parsed)
        guard newPort != port || !isRunning else {
            lastError = nil
            return
        }

        let previousPort = port
        let wasRunning = isRunning
        if wasRunning {
            stopServer()
        }

        settings.port = newPort
        portInput = String(newPort)
        AppSettingsStore.save(settings)

        if wasRunning {
            startServer()
            if !isRunning {
                let failureMessage = lastError
                settings.port = previousPort
                portInput = String(previousPort)
                AppSettingsStore.save(settings)
                startServer()
                lastError = failureMessage
            }
        } else {
            lastError = nil
        }
    }

    // MARK: - 언어, 폴더별 규칙 및 기타 옵션 관리

    func updateLanguage(_ newLanguage: AppLanguage) {
        settings.language = newLanguage
        AppSettingsStore.save(settings)
    }

    func addFolderRule(path: String, access: FolderAccessLevel) {
        let normalized = PathAccessPolicy.normalizePath(path)
        if let existingIndex = settings.folderRules.firstIndex(where: {
            PathAccessPolicy.normalizePath($0.path) == normalized
        }) {
            settings.folderRules[existingIndex].path = normalized
            settings.folderRules[existingIndex].access = access
        } else {
            settings.folderRules.append(FolderAccessRule(path: normalized, access: access))
            settings.folderRules.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        AppSettingsStore.save(settings)
    }

    func updateFolderRule(id: UUID, access: FolderAccessLevel) {
        guard let index = settings.folderRules.firstIndex(where: { $0.id == id }) else { return }
        settings.folderRules[index].access = access
        AppSettingsStore.save(settings)
    }

    func removeFolderRule(id: UUID) {
        settings.folderRules.removeAll { $0.id == id }
        AppSettingsStore.save(settings)
    }

    func updateDefaultTimeout(_ seconds: Int) {
        settings.defaultCommandTimeoutSeconds = min(max(seconds, 10), 1800)
        AppSettingsStore.save(settings)
    }

    func updateMaxLogCount(_ count: Int) {
        let clamped = min(max(count, 10), 200)
        settings.maxLogCount = clamped
        if recentLogs.count > clamped {
            recentLogs.removeLast(recentLogs.count - clamped)
        }
        AppSettingsStore.save(settings)
    }

    func updateRequireAuthToken(_ enabled: Bool) {
        settings.requireAuthToken = enabled
        if enabled && settings.authToken.isEmpty {
            settings.authToken = AppSettings.generateAuthToken()
        }
        AppSettingsStore.save(settings)
    }

    func regenerateAuthToken() {
        settings.authToken = AppSettings.generateAuthToken()
        AppSettingsStore.save(settings)
    }

    func copyAuthToken() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(settings.authToken, forType: .string)
        didCopyToken = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            didCopyToken = false
        }
    }

    func resetSettingsToDefaults() {
        let previousPort = settings.port
        settings = AppSettings.defaults()
        portInput = String(settings.port)
        AppSettingsStore.save(settings)
        if previousPort != settings.port && isRunning {
            stopServer()
            startServer()
        }
    }

    func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            lastError = nil
        } catch {
            lastError = L10n.launchAtLoginFailed(error.localizedDescription, language)
        }
        refreshLaunchAtLoginState()
    }

    func copyEndpointURL() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(endpointURL, forType: .string)
        didCopyEndpoint = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            didCopyEndpoint = false
        }
    }

    func clearLogs() {
        recentLogs.removeAll()
    }

    func quitApp() {
        stopServer()
        WDAScreenshotStore.shared.cleanupAll()
        NSApplication.shared.terminate(nil)
    }

    private func refreshLaunchAtLoginState() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
