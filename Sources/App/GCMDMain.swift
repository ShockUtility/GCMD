import Darwin
import Foundation

@main
struct GCMDMain {
    @MainActor
    static func main() {
        // SIGPIPE로 인해 연결 종료 시 프로세스가 비정상 크래시하지 않도록 무시합니다.
        Darwin.signal(SIGPIPE, SIG_IGN)

        let args = CommandLine.arguments
        if args.contains("--version") || args.contains("-v") {
            print("\(MCPServer.serverName) \(MCPServer.displayVersion)")
            return
        }
        if args.contains("--help") || args.contains("-h") {
            print("GCMD \(MCPServer.displayVersion) (macOS Menu Bar MCP HTTP Server)")
            print("Endpoint: http://127.0.0.1:38080/mcp (포트는 설정 창에서 변경 가능)")
            print("Tools: check_status, run_command, manage_app, wda_screenshot, wda_act")
            return
        }

        GCMDMenuBarApp.main()
    }
}
