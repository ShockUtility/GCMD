import Darwin
import Foundation

/// 파이프 버퍼 데드락 방지(비동기 병렬 드레인), 타임아웃 프로세스 그룹 정리, 대용량 빌드 로그 선두·후미 보존을 제공하는 실행기입니다.
enum ProcessRunner {
    struct ExecutionResult: Sendable {
        let exitCode: Int32
        let didTimeOut: Bool
        let durationSeconds: Double
        let stdout: String
        let stderr: String
    }

    /// 최대 출력 보존 바이트(기본 64KB: 선두 16KB + 후미 48KB 보존으로 `xcodebuild` 최종 오류·서명 결과를 누락 없이 유지).
    private static let maxOutputBytes = 65_536
    private static let headKeepBytes = 16_384
    private static let tailKeepBytes = 49_152

    static func run(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        environment: [String: String],
        timeoutSeconds: Int
    ) throws -> ExecutionResult {
        let clampedTimeout = min(max(timeoutSeconds, 1), 1_800)
        let process = Process()
        process.executableURL = URL(filePath: executablePath)
        process.arguments = arguments
        process.currentDirectoryURL = URL(filePath: workingDirectory, directoryHint: .isDirectory)
        process.environment = environment
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let startTime = ContinuousClock.now
        try process.run()
        let childPID = process.processIdentifier

        let drainGroup = DispatchGroup()
        nonisolated(unsafe) var stdoutData = Data()
        nonisolated(unsafe) var stderrData = Data()

        drainGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            drainGroup.leave()
        }

        drainGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            drainGroup.leave()
        }

        let exitSemaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            process.waitUntilExit()
            exitSemaphore.signal()
        }

        let waitOutcome = exitSemaphore.wait(timeout: .now() + .seconds(clampedTimeout))
        var didTimeOut = false
        if waitOutcome == .timedOut {
            didTimeOut = true
            terminateProcessTree(rootPID: childPID, process: process)
            _ = exitSemaphore.wait(timeout: .now() + .seconds(3))
        }

        _ = drainGroup.wait(timeout: .now() + .seconds(3))
        let elapsed = startTime.duration(to: ContinuousClock.now)
        let durationSeconds = Double(elapsed.components.seconds)
            + (Double(elapsed.components.attoseconds) / 1e18)

        return ExecutionResult(
            exitCode: didTimeOut ? -1 : process.terminationStatus,
            didTimeOut: didTimeOut,
            durationSeconds: durationSeconds,
            stdout: formatCapturedOutput(stdoutData),
            stderr: formatCapturedOutput(stderrData)
        )
    }

    private static func terminateProcessTree(rootPID: pid_t, process: Process) {
        guard rootPID > 0 else { return }
        let pkill = Process()
        pkill.executableURL = URL(filePath: "/usr/bin/pkill")
        pkill.arguments = ["-TERM", "-P", String(rootPID)]
        try? pkill.run()
        pkill.waitUntilExit()

        process.terminate()
        Darwin.kill(rootPID, SIGTERM)
        usleep(500_000)
        if process.isRunning {
            let pkillForce = Process()
            pkillForce.executableURL = URL(filePath: "/usr/bin/pkill")
            pkillForce.arguments = ["-KILL", "-P", String(rootPID)]
            try? pkillForce.run()
            pkillForce.waitUntilExit()
            Darwin.kill(rootPID, SIGKILL)
        }
    }

    private static func formatCapturedOutput(_ data: Data) -> String {
        guard !data.isEmpty else { return "" }
        if data.count <= maxOutputBytes {
            return decodeUTF8Lossy(data)
        }
        let head = decodeUTF8Lossy(data.prefix(headKeepBytes))
        let tail = decodeUTF8Lossy(data.suffix(tailKeepBytes))
        let omittedBytes = data.count - headKeepBytes - tailKeepBytes
        return "\(head)\n\n... [중간 출력 \(omittedBytes) bytes 생략됨] ...\n\n\(tail)"
    }

    private static func decodeUTF8Lossy(_ bytes: Data) -> String {
        String(bytes: bytes, encoding: .utf8)
            ?? String(bytes: bytes, encoding: .isoLatin1)
            ?? ""
    }
}
