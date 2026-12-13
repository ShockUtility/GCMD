import Foundation

/// 메뉴바 팝오버의 최근 실행 이력에 표시되는 도구 실행 기록입니다.
struct ExecutionLogEntry: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let toolName: String
    let summary: String
    let durationSeconds: Double
    let isError: Bool
    let outputPreview: String

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        toolName: String,
        summary: String,
        durationSeconds: Double,
        isError: Bool,
        outputPreview: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.toolName = toolName
        self.summary = summary
        self.durationSeconds = durationSeconds
        self.isError = isError
        self.outputPreview = outputPreview
    }
}
