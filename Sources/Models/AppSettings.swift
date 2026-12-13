import Foundation
import Security

/// 특정 폴더 경로에 적용되는 접근 권한 수준입니다.
enum FolderAccessLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case readOnly
    case readWrite
    case deny

    var id: String { rawValue }

    var displayName: String {
        displayName(for: AppSettingsStore.load().language)
    }

    func displayName(for language: AppLanguage) -> String {
        switch (self, language) {
        case (.readOnly, .english): return "Read"
        case (.readOnly, .korean): return "읽기"
        case (.readOnly, .japanese): return "読み取り"
        case (.readWrite, .english): return "Write"
        case (.readWrite, .korean): return "쓰기"
        case (.readWrite, .japanese): return "書き込み"
        case (.deny, .english): return "Deny"
        case (.deny, .korean): return "금지"
        case (.deny, .japanese): return "拒否"
        }
    }

    var symbolName: String {
        switch self {
        case .readOnly: return "eye"
        case .readWrite: return "pencil"
        case .deny: return "nosign"
        }
    }
}

/// 옵션 페이지에서 관리하는 폴더별 접근 규칙입니다.
struct FolderAccessRule: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var path: String
    var access: FolderAccessLevel

    init(id: UUID = UUID(), path: String, access: FolderAccessLevel) {
        self.id = id
        self.path = path
        self.access = access
    }
}

/// GCMD 앱 전역 설정(서버 포트, 언어, 인증 토큰, 폴더별 규칙, 타임아웃, 이력 수)입니다.
struct AppSettings: Codable, Equatable, Sendable {
    var port: UInt16
    var language: AppLanguage
    var folderRules: [FolderAccessRule]
    var defaultCommandTimeoutSeconds: Int
    var maxLogCount: Int
    var requireAuthToken: Bool
    var authToken: String

    init(
        port: UInt16,
        language: AppLanguage = .english,
        folderRules: [FolderAccessRule],
        defaultCommandTimeoutSeconds: Int,
        maxLogCount: Int,
        requireAuthToken: Bool = false,
        authToken: String = AppSettings.generateAuthToken()
    ) {
        self.port = port
        self.language = language
        self.folderRules = folderRules
        self.defaultCommandTimeoutSeconds = defaultCommandTimeoutSeconds
        self.maxLogCount = maxLogCount
        self.requireAuthToken = requireAuthToken
        self.authToken = authToken
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        port = try container.decodeIfPresent(UInt16.self, forKey: .port) ?? MCPHTTPServer.defaultPort
        language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .english
        folderRules = try container.decodeIfPresent([FolderAccessRule].self, forKey: .folderRules)
            ?? Self.defaultFolderRules()
        defaultCommandTimeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .defaultCommandTimeoutSeconds) ?? 300
        maxLogCount = try container.decodeIfPresent(Int.self, forKey: .maxLogCount) ?? 30
        requireAuthToken = try container.decodeIfPresent(Bool.self, forKey: .requireAuthToken) ?? false
        let decodedToken = try container.decodeIfPresent(String.self, forKey: .authToken) ?? ""
        authToken = decodedToken.isEmpty ? Self.generateAuthToken() : decodedToken
    }

    static func generateAuthToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            return "gcmd_\(hex)"
        }
        return "gcmd_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    static func defaultFolderRules() -> [FolderAccessRule] {
        [
            FolderAccessRule(path: "/", access: .readOnly),
            FolderAccessRule(path: HostEnvironment.realUserHomePath, access: .readWrite)
        ]
    }

    static func defaults() -> AppSettings {
        AppSettings(
            port: MCPHTTPServer.defaultPort,
            language: .english,
            folderRules: defaultFolderRules(),
            defaultCommandTimeoutSeconds: 300,
            maxLogCount: 30,
            requireAuthToken: false,
            authToken: generateAuthToken()
        )
    }
}

/// `UserDefaults`에 `AppSettings`를 저장·조회하는 저장소입니다.
enum AppSettingsStore {
    private static let settingsKey = "gcmd.appSettings.v2"
    private static let legacySettingsKey = "gcommand.appSettings.v2"
    private static let legacySuiteName = "com.shock.g-command"
    private static let legacyPortKey = "mcpServerPort"

    static func load() -> AppSettings {
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            return sanitized(decoded)
        }

        if let legacySuite = UserDefaults(suiteName: legacySuiteName),
           let data = legacySuite.data(forKey: legacySettingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            let migrated = sanitized(decoded)
            save(migrated)
            return migrated
        }

        var settings = AppSettings.defaults()
        let legacyPort = UserDefaults.standard.integer(forKey: legacyPortKey)
        if legacyPort >= 1024 && legacyPort <= 65_535 {
            settings.port = UInt16(legacyPort)
        }
        save(settings)
        return settings
    }

    static func save(_ settings: AppSettings) {
        let clean = sanitized(settings)
        if let data = try? JSONEncoder().encode(clean) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
        UserDefaults.standard.set(Int(clean.port), forKey: legacyPortKey)
    }

    private static func sanitized(_ settings: AppSettings) -> AppSettings {
        var copy = settings
        if copy.port < 1024 {
            copy.port = MCPHTTPServer.defaultPort
        }
        copy.defaultCommandTimeoutSeconds = min(max(copy.defaultCommandTimeoutSeconds, 10), 1800)
        copy.maxLogCount = min(max(copy.maxLogCount, 10), 200)
        if copy.authToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.authToken = AppSettings.generateAuthToken()
        }
        return copy
    }
}
