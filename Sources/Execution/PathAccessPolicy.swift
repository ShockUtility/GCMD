import Foundation

/// 기본 접근 권한(읽기: 루트 `/`, 쓰기: 사용자 폴더 `~`)과 사용자 지정 폴더 규칙(읽기·쓰기·금지)을 검증합니다.
enum PathAccessPolicy {
    /// Xcode/컴파일러·임시 빌드 산출물용 시스템 임시 경로는 명시적 금지 규칙이 없는 한 쓰기를 허용합니다.
    private static let systemTempWriteRoots: [String] = [
        "/tmp",
        "/private/tmp",
        "/var/folders",
        "/private/var/folders"
    ]

    /// 경로 문자열을 `~`/`$HOME` 확장 및 표준화해 일관된 절대 경로로 변환합니다.
    static func normalizePath(_ rawPath: String, relativeTo baseDirectory: String? = nil) -> String {
        var expanded = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if expanded.hasPrefix("$HOME/") {
            expanded = HostEnvironment.realUserHomePath + String(expanded.dropFirst("$HOME".count))
        } else if expanded == "$HOME" {
            expanded = HostEnvironment.realUserHomePath
        } else {
            expanded = HostEnvironment.expandPath(expanded)
        }

        let url: URL
        if expanded.hasPrefix("/") {
            url = URL(filePath: expanded).standardizedFileURL
        } else if let baseDirectory {
            url = URL(filePath: baseDirectory, directoryHint: .isDirectory)
                .appending(path: expanded)
                .standardizedFileURL
        } else {
            url = URL(filePath: HostEnvironment.realUserHomePath, directoryHint: .isDirectory)
                .appending(path: expanded)
                .standardizedFileURL
        }

        var result = url.path(percentEncoded: false)
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result.isEmpty ? "/" : result
    }

    /// 표시용 전체 정규화 경로(예: `/Users/shock`)를 반환합니다.
    static func displayPath(_ rawPath: String) -> String {
        normalizePath(rawPath)
    }

    /// 특정 경로에 최종 적용되는 권한을 계산합니다. 가장 구체적인(긴) 하위 폴더 규칙이 우선합니다.
    static func effectiveAccess(for rawPath: String, settings: AppSettings) -> FolderAccessLevel {
        let target = normalizePath(rawPath)

        var bestRule: (path: String, access: FolderAccessLevel)?
        for rule in settings.folderRules {
            let rulePath = normalizePath(rule.path)
            if matches(target: target, prefix: rulePath) {
                if bestRule == nil || rulePath.count > bestRule!.path.count {
                    bestRule = (rulePath, rule.access)
                }
            }
        }

        // 명시적인 하위 규칙이 없고 시스템 임시 빌드 경로(/tmp, /var/folders)에 해당하면 쓰기를 허용합니다.
        if bestRule == nil || bestRule?.path == "/" {
            for tempRoot in systemTempWriteRoots where matches(target: target, prefix: tempRoot) {
                return .readWrite
            }
        }

        return bestRule?.access ?? .deny
    }

    /// 단일 경로에 대한 읽기 또는 쓰기 접근 권한을 검증합니다.
    static func validatePathAccess(
        _ rawPath: String,
        requiresWrite: Bool,
        settings: AppSettings = AppSettingsStore.load()
    ) -> String? {
        let normalized = normalizePath(rawPath)
        let level = effectiveAccess(for: normalized, settings: settings)
        switch level {
        case .deny:
            return "접근 금지된 경로입니다: \(displayPath(normalized))"
        case .readOnly:
            if requiresWrite {
                return "쓰기 권한이 없는 경로입니다(읽기 전용): \(displayPath(normalized)). 설정의 폴더별 규칙에서 '쓰기' 권한을 지정해 주세요."
            }
            return nil
        case .readWrite:
            return nil
        }
    }

    /// `run_command`로 실행할 셸 명령과 작업 디렉터리가 접근 권한 정책에 위배되는지 검증합니다.
    static func validateCommand(
        _ command: String,
        cwd: String,
        settings: AppSettings = AppSettingsStore.load()
    ) -> String? {
        let normalizedCwd = normalizePath(cwd)

        // 작업 디렉터리 자체가 금지 경로면 즉시 차단
        if effectiveAccess(for: normalizedCwd, settings: settings) == .deny {
            return "접근 금지된 작업 디렉터리입니다: \(displayPath(normalizedCwd))"
        }

        let segments = splitShellSegments(command)
        for segment in segments {
            if let violation = validateSegment(segment, cwd: normalizedCwd, settings: settings) {
                return violation
            }
        }
        return nil
    }

    // MARK: - Segment Analysis

    private static let allTargetWriteCommands: Set<String> = [
        "rm", "rmdir", "mkdir", "touch", "chmod", "chown", "chflags",
        "truncate", "shred", "unlink", "mv", "xattr"
    ]

    private static let destinationWriteCommands: Set<String> = [
        "cp", "ditto", "ln", "install", "rsync"
    ]

    private static let cwdMutatingCommands: Set<String> = [
        "unzip", "tar", "git", "npm", "pnpm", "yarn", "brew", "xcodegen", "xcodebuild"
    ]

    private static let gitMutatingSubcommands: Set<String> = [
        "init", "clone", "add", "commit", "checkout", "switch", "reset",
        "clean", "rm", "mv", "merge", "rebase", "cherry-pick", "apply",
        "pull", "stash", "restore"
    ]

    private static func validateSegment(
        _ segment: String,
        cwd: String,
        settings: AppSettings
    ) -> String? {
        let tokens = tokenizeShell(segment)
        guard !tokens.isEmpty else { return nil }

        // 1. 리다이렉션 대상(`> file`, `>> file`)은 항상 쓰기 권한 필요
        let redirectionTargets = extractRedirectionTargets(from: tokens)
        for rawTarget in redirectionTargets {
            if rawTarget == "/dev/null" || rawTarget.hasPrefix("&") { continue }
            let resolved = normalizePath(rawTarget, relativeTo: cwd)
            if let error = validatePathAccess(resolved, requiresWrite: true, settings: settings) {
                return error
            }
        }

        // 2. 명령 본체 토큰(환경변수 대입 및 리다이렉션 제외) 추출
        let commandTokens = stripRedirectionsAndEnvAssignments(from: tokens)
        guard let rawFirst = commandTokens.first else { return nil }
        let executable = URL(filePath: rawFirst).lastPathComponent
        let args = Array(commandTokens.dropFirst())

        // 3. 명령 내 모든 경로 후보가 '금지' 경로에 해당하는지 먼저 검사
        let pathArgs = extractPathCandidates(from: args, cwd: cwd)
        for candidate in pathArgs {
            if let error = validatePathAccess(candidate, requiresWrite: false, settings: settings) {
                return error
            }
        }

        // 4. 쓰기·변경 계열 명령의 쓰기 대상 경로 검증
        if allTargetWriteCommands.contains(executable) {
            if executable == "xattr", !args.contains(where: { $0.contains("w") || $0.contains("d") || $0.contains("c") }) {
                return nil
            }
            if pathArgs.isEmpty {
                return validatePathAccess(cwd, requiresWrite: true, settings: settings)
            }
            for candidate in pathArgs {
                if let error = validatePathAccess(candidate, requiresWrite: true, settings: settings) {
                    return error
                }
            }
            return nil
        }

        if destinationWriteCommands.contains(executable) {
            // cp / ditto / ln / rsync 등은 마지막 경로 인자(목적지)만 쓰기 권한 검증
            if let destination = pathArgs.last {
                return validatePathAccess(destination, requiresWrite: true, settings: settings)
            }
            return validatePathAccess(cwd, requiresWrite: true, settings: settings)
        }

        if executable == "tee" {
            for candidate in pathArgs {
                if let error = validatePathAccess(candidate, requiresWrite: true, settings: settings) {
                    return error
                }
            }
            return nil
        }

        if executable == "sed" || executable == "perl" {
            let isInPlace = args.contains { $0 == "-i" || $0.hasPrefix("-i") }
            if isInPlace {
                for candidate in pathArgs {
                    if let error = validatePathAccess(candidate, requiresWrite: true, settings: settings) {
                        return error
                    }
                }
            }
            return nil
        }

        if executable == "PlistBuddy" {
            let isWriteOp = args.contains { arg in
                arg.hasPrefix("Set ") || arg.hasPrefix("Add ") || arg.hasPrefix("Delete ") || arg.hasPrefix("Merge ")
            }
            if isWriteOp, let plistTarget = pathArgs.last {
                return validatePathAccess(plistTarget, requiresWrite: true, settings: settings)
            }
            return nil
        }

        if cwdMutatingCommands.contains(executable) {
            if executable == "git" {
                let sub = args.first(where: { !$0.hasPrefix("-") }) ?? ""
                guard gitMutatingSubcommands.contains(sub) else { return nil }
            }
            if executable == "tar", !args.contains(where: { $0.contains("x") || $0.contains("c") }) {
                return nil
            }
            return validatePathAccess(cwd, requiresWrite: true, settings: settings)
        }

        return nil
    }

    private static func matches(target: String, prefix: String) -> Bool {
        if prefix == "/" {
            return target.hasPrefix("/")
        }
        return target == prefix || target.hasPrefix(prefix + "/")
    }

    private static func splitShellSegments(_ command: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false

        let chars = Array(command)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if escaped {
                current.append(c)
                escaped = false
                i += 1
                continue
            }
            if c == "\\" && !inSingle {
                escaped = true
                current.append(c)
                i += 1
                continue
            }
            if c == "'" && !inDouble {
                inSingle.toggle()
                current.append(c)
                i += 1
                continue
            }
            if c == "\"" && !inSingle {
                inDouble.toggle()
                current.append(c)
                i += 1
                continue
            }
            if !inSingle && !inDouble {
                if c == ";" || c == "\n" {
                    if !current.trimmingCharacters(in: .whitespaces).isEmpty {
                        segments.append(current)
                    }
                    current = ""
                    i += 1
                    continue
                }
                if (c == "&" || c == "|"), i + 1 < chars.count, chars[i + 1] == c {
                    if !current.trimmingCharacters(in: .whitespaces).isEmpty {
                        segments.append(current)
                    }
                    current = ""
                    i += 2
                    continue
                }
                if c == "|" {
                    if !current.trimmingCharacters(in: .whitespaces).isEmpty {
                        segments.append(current)
                    }
                    current = ""
                    i += 1
                    continue
                }
            }
            current.append(c)
            i += 1
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            segments.append(current)
        }
        return segments
    }

    private static func tokenizeShell(_ segment: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false

        for c in segment {
            if escaped {
                current.append(c)
                escaped = false
                continue
            }
            if c == "\\" && !inSingle {
                escaped = true
                continue
            }
            if c == "'" && !inDouble {
                inSingle.toggle()
                continue
            }
            if c == "\"" && !inSingle {
                inDouble.toggle()
                continue
            }
            if !inSingle && !inDouble && c.isWhitespace {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(c)
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func extractRedirectionTargets(from tokens: [String]) -> [String] {
        var targets: [String] = []
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            if token == ">" || token == ">>" || token == "1>" || token == "1>>" || token == "2>" || token == "2>>" || token == "&>" {
                if i + 1 < tokens.count {
                    targets.append(tokens[i + 1])
                    i += 2
                    continue
                }
            } else if let range = token.range(of: ">>"), range.upperBound < token.endIndex {
                targets.append(String(token[range.upperBound...]))
            } else if let range = token.range(of: ">"), !token.contains("&"), range.upperBound < token.endIndex {
                targets.append(String(token[range.upperBound...]))
            }
            i += 1
        }
        return targets
    }

    private static func stripRedirectionsAndEnvAssignments(from tokens: [String]) -> [String] {
        var result: [String] = []
        var i = 0
        var seenCommand = false
        while i < tokens.count {
            let token = tokens[i]
            if token == ">" || token == ">>" || token == "1>" || token == "1>>" || token == "2>" || token == "2>>" || token == "&>" || token == "<" {
                i += 2
                continue
            }
            if token.hasPrefix(">") || token.hasPrefix("1>") || token.hasPrefix("2>") || token.hasPrefix("&>") {
                i += 1
                continue
            }
            if !seenCommand, token.contains("="), !token.hasPrefix("/"), !token.hasPrefix(".") {
                i += 1
                continue
            }
            seenCommand = true
            result.append(token)
            i += 1
        }
        return result
    }

    private static func extractPathCandidates(from args: [String], cwd: String) -> [String] {
        var results: [String] = []
        for arg in args {
            if arg.isEmpty || arg.hasPrefix("-") { continue }
            if arg.hasPrefix("http://") || arg.hasPrefix("https://") { continue }
            if arg == "/dev/null" { continue }

            // 절대 경로, ~ 경로, $HOME 경로, 상대 경로(./, ../, 슬래시 포함, 또는 cwd 내 실제 존재하는 항목)
            if arg.hasPrefix("/") || arg.hasPrefix("~") || arg.hasPrefix("$HOME")
                || arg.hasPrefix("./") || arg.hasPrefix("../") || arg == "." || arg == ".."
                || arg.contains("/") {
                results.append(normalizePath(arg, relativeTo: cwd))
            } else {
                let candidate = normalizePath(arg, relativeTo: cwd)
                if FileManager.default.fileExists(atPath: candidate) {
                    results.append(candidate)
                }
            }
        }
        return results
    }
}
