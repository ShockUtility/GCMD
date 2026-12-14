# GCMD

[English](README.md) | **한국어** | [日本語](README.ja.md)

**GCMD**는 Swift 6와 SwiftUI로 작성된 네이티브 macOS 메뉴바 **MCP(Model Context Protocol) Streamable HTTP 서버**입니다.

사용자의 일반 macOS 로그인 세션에서 동작하여, Gemini 데스크톱 앱 등 샌드박스 제약이 있는 AI 클라이언트가 중첩 샌드박스 오류 없이 Xcode/Swift 프로젝트 빌드, Keychain 코드 서명, 로컬 CLI 실행, macOS 앱 관리를 수행할 수 있게 해줍니다.

## 주요 기능

- **내장 루프백 MCP HTTP 서버**: `Network.framework`(`NWListener`) 기반으로 `127.0.0.1`에만 바인딩됩니다(기본 포트 `38080`, 설정에서 변경 가능). WDA 스크린샷 저장(`output_mode`: `file` 또는 `both`)을 명시적으로 요청한 경우에만 중복되지 않는 고유 ID를 발급해 `localhost` 전용 `GET /screenshots/<id>.<ext>`로 응답하며, 오래된 임시 파일은 자동 정리됩니다.
- **MCP `2025-06-18` Streamable HTTP 지원**: 표준 메타데이터와 함께 6개 도구를 제공합니다.
  - `check_status` — 연결 상태, PID, 엔드포인트, 버전, 인증 여부, 폴더별 규칙 조회(읽기 전용).
  - `run_project` — macOS 프로젝트 빌드 및 실행(`./run.sh`, Xcode, SwiftPM).
  - `run_command` — macOS 로그인 세션에서 `zsh` 명령 실행(Keychain, Homebrew, Xcode CLI, LaunchServices).
  - `manage_app` — macOS `.app` 번들 실행·종료·재실행.
  - `wda_screenshot` — WebDriverAgent에서 iOS 스크린샷을 캡처합니다(`wda_url`, `output_mode`: `image` / `file` / `both`, 기본 `image`). 기본(`image`)은 디스크 저장 없이 메모리에서 MCP 이미지만 반환하며, `file`·`both` 지정 시에만 고유 ID로 저장(`save_path` 생략 시 `FileManager.default.temporaryDirectory`)하고 `GET /screenshots/<id>.<ext>` URL을 함께 반환합니다.
  - `wda_act` — WebDriverAgent에서 iOS 화면을 배치 조작합니다(`wda_url`, `actions`: `tap`, `swipe`, `type_text`, `wait`). 세션·논리 해상도(`pt`) 자동 캐싱, 단계별 소요 시간 계측, 실패 시 즉시 중단(Fail-fast)을 지원하며 모든 좌표는 논리 `pt` 기준입니다. 기본으로 화면에 표시 중인 UI 요약만 반환하고(`return_ui_summary: true`, `ui_summary_limit: 40`), 스크린샷은 마일스톤 확인(`return_screenshot: true`) 또는 액션 실패 시 캡처합니다.
- **폴더별 접근 제어**: 디렉터리별로 **읽기(Read)**, **쓰기(Write)**, **차단(Deny)** 규칙을 지정할 수 있습니다(더 구체적인 경로 우선 적용).
- **토큰 인증 (기본 켜짐)**: 최초 실행 시 인증 토큰이 자동 생성되어 URL 쿼리 파라미터 또는 HTTP 인증 헤더로 로컬 엔드포인트를 보호합니다(설정에서 끌 수 있음).
- **메뉴바 UI 및 실시간 다국어**: 실시간 요청 상태, 실행 이력 로그, 일시 차단 토글, 로그인 시 자동 실행, **English**(기본)·**한국어**·**日本語** 즉시 전환을 지원합니다.

## 아키텍처

```text
MCP 클라이언트 (예: Gemini 데스크톱 앱)
   ├─ POST http://127.0.0.1:38080/mcp
   └─ GET  http://127.0.0.1:38080/screenshots/<id>.<ext>  (localhost 전용, 요청 시 발급되는 고유 ID)
        ▼
GCMD.app (macOS 메뉴바 앱 · 사용자 로그인 세션)
   ├─ 메뉴바 팝오버 & 설정 창 (포트, 토큰 인증, 폴더별 규칙, 언어, 자동 실행)
   └─ MCP 도구: check_status / run_project / run_command / manage_app / wda_screenshot / wda_act
```

## MCP 클라이언트 등록

사용 중인 MCP 클라이언트에 로컬 서버 엔드포인트를 등록합니다.

- **기본값 (토큰 인증 켜짐)**: **설정 → 일반 및 서버**에서 자동 생성된 토큰이 포함된 전체 엔드포인트 URL을 바로 복사해 등록하세요.
- **토큰 인증을 끈 경우**: `http://127.0.0.1:38080/mcp`
- **WDA 스크린샷 사용 예시 (Gemini 앱)**: `@GCMD http://<wda-host>:8100 에서 output_mode both로 아이폰 화면 캡처해 줘.`
- **WDA 배치 조작 예시 (Gemini 앱)**: `@GCMD http://<wda-host>:8100 에서 wda_act로 설정 앱 열고 아래로 스크롤한 뒤 return_screenshot true로 화면 보여 줘.`

![Gemini MCP 설정 가이드](Resources/guide.webp)

## 요구 사항

- macOS 15.0 이상
- Xcode 16 이상 (Swift 6)
- 선택 사항: `xcodegen`(`project.yml` 수정 시), `xcbeautify`(CLI 빌드 로그 포맷팅)

## 빌드 및 배포

- **Xcode**: `open GCMD.xcodeproj` → `⌘R`
- **CLI (`./run.sh`)**:
  - `./run.sh` — Debug 구성으로 빌드 후 실행 (기본값)
  - `./run.sh --release` — Release 구성으로 빌드 후 실행
  - `./run.sh --install` — Release 빌드 후 `/Applications/GCMD.app`으로 배포 및 실행
  - `./run.sh --clean --install` — DerivedData 초기화 후 클린 빌드 및 배포
  - `./run.sh --no-bump` — 빌드 번호 자동 증가 생략
  - `./run.sh --no-launch` — 빌드·배포 후 자동 실행 생략

> `project.yml`을 수정한 경우 `xcodegen generate`로 `GCMD.xcodeproj`를 재생성할 수 있습니다.
