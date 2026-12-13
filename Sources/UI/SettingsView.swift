import AppKit
import SwiftUI

/// 메뉴바 앱의 옵션 창(일반 및 서버, 폴더별 규칙)입니다.
struct SettingsView: View {
    @Bindable var controller: DaemonController

    @State private var selectedTab: SettingsTab = .general
    @State private var newRuleAccess: FolderAccessLevel = .readWrite

    private var lang: AppLanguage { controller.language }

    enum SettingsTab: String, CaseIterable, Identifiable {
        case general
        case access

        var id: String { rawValue }

        func title(for lang: AppLanguage) -> String {
            switch self {
            case .general: return L10n.tabGeneralServer(lang)
            case .access: return L10n.tabAccessControl(lang)
            }
        }

        var symbolName: String {
            switch self {
            case .general: return "gearshape"
            case .access: return "lock.shield"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            tabHeader
            Divider()
            Group {
                switch selectedTab {
                case .general:
                    generalServerTab
                case .access:
                    accessControlTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 620, height: 600)
        .navigationTitle("\(L10n.settingsWindowTitle(lang)) - \(MCPServer.compactVersion)")
    }

    private var tabHeader: some View {
        HStack {
            Spacer()
            Picker("", selection: $selectedTab) {
                ForEach(SettingsTab.allCases) { tab in
                    Label(tab.title(for: lang), systemImage: tab.symbolName)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - 1. 일반 및 서버 탭

    private var generalServerTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            serverSection
            executionSection
            Spacer(minLength: 0)
            resetSection
        }
        .padding(16)
    }

    private var serverSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.sectionMCPServer(lang), systemImage: "network")
                .font(.subheadline.weight(.semibold))

            if let errorMessage = controller.lastError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.caption)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                Text(L10n.endpointLabel(lang))
                    .font(.subheadline)
                    .frame(width: 110, alignment: .leading)
                Text(controller.endpointURL)
                    .font(.system(.subheadline, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                Button(controller.didCopyEndpoint ? L10n.copied(lang) : L10n.copy(lang)) {
                    controller.copyEndpointURL()
                }
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                Text(L10n.portLabel(lang))
                    .font(.subheadline)
                    .frame(width: 110, alignment: .leading)
                TextField("38080", text: $controller.portInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.subheadline, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                    .onSubmit {
                        controller.applyPortChange()
                    }
                Button(L10n.apply(lang), action: controller.applyPortChange)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!controller.isPortDirty && controller.isRunning)
                Spacer()
                Text(controller.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                Text(L10n.requireAuthToken(lang))
                    .font(.subheadline)
                Spacer()
                Toggle(L10n.requireAuthToken(lang), isOn: Binding(
                    get: { controller.settings.requireAuthToken },
                    set: { controller.updateRequireAuthToken($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            if controller.settings.requireAuthToken {
                HStack(spacing: 8) {
                    Text(L10n.authTokenLabel(lang))
                        .font(.subheadline)
                        .frame(width: 110, alignment: .leading)
                    Text(controller.settings.authToken)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button(controller.didCopyToken ? L10n.copied(lang) : L10n.copy(lang)) {
                        controller.copyAuthToken()
                    }
                    .controlSize(.small)
                    Button(L10n.regenerate(lang)) {
                        controller.regenerateAuthToken()
                    }
                    .controlSize(.small)
                }

                Text(L10n.authTokenHint(lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private var executionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.sectionExecution(lang), systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))

            HStack {
                Text(L10n.languageLabel(lang))
                    .font(.subheadline)
                Spacer()
                Picker("", selection: Binding(
                    get: { controller.settings.language },
                    set: { controller.updateLanguage($0) }
                )) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option.nativeName).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }

            HStack {
                Text(L10n.defaultTimeoutLabel(lang))
                    .font(.subheadline)
                Spacer()
                Stepper(
                    L10n.secondsFormatted(controller.settings.defaultCommandTimeoutSeconds, lang),
                    value: Binding(
                        get: { controller.settings.defaultCommandTimeoutSeconds },
                        set: { controller.updateDefaultTimeout($0) }
                    ),
                    in: 10...1800,
                    step: 30
                )
                .font(.system(.subheadline, design: .monospaced))
            }

            HStack {
                Text(L10n.maxHistoryLabel(lang))
                    .font(.subheadline)
                Spacer()
                Stepper(
                    L10n.countFormatted(controller.settings.maxLogCount, lang),
                    value: Binding(
                        get: { controller.settings.maxLogCount },
                        set: { controller.updateMaxLogCount($0) }
                    ),
                    in: 10...200,
                    step: 10
                )
                .font(.system(.subheadline, design: .monospaced))
            }

            Divider()

            HStack {
                Text(L10n.pauseRequests(lang))
                    .font(.subheadline)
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

            HStack {
                Text(L10n.launchAtLogin(lang))
                    .font(.subheadline)
                Spacer()
                Toggle(L10n.launchAtLogin(lang), isOn: $controller.launchAtLogin)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: controller.launchAtLogin) { _, newValue in
                        controller.updateLaunchAtLogin(newValue)
                    }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private var resetSection: some View {
        HStack {
            Text(L10n.resetDescription(homePath: HostEnvironment.realUserHomePath, lang))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button(L10n.resetDefaults(lang), role: .destructive) {
                controller.resetSettingsToDefaults()
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 2. 접근 권한 탭

    private var accessControlTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            folderRulesSection
        }
        .padding(16)
    }

    private var folderRulesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(L10n.sectionFolderRules(lang), systemImage: "list.bullet.rectangle")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("", selection: $newRuleAccess) {
                    ForEach(FolderAccessLevel.allCases) { level in
                        Text(level.displayName(for: lang)).tag(level)
                    }
                }
                .labelsHidden()
                .frame(width: 96)
                Button(L10n.addFolder(lang), systemImage: "folder.badge.plus") {
                    for picked in pickFolders(initialPath: HostEnvironment.realUserHomePath) {
                        controller.addFolderRule(path: picked, access: newRuleAccess)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if controller.settings.folderRules.isEmpty {
                VStack(spacing: 4) {
                    Text(L10n.emptyFolderRulesTitle(lang))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(L10n.emptyFolderRulesHint(lang))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(controller.settings.folderRules) { rule in
                            folderRuleRow(rule)
                        }
                    }
                }
                .frame(maxHeight: 400)
            }

            Text(L10n.folderRulesPrecedenceNote(lang))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func folderRuleRow(_ rule: FolderAccessRule) -> some View {
        HStack(spacing: 8) {
            Image(systemName: iconForAccess(rule.access))
                .foregroundStyle(colorForAccess(rule.access))
                .frame(width: 18)

            Text(PathAccessPolicy.displayPath(rule.path))
                .font(.system(.subheadline, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(rule.path)

            Spacer(minLength: 8)

            Picker("", selection: Binding(
                get: { rule.access },
                set: { controller.updateFolderRule(id: rule.id, access: $0) }
            )) {
                ForEach(FolderAccessLevel.allCases) { level in
                    Text(level.displayName(for: lang)).tag(level)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 210)

            Button {
                controller.removeFolderRule(id: rule.id)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(L10n.deleteRuleTooltip(lang))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Helpers

    private func pickFolders(initialPath: String) -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        panel.prompt = L10n.openPanelAddPrompt(lang)
        let normalized = PathAccessPolicy.normalizePath(initialPath)
        if FileManager.default.fileExists(atPath: normalized) {
            panel.directoryURL = URL(filePath: normalized, directoryHint: .isDirectory)
        }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.map { $0.path(percentEncoded: false) }
    }

    private func iconForAccess(_ access: FolderAccessLevel) -> String {
        switch access {
        case .readOnly: return "eye.fill"
        case .readWrite: return "pencil.circle.fill"
        case .deny: return "nosign"
        }
    }

    private func colorForAccess(_ access: FolderAccessLevel) -> Color {
        switch access {
        case .readOnly: return .blue
        case .readWrite: return .green
        case .deny: return .red
        }
    }
}
