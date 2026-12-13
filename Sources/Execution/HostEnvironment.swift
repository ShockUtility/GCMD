import Darwin
import Foundation

/// 호스트 앱이 제한된 PATH나 임시 HOME을 전달하더라도 실제 macOS 로그인 사용자 세션 환경을 복원합니다.
enum HostEnvironment {
    /// `getpwuid(getuid())` 기반으로 조회한 실제 macOS 사용자 홈 디렉터리 절대 경로입니다(예: `/Users/shock`).
    static var realUserHomePath: String {
        if let passwdPtr = Darwin.getpwuid(Darwin.getuid()),
           let dirPtr = passwdPtr.pointee.pw_dir {
            let resolved = String(cString: dirPtr)
            if !resolved.isEmpty {
                return resolved
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
    }

    /// 실제 로그인 사용자 이름입니다.
    static var realUserName: String {
        if let passwdPtr = Darwin.getpwuid(Darwin.getuid()),
           let namePtr = passwdPtr.pointee.pw_name {
            let resolved = String(cString: namePtr)
            if !resolved.isEmpty {
                return resolved
            }
        }
        return NSUserName()
    }

    /// Keychain·Xcode·Homebrew(`xcodegen`, `swiftlint`, `xcbeautify`)가 정상 동작하는 표준 환경변수 맵을 구성합니다.
    static func buildCleanEnvironment(overrides: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let realHome = realUserHomePath
        env["HOME"] = realHome
        env["USER"] = realUserName
        env["LOGNAME"] = realUserName
        env.removeValue(forKey: "CFFIXED_USER_HOME")

        let requiredPaths = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "\(realHome)/.local/bin",
            "\(realHome)/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        let existingPaths = (env["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
            .filter { !$0.isEmpty }

        var mergedPaths: [String] = []
        var seen: Set<String> = []
        for path in requiredPaths + existingPaths where seen.insert(path).inserted {
            mergedPaths.append(path)
        }
        env["PATH"] = mergedPaths.joined(separator: ":")

        if env["LANG"] == nil {
            env["LANG"] = "ko_KR.UTF-8"
        }

        for (key, value) in overrides where !key.isEmpty {
            env[key] = value
        }
        return env
    }

    /// `~` 경로를 실제 로그인 사용자 홈 경로 기준으로 확장합니다.
    static func expandPath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "~" {
            return realUserHomePath
        }
        if trimmed.hasPrefix("~/") {
            return realUserHomePath + "/" + String(trimmed.dropFirst(2))
        }
        return trimmed
    }
}
