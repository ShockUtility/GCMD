import SwiftUI

/// 최근 실행된 MCP 명령 1건을 표시하고 클릭 시 출력 미리보기를 펼치는 행 뷰입니다.
struct ExecutionLogRowView: View {
    let entry: ExecutionLogEntry
    @State private var isExpanded = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: entry.isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(entry.isError ? .red : .green)
                        .font(.subheadline)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(entry.toolName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(Self.timeFormatter.string(from: entry.timestamp))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Text(String(format: "%.2fs", entry.durationSeconds))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(entry.toolName) \(entry.summary) 로그 상세 토글")

            if isExpanded, !entry.outputPreview.isEmpty {
                Text(entry.outputPreview)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }
}
