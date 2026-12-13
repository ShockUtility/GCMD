import Foundation

/// 로컬 개발·빌드·앱 제어 명령은 허용하되 시스템 루트나 디스크를 파괴하는 치명적 패턴만 사전 차단하는 안전 가드입니다.
enum CommandSafetyPolicy {
    private static let rootDeleteReason = "루트 파일시스템(/) 전체 삭제 명령은 차단됩니다."
    private static let blockedPatterns: [(regex: String, reason: String)] = [
        (#"(?:^|[;&|]\s*)(?:sudo\s+)?rm\s+-[a-zA-Z]*r[a-zA-Z]*f[a-zA-Z]*\s+/(?:\s|$|\*)"#, rootDeleteReason),
        (#"(?:^|[;&|]\s*)(?:sudo\s+)?rm\s+-[a-zA-Z]*f[a-zA-Z]*r[a-zA-Z]*\s+/(?:\s|$|\*)"#, rootDeleteReason),
        (#"(?:^|[;&|]\s*)(?:sudo\s+)?(?:mkfs|newfs)(?:\.[a-zA-Z0-9_]+)?\b"#, "파일시스템 포맷 명령은 차단됩니다."),
        (#"\bdd\b[^\n;|&]*\bof=/dev/r?disk\d+"#, "원시 블록 디스크 덮어쓰기(dd) 명령은 차단됩니다."),
        (#":\(\)\s*\{\s*:\s*\|\s*:\s*&\s*\}\s*;\s*:"#, "포크 폭탄(fork bomb) 패턴은 차단됩니다.")
    ]

    /// 명령어가 안전한지 검사하고 위험 패턴 감지 시 한국어 차단 사유를 반환합니다.
    static func validate(command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "실행할 명령어가 비어 있습니다."
        }
        for entry in blockedPatterns where trimmed.range(of: entry.regex, options: .regularExpression) != nil {
            return entry.reason
        }
        return nil
    }
}
