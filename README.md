# GCMD (macOS Menu Bar MCP HTTP Server)

Gemini 데스크톱 앱 등의 Seatbelt 샌드박스(`sandbox-exec`) 제약(SwiftPM 중첩 `sandbox_apply` 차단, Keychain 코드 서명 차단, 앱 번들 실행 차단)을 해결하는 **순수 Swift 6 macOS Xcode 메뉴바 앱(`GCMD.xcodeproj`)**입니다.

## 아키텍처

```text
Gemini 앱 (MCP Streamable HTTP 클라이언트)
   └─ POST http://127.0.0.1:38080/mcp (?token=... 또는 Bearer 헤더 선택)
        ▼
GCMD.app (macOS 메뉴바 앱 · 일반 로그인 세션)
   ├─ 메뉴바 팝오버 & 설정 창 (포트, 토큰 인증, 폴더별 규칙, 타임아웃, 자동 실행)
   └─ MCP 도구 실행: check_status / run_project / run_command / manage_app
```

## 빌드 및 배포

- **Xcode**: `open GCMD.xcodeproj` → `⌘R`
- **CLI**:
  - `./run.sh` — Debug 빌드 후 실행
  - `./run.sh --release` — Release 빌드 후 실행
  - `./run.sh --install` — Release 빌드 후 `/Applications/GCMD.app` 배포 및 실행
  - `./run.sh --clean --install` — 클린 빌드 후 배포

> `project.yml`을 수정한 경우 `xcodegen generate`로 `GCMD.xcodeproj`를 재생성할 수 있습니다.
