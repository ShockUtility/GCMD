import Foundation

/// GCMD MCP 서버가 노출하는 6종 로컬 상태·빌드·명령·앱 관리·WDA 제어·스크린샷 도구 스키마 정의입니다.
enum ToolDefinitions {
    static var allTools: JSONValue {
        .array([
            checkStatusTool,
            runProjectTool,
            runCommandTool,
            manageAppTool,
            wdaScreenshotTool,
            wdaActTool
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
                "사용자 macOS 로그인 세션(Keychain·Homebrew·Xcode CLI·LaunchServices 접근 가능)에서 로컬 커맨드라인 명령을 실행합니다. WDA 조작에는 wda_act를, 스크린샷 조회에는 wda_screenshot을 사용하세요."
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
            + "기본(output_mode: image)은 디스크에 저장하지 않고 메모리에서 MCP 이미지만 반환하며, "
            + "output_mode가 file 또는 both일 때만 중복되지 않는 고유 ID로 저장하고 로컬 HTTP URL(http://127.0.0.1:38080/screenshots/<id>.<ext>)을 함께 반환합니다."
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
                        "description": .string("반환 방식: image(메모리 MCP 이미지만 반환, 기본), file(고유 ID 파일 저장 + 경로/URL 반환), both(MCP 이미지 + 고유 ID 파일 저장/URL 반환)")
                    ]),
                    "save_path": .object([
                        "type": .string("string"),
                        "description": .string("output_mode가 file 또는 both일 때 저장할 경로 (생략 시 앱 임시 디렉터리에 gcmd-wda-<id>.<ext>로 저장)")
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

    /// 5. `wda_act`: WDA 세션 자동 캐싱, 4종 액션 배치 실행(tap/swipe/type_text/wait), 실행 후 자동 스냅샷·UI 요약을 제공합니다.
    private static var wdaActTool: JSONValue {
        let desc = "WebDriverAgent(WDA)에서 iOS 기기를 배치 조작(tap, swipe, type_text, wait)하고, "
            + "세션 및 논리 해상도(pt) 자동 캐싱과 실행 후 스크린샷(선택적 UI 트리 요약)을 한 번에 반환합니다. "
            + "모든 좌표(x, y, from, to)는 스크린샷 픽셀(px)이 아닌 iOS 논리 포인트(pt) 기준이며, "
            + "응답 텍스트에 기준 논리 해상도와 스크린샷 픽셀 해상도가 함께 표기됩니다. "
            + "예측 가능한 액션은 한 호출에 5~10개씩 최대한 묶어 보내세요. 기본값은 스크린샷 없이 UI 요약만 반환하므로, "
            + "스크린샷(return_screenshot: true)은 시각 확인이 꼭 필요한 마일스톤에서만 켜세요. "
            + "배치 중간에 액션이 실패하면 즉시 중단하고 실패 시점의 스크린샷을 자동으로 함께 반환합니다. "
            + "성공 시에도 output_mode(file/both)로 파일 저장이나 로컬 HTTP URL을 받으려면 return_screenshot: true를 함께 지정해야 합니다."
        return .object([
            "name": .string("wda_act"),
            "title": .string("WDA act"),
            "description": .string(desc),
            "inputSchema": .object([
                "type": .string("object"),
                "properties": .object([
                    "wda_url": .object([
                        "type": .string("string"),
                        "description": .string("WDA 베이스 URL (예: http://<wda-host>:8100)")
                    ]),
                    "actions": .object([
                        "type": .string("array"),
                        "description": .string("순차 실행할 액션 배열 (생략 또는 빈 배열 시 현재 상태 스냅샷만 반환). 지원 type: tap, swipe, type_text, wait"),
                        "items": .object([
                            "type": .string("object"),
                            "properties": .object([
                                "type": .object([
                                    "type": .string("string"),
                                    "enum": .array([
                                        .string("tap"),
                                        .string("swipe"),
                                        .string("type_text"),
                                        .string("wait")
                                    ]),
                                    "description": .string("액션 종류: tap | swipe | type_text | wait")
                                ]),
                                "x": .object([
                                    "type": .string("number"),
                                    "description": .string("tap X 좌표 (논리 pt)")
                                ]),
                                "y": .object([
                                    "type": .string("number"),
                                    "description": .string("tap Y 좌표 (논리 pt)")
                                ]),
                                "label": .object([
                                    "type": .string("string"),
                                    "description": .string("tap 대상 접근성 라벨/이름 (화면에 표시 중인 요소만 네이티브 검색)")
                                ]),
                                "match": .object([
                                    "type": .string("string"),
                                    "enum": .array([.string("exact"), .string("contains")]),
                                    "description": .string("label 매칭 방식 (기본값: exact)")
                                ]),
                                "from": .object([
                                    "type": .string("array"),
                                    "items": .object(["type": .string("number")]),
                                    "description": .string("swipe 시작 좌표 [x, y] (논리 pt)")
                                ]),
                                "to": .object([
                                    "type": .string("array"),
                                    "items": .object(["type": .string("number")]),
                                    "description": .string("swipe 종료 좌표 [x, y] (논리 pt)")
                                ]),
                                "duration_ms": .object([
                                    "type": .string("integer"),
                                    "description": .string("swipe 이동 시간(ms, 기본값: 300, 범위 50~5000)")
                                ]),
                                "text": .object([
                                    "type": .string("string"),
                                    "description": .string("type_text로 입력할 문자열")
                                ]),
                                "ms": .object([
                                    "type": .string("integer"),
                                    "description": .string("wait 대기 시간(ms, 기본값: 300, 범위 0~10000)")
                                ])
                            ]),
                            "required": .array([.string("type")])
                        ])
                    ]),
                    "settle_ms": .object([
                        "type": .string("integer"),
                        "description": .string("마지막 액션 완료 후 스냅샷 촬영 전 대기 시간(ms, 기본값: 300, 범위 0~5000)")
                    ]),
                    "return_screenshot": .object([
                        "type": .string("boolean"),
                        "description": .string("실행 후 스크린샷 자동 반환 여부 (기본값: 성공 시 false, 액션 실패 시 자동 캡처; 마일스톤 확인 시 true 지정)")
                    ]),
                    "return_ui_summary": .object([
                        "type": .string("boolean"),
                        "description": .string("실행 후 표시 중인 주요 UI 요소 요약(논리 pt 중심 좌표 포함) 반환 여부 (기본값: true)")
                    ]),
                    "ui_summary_limit": .object([
                        "type": .string("integer"),
                        "description": .string("UI 요약 최대 요소 수 (기본값: 40, 범위 1~120)")
                    ]),
                    "output_mode": .object([
                        "type": .string("string"),
                        "enum": .array([.string("image"), .string("file"), .string("both")]),
                        "description": .string("스크린샷 반환 방식 (기본값: image — 메모리 반환만 수행; file/both 지정 시 고유 ID 파일 저장 및 로컬 HTTP URL 발급, 단 성공 시에도 적용하려면 return_screenshot: true가 함께 필요)")
                    ]),
                    "format": .object([
                        "type": .string("string"),
                        "enum": .array([.string("jpeg"), .string("png")]),
                        "description": .string("스크린샷 포맷 (기본값: jpeg)")
                    ]),
                    "max_dimension": .object([
                        "type": .string("integer"),
                        "description": .string("스크린샷 긴 변 최대 픽셀 (기본값: 1280, 범위 0~4096)")
                    ]),
                    "quality": .object([
                        "type": .string("integer"),
                        "description": .string("JPEG 품질 (기본값: 80, 범위 10~100)")
                    ]),
                    "save_path": .object([
                        "type": .string("string"),
                        "description": .string("output_mode가 file 또는 both일 때 저장 경로 (생략 시 앱 임시 디렉터리; 성공 시에도 저장하려면 return_screenshot: true가 함께 필요)")
                    ]),
                    "session_id": .object([
                        "type": .string("string"),
                        "description": .string("특정 WDA 세션 ID를 강제 지정할 때만 입력 (생략 시 자동 캐싱 및 복구)")
                    ]),
                    "timeout_seconds": .object([
                        "type": .string("integer"),
                        "description": .string("WDA HTTP 요청 타임아웃(초, 기본값: 15, 범위 3~60)")
                    ])
                ]),
                "required": .array([.string("wda_url")])
            ]),
            "annotations": .object([
                "title": .string("WDA act"),
                "readOnlyHint": .bool(false),
                "destructiveHint": .bool(false),
                "idempotentHint": .bool(false),
                "openWorldHint": .bool(true)
            ])
        ])
    }
}
