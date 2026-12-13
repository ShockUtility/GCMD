import Foundation

/// 앱 UI 표시 언어 (기본값: 영어)입니다.
enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case korean = "ko"
    case japanese = "ja"

    var id: String { rawValue }

    var nativeName: String {
        switch self {
        case .english: return "English"
        case .korean: return "한국어"
        case .japanese: return "日本語"
        }
    }
}

/// 영어(기본)·한국어·일본어 실시간 UI 다국어 문자열 제공기입니다.
enum L10n {
    // MARK: - Window & Accessibility

    static func settingsWindowTitle(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "GCMD Settings"
        case .korean: return "GCMD 설정"
        case .japanese: return "GCMD 設定"
        }
    }

    static func menuBarAccessibilityLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "GCMD Local MCP Server"
        case .korean: return "GCMD 로컬 실행 데몬"
        case .japanese: return "GCMD ローカル MCP サーバー"
        }
    }

    // MARK: - Status & Summary

    static func statusStopped(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Stopped"
        case .korean: return "중지됨"
        case .japanese: return "停止中"
        }
    }

    static func statusPaused(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Paused"
        case .korean: return "일시 차단됨"
        case .japanese: return "一時停止中"
        }
    }

    static func statusRunning(_ count: Int, _ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Running (\(count))"
        case .korean: return "실행 중 (\(count))"
        case .japanese: return "実行中 (\(count))"
        }
    }

    static func statusReady(port: UInt16, _ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Ready · :\(port)"
        case .korean: return "대기 중 · :\(port)"
        case .japanese: return "待機中 · :\(port)"
        }
    }

    static func folderRulesSummary(count: Int, _ lang: AppLanguage) -> String {
        switch lang {
        case .english: return count == 1 ? "1 folder rule" : "\(count) folder rules"
        case .korean: return "폴더별 규칙 \(count)개"
        case .japanese: return "フォルダールール \(count)件"
        }
    }

    // MARK: - Common Actions

    static func start(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Start"
        case .korean: return "시작"
        case .japanese: return "開始"
        }
    }

    static func stop(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Stop"
        case .korean: return "중지"
        case .japanese: return "停止"
        }
    }

    static func copy(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Copy"
        case .korean: return "복사"
        case .japanese: return "コピー"
        }
    }

    static func copied(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Copied"
        case .korean: return "복사됨"
        case .japanese: return "コピー済み"
        }
    }

    static func apply(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Apply"
        case .korean: return "적용"
        case .japanese: return "適用"
        }
    }

    static func regenerate(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Regenerate"
        case .korean: return "재발급"
        case .japanese: return "再生成"
        }
    }

    static func settingsButton(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Settings..."
        case .korean: return "설정..."
        case .japanese: return "設定..."
        }
    }

    static func clearLogs(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Clear History"
        case .korean: return "이력 비우기"
        case .japanese: return "履歴をクリア"
        }
    }

    static func quit(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Quit"
        case .korean: return "종료"
        case .japanese: return "終了"
        }
    }

    // MARK: - Popover

    static func pauseRequests(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Pause Requests"
        case .korean: return "요청 일시 차단"
        case .japanese: return "リクエストを一時停止"
        }
    }

    static func recentActivity(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Recent Activity"
        case .korean: return "최근 실행 이력"
        case .japanese: return "最近の実行履歴"
        }
    }

    static func emptyActivityTitle(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Idle"
        case .korean: return "대기 중"
        case .japanese: return "待機中"
        }
    }

    static func emptyActivityHint(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Activity will appear here when @GCMD is called from Gemini."
        case .korean: return "Gemini 앱에서 @GCMD를 호출하면 여기에 표시됩니다."
        case .japanese: return "Gemini アプリから @GCMD を呼び出すとここに表示されます。"
        }
    }

    // MARK: - Settings Tabs & Sections

    static func tabGeneralServer(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "General & Server"
        case .korean: return "일반 및 서버"
        case .japanese: return "一般・サーバー"
        }
    }

    static func tabAccessControl(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Access Control"
        case .korean: return "접근 권한"
        case .japanese: return "アクセス権限"
        }
    }

    static func sectionMCPServer(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "MCP HTTP Server"
        case .korean: return "MCP HTTP 서버"
        case .japanese: return "MCP HTTP サーバー"
        }
    }

    static func endpointLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Endpoint"
        case .korean: return "엔드포인트"
        case .japanese: return "エンドポイント"
        }
    }

    static func portLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Port"
        case .korean: return "포트 번호"
        case .japanese: return "ポート番号"
        }
    }

    static func requireAuthToken(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Require Auth Token"
        case .korean: return "토큰 인증 사용"
        case .japanese: return "トークン認証を使用"
        }
    }

    static func authTokenLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Auth Token"
        case .korean: return "인증 토큰"
        case .japanese: return "認証トークン"
        }
    }

    static func authTokenHint(_ lang: AppLanguage) -> String {
        switch lang {
        case .english:
            return "Copy the endpoint URL above (including ?token=...) into Gemini. Authorization: Bearer headers are also supported."
        case .korean:
            return "토큰이 포함된 위 엔드포인트 URL(?token=...)을 복사해 Gemini에 등록하세요. Authorization: Bearer 헤더도 지원합니다."
        case .japanese:
            return "トークン付きのエンドポイント URL（?token=...）をコピーして Gemini に登録してください。Authorization: Bearer ヘッダーにも対応しています。"
        }
    }

    static func sectionExecution(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Execution & App"
        case .korean: return "실행 및 앱 동작"
        case .japanese: return "実行とアプリ動作"
        }
    }

    static func languageLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Language"
        case .korean: return "언어"
        case .japanese: return "言語"
        }
    }

    static func defaultTimeoutLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Default Command Timeout"
        case .korean: return "기본 명령 타임아웃"
        case .japanese: return "デフォルトタイムアウト"
        }
    }

    static func secondsFormatted(_ seconds: Int, _ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "\(seconds)s"
        case .korean: return "\(seconds)초"
        case .japanese: return "\(seconds)秒"
        }
    }

    static func maxHistoryLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Max Activity History"
        case .korean: return "최근 실행 이력 보관 수"
        case .japanese: return "履歴の最大保存件数"
        }
    }

    static func countFormatted(_ count: Int, _ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "\(count)"
        case .korean: return "\(count)개"
        case .japanese: return "\(count)件"
        }
    }

    static func launchAtLogin(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Launch at Login"
        case .korean: return "로그인 시 자동 실행"
        case .japanese: return "ログイン時に自動起動"
        }
    }

    static func resetDescription(homePath: String, _ lang: AppLanguage) -> String {
        switch lang {
        case .english:
            return "Reset port (38080), language, and folder rules (/ Read, \(homePath) Write) to defaults."
        case .korean:
            return "포트(38080), 언어, 폴더별 규칙(/ 읽기, \(homePath) 쓰기)을 초기 상태로 되돌립니다."
        case .japanese:
            return "ポート(38080)、言語、フォルダールール（/ 読み取り、\(homePath) 書き込み）を初期状態に戻します。"
        }
    }

    static func resetDefaults(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Reset Defaults"
        case .korean: return "기본값 복원"
        case .japanese: return "初期値に戻す"
        }
    }

    // MARK: - Access Control Tab

    static func sectionFolderRules(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Folder Rules"
        case .korean: return "폴더별 규칙"
        case .japanese: return "フォルダールール"
        }
    }

    static func addFolder(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Add Folder"
        case .korean: return "폴더 추가"
        case .japanese: return "フォルダー追加"
        }
    }

    static func openPanelAddPrompt(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Add"
        case .korean: return "추가"
        case .japanese: return "追加"
        }
    }

    static func emptyFolderRulesTitle(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "No folder rules configured."
        case .korean: return "등록된 폴더별 규칙이 없습니다."
        case .japanese: return "フォルダールールが登録されていません。"
        }
    }

    static func emptyFolderRulesHint(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Paths without a matching rule are blocked by default."
        case .korean: return "규칙이 없는 경로는 기본적으로 접근이 차단됩니다."
        case .japanese: return "ルールが一致しないパスはデフォルトでアクセスが拒否されます。"
        }
    }

    static func folderRulesPrecedenceNote(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "More specific subfolder rules take precedence over parent folder rules."
        case .korean: return "하위 폴더 규칙이 상위 폴더 규칙보다 우선 적용됩니다."
        case .japanese: return "より具体的なサブフォルダーのルールが親フォルダーより優先されます。"
        }
    }

    static func deleteRuleTooltip(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Remove rule"
        case .korean: return "규칙 삭제"
        case .japanese: return "ルールを削除"
        }
    }

    // MARK: - Validation Errors

    static func invalidPortError(_ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Port must be a number between 1024 and 65535."
        case .korean: return "포트는 1024~65535 사이의 숫자여야 합니다."
        case .japanese: return "ポート番号は 1024〜65535 の数値で指定してください。"
        }
    }

    static func launchAtLoginFailed(_ detail: String, _ lang: AppLanguage) -> String {
        switch lang {
        case .english: return "Failed to update Launch at Login: \(detail)"
        case .korean: return "로그인 항목 설정 실패: \(detail)"
        case .japanese: return "自動起動の設定に失敗しました: \(detail)"
        }
    }
}
