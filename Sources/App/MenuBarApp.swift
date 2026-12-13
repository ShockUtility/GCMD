import AppKit
import SwiftUI

/// macOS 메뉴바에 상주하며 로컬 GCMD 데몬과 옵션 창을 호스팅하는 SwiftUI 앱 진입점입니다.
@MainActor
struct GCMDMenuBarApp: App {
    @State private var controller = DaemonController()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(controller: controller)
        } label: {
            Image(systemName: controller.menuBarSymbolName)
                .symbolRenderingMode(.hierarchical)
                .accessibilityLabel(L10n.menuBarAccessibilityLabel(controller.language))
        }
        .menuBarExtraStyle(.window)

        Window("\(L10n.settingsWindowTitle(controller.language)) - \(MCPServer.compactVersion)", id: "settings") {
            SettingsView(controller: controller)
        }
        .windowResizability(.contentSize)
    }
}
