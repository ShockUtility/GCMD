import Foundation

/// GCMD MCP 서버가 노출하는 5종 로컬 상태·빌드·명령·앱 관리·WDA 스크린샷 도구 스키마 정의입니다.
enum ToolDefinitions {
    static var allTools: JSONValue {
        .array([
            checkStatusTool,
            runProjectTool,
            runCommandTool,
            manageAppTool,
            wdaScreenshotTool
        ])
    }

    /// 0. `check_status`: 파라미터 없이 호출해 GCMD 메뉴바 앱의 접속 상태를 즉시 반환합니다.
    private static var checkStatusTool: JSONValue {
        let desc = "GCMD 메뉴바 앱(로컬 데몬)의 연결 상태, PID, 포트, 버전, 일시 차단, 인증 여부 및 폴더별 규칙을 확인합니다. "
            + "사용자가 추가 지시 없이 호출하거나 연결·접속 상태를 물을 때 이 도구를 호출하세요."
        return .object([
            "name": .string("check_status"),
            "title": .string("Check status"),
            "description": .string(desc),
            "inputSchema": .object([
                "type": .string("object"),
                "properties": .object([:]),
                "required": .array([])
            ]),
            "annotations": .object([
                "title": .string("Check status"),
                "readOnlyHint": .bool(true),
                "destructiveHint": .bool(false),
                "idempotentHint": .bool(true),
                "openWorldHint": .bool(false)
            ])
        ])
    }

    /// 1. `run_project`: 프로젝트의 `./run.sh`를 정식 로그인 세션(Keychain 코드 서명·앱 기동 포함)으로 실행합니다.
    private static var runProjectTool: JSONValue {
        let desc = "지정한 macOS 프로젝트 루트의 ./run.sh 스크립트를 실제 로그인 세션"
            + "(Keychain 코드 서명 및 앱 실행 포함)으로 실행합니다."
        let modeDesc = "실행 모드: debug(기본 빌드·실행), release(--release), "
            + "install(--install 설치·실행), test(--test 린트·단위테스트), bump_only(--bump-only)"
        return .object([
            "name": .string("run_project"),
            "title": .string("Run project"),
            "description": .string(desc),
            "inputSchema": .object([
                "type": .string("object"),
                "properties": .object([
                    "project_path": .object([
                        "type": .string("string"),
                        "description": .string("run.sh가 위치한 macOS 프로젝트 루트 경로")
                    ]),
                    "mode": .object([
                        "type": .string("string"),
                        "enum": .array([
                            .string("debug"),
                            .string("release"),
                            .string("install"),
                            .string("test"),
                            .string("bump_only")
                        ]),
                        "description": .string(modeDesc)
                    ]),
                    "no_bump": .object([
                        "type": .string("boolean"),
                        "description": .string("true이면 --no-bump 옵션을 전달해 빌드 번호 증가를 건너뜁니다.")
                    ]),
                    "clean": .object([
                        "type": .string("boolean"),
                        "description": .string("true이면 --clean 옵션을 전달해 로컬 빌드 캐시를 정리한 뒤 실행합니다.")
                    ]),
                    "reset": .object([
                        "type": .string("boolean"),
                        "description": .string("true이면 --reset 옵션을 전달해 앱 컨테이너·설정을 초기화합니다.")
                    ]),
                    "timeout_seconds": .object([
                        "type": .string("integer"),
                        "description": .string("최대 대기 시간(초, 기본 600, 범위 10~1800)")
                    ])
                ]),
                "required": .array([.string("project_path")])
            ]),
            "annotations": .object([
                "title": .string("Run project"),
                "readOnlyHint": .bool(false),
                "destructiveHint": .bool(true),
                "idempotentHint": .bool(false),
                "openWorldHint": .bool(false)
            ])
        ])
    }

    /// 2. `run_command`: 로컬 macOS 로그인 환경에서 셸 명령을 실행합니다.
    private static var runCommandTool: JSONValue {
        let cmdDesc = "실행할 zsh 커맨드라인 문자열 (예: xcodebuild ..., swift test, git status)"
        return .object([
            "name": .string("run_command"),
            "title": .string("Run command"),
            "description": .string(
                "사용자 macOS 로그인 세션(Keychain·Homebrew·Xcode CLI·LaunchServices 접근 가능)에서 로컬 커맨드라인 명령을 실행합니다. WDA 스크린샷을 가져올 때는 이 도구 대신 wda_screenshot을 사용하세요."
            ),
            "inputSchema": .object([
                "type": .string("object"),
                "properties": .object([
                    "command": .object([
                        "type": .string("string"),
                        "description": .string(cmdDesc)
                    ]),
                    "cwd": .object([
                        "type": .string("string"),
                        "description": .string("작업 디렉터리 경로 (생략 시 사용자 홈 디렉터리)")
                    ]),
                    "timeout_seconds": .object([
                        "type": .string("integer"),
                        "description": .string("최대 대기 시간(초, 기본 300, 범위 1~1800)")
                    ])
                ]),
                "required": .array([.string("command")])
            ]),
            "annotations": .object([
                "title": .string("Run command"),
                "readOnlyHint": .bool(false),
                "destructiveHint": .bool(true),
                "idempotentHint": .bool(false),
                "openWorldHint": .bool(true)
            ])
        ])
    }

    /// 3. `manage_app`: macOS `.app` 번들의 실행·종료·실행 상태(PID·버전) 확인을 수행합니다.
    private static var manageAppTool: JSONValue {
        let targetDesc = ".app 번들 경로(예: /Applications/MyApp.app) 또는 앱 이름"
        return .object([
            "name": .string("manage_app"),
            "title": .string("Manage app"),
            "description": .string(
                "빌드된 macOS .app 번들 또는 앱 이름으로 앱을 실행(launch), 정상 종료(quit), 또는 현재 PID 및 번들 버전(status)을 조회합니다."
            ),
            "inputSchema": .object([
                "type": .string("object"),
                "properties": .object([
                    "action": .object([
                        "type": .string("string"),
                        "enum": .array([
                            .string("launch"),
                            .string("quit"),
                            .string("status")
                        ]),
                        "description": .string("수행할 동작: launch(실행), quit(종료), status(PID 및 번들 버전 확인)")
                    ]),
                    "target": .object([
                        "type": .string("string"),
                        "description": .string(targetDesc)
                    ]),
                    "new_instance": .object([
                        "type": .string("boolean"),
                        "description": .string("launch 시 true이면 open -n으로 새 인스턴스를 기동합니다(기본 false).")
                    ])
                ]),
                "required": .array([.string("action"), .string("target")])
            ]),
            "annotations": .object([
                "title": .string("Manage app"),
                "readOnlyHint": .bool(false),
                "destructiveHint": .bool(false),
                "idempotentHint": .bool(false),
                "openWorldHint": .bool(false)
            ])
        ])
    }

    /// 4. `wda_screenshot`: WebDriverAgent `/screenshot` 응답을 MCP 이미지 콘텐츠(또는 파일)로 반환합니다.
    private static var wdaScreenshotTool: JSONValue {
        let desc = "WebDriverAgent(WDA)의 /screenshot 엔드포인트에서 iOS 기기 화면 스크린샷을 가져와 "
            + "MCP 표준 이미지 콘텐츠(JPEG/PNG)로 반환합니다. WDA 스크린샷을 확인하거나 화면 상태를 시각적으로 분석할 때는 "
            + "run_command로 직접 요청하지 말고 반드시 이 도구를 사용하세요. "
            + "필요 시 리사이즈·JPEG 압축으로 토큰과 응답 크기를 줄이거나, 이미지 렌더링이 지원되지 않는 클라이언트를 위해 "
            + "로컬 파일로 저장할 수 있으며, 텍스트 결과에 최신 이미지의 로컬 HTTP URL(http://127.0.0.1:38080/screenshots/latest.jpg)을 함께 반환합니다."
        return .object([
            "name": .string("wda_screenshot"),
            "title": .string("WDA screenshot"),
            "description": .string(desc),
            "inputSchema": .object([
                "type": .string("object"),
                "properties": .object([
                    "wda_url": .object([
                        "type": .string("string"),
                        "description": .string("WDA 베이스 URL (예: http://<wda-host>:8100) 또는 전체 /screenshot URL")
                    ]),
                    "session_id": .object([
                        "type": .string("string"),
                        "description": .string("특정 WDA 세션 ID. 지정 시 /session/{session_id}/screenshot, 생략 시 /screenshot 호출")
                    ]),
                    "format": .object([
                        "type": .string("string"),
                        "enum": .array([.string("jpeg"), .string("png")]),
                        "description": .string("반환 이미지 포맷 (기본값: jpeg)")
                    ]),
                    "max_dimension": .object([
                        "type": .string("integer"),
                        "description": .string("긴 변 기준 최대 픽셀(기본값: 1280, 범위 0~4096, 0이면 리사이즈 생략)")
                    ]),
                    "quality": .object([
                        "type": .string("integer"),
                        "description": .string("JPEG 압축 품질(기본값: 80, 범위 10~100, format이 jpeg일 때만 적용)")
                    ]),
                    "timeout_seconds": .object([
                        "type": .string("integer"),
                        "description": .string("WDA HTTP 요청 타임아웃(초, 기본값: 15, 범위 3~60)")
                    ]),
                    "output_mode": .object([
                        "type": .string("string"),
                        "enum": .array([.string("image"), .string("file"), .string("both")]),
                        "description": .string("반환 방식: image(MCP 이미지 반환, 기본), file(파일 저장 후 경로 반환), both(이미지+파일 저장)")
                    ]),
                    "save_path": .object([
                        "type": .string("string"),
                        "description": .string("output_mode가 file 또는 both일 때 저장할 경로 (생략 시 앱 임시 디렉터리에 gcmd-wda-screenshot-<timestamp>.<ext>로 저장)")
                    ])
                ]),
                "required": .array([.string("wda_url")])
            ]),
            "annotations": .object([
                "title": .string("WDA screenshot"),
                "readOnlyHint": .bool(true),
                "destructiveHint": .bool(false),
                "idempotentHint": .bool(true),
                "openWorldHint": .bool(true)
            ])
        ])
    }
}
