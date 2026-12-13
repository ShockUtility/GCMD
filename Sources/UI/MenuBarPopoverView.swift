import AppKit
import SwiftUI

/// 메뉴바 아이콘 클릭 시 열리는 GCMD MCP HTTP 서버 제어·모니터링 팝오버 뷰입니다.
struct MenuBarPopoverView: View {
    @Bindable var controller: DaemonController
    @Environment(\.openWindow) private var openWindow

    private var lang: AppLanguage { controller.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            if let errorMessage = controller.lastError {
                errorBanner(errorMessage)
            }
            endpointSection
            quickControlsSection
            logsSection
            footerSection
        }
        .padding(14)
        .frame(width: 368)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("GCMD")
                        .font(.headline)
                    Text(MCPServer.displayVersion)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(controller.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button(
                controller.isRunning ? L10n.stop(lang) : L10n.start(lang),
                action: controller.toggleRunning
            )
            .buttonStyle(.borderedProminent)
            .tint(controller.isRunning ? .secondary : .accentColor)
            .controlSize(.small)
        }
    }

    private var statusColor: Color {
        if !controller.isRunning { return .gray }
        if controller.isPaused { return .orange }
        if controller.activeRequestCount > 0 { return .blue }
        return .green
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
    }

    private var endpointSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(controller.endpointURL)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button {
                    controller.copyEndpointURL()
                } label: {
                    Label(
                        controller.didCopyEndpoint ? L10n.copied(lang) : L10n.copy(lang),
                        systemImage: controller.didCopyEndpoint ? "checkmark.circle.fill" : "doc.on.doc"
                    )
                    .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(controller.didCopyEndpoint ? .green : .accentColor)
            }

            HStack(spacing: 6) {
                Image(systemName: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(controller.accessPolicySummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private var quickControlsSection: some View {
        HStack {
            Label(L10n.pauseRequests(lang), systemImage: "hand.raised.fill")
                .font(.subheadline)
                .foregroundStyle(.primary)
            Spacer()
            Toggle(L10n.pauseRequests(lang), isOn: $controller.isPaused)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!controller.isRunning)
                .onChange(of: controller.isPaused) { _, newValue in
                    controller.applyPauseState(newValue)
                }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private var logsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.recentActivity(lang))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let active = controller.activeSummary {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(active)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            if controller.recentLogs.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "terminal")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                    Text(L10n.emptyActivityTitle(lang))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(L10n.emptyActivityHint(lang))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(controller.recentLogs) { entry in
                            ExecutionLogRowView(entry: entry)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
    }

    private var footerSection: some View {
        HStack {
            Button(L10n.clearLogs(lang), systemImage: "trash", action: controller.clearLogs)
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
                .disabled(controller.recentLogs.isEmpty)

            Spacer()

            Button(L10n.settingsButton(lang), systemImage: "gearshape", action: openSettingsWindow)
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .keyboardShortcut(",")

            Button(L10n.quit(lang), systemImage: "power", action: controller.quitApp)
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .keyboardShortcut("q")
                .padding(.leading, 8)
        }
        .padding(.top, 2)
    }

    private func openSettingsWindow() {
        openWindow(id: "settings")
        NSApp.activate(ignoringOtherApps: true)
    }
}
