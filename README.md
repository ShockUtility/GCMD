# GCMD

**English** | [한국어](README.ko.md) | [日本語](README.ja.md)

**GCMD** is a native macOS Menu Bar **MCP (Model Context Protocol) Streamable HTTP Server** written in Swift 6 and SwiftUI.

It runs inside your regular macOS login session so AI desktop clients running inside restricted sandboxes—such as the Gemini desktop app—can build Xcode/Swift projects, sign binaries with Keychain, run local CLI commands, and manage macOS apps without hitting nested sandbox limitations.

## Features

- **Built-in Loopback MCP HTTP Server**: Uses `Network.framework` (`NWListener`) bound strictly to `127.0.0.1` (default port `38080`, configurable in Settings). When a WDA screenshot is explicitly saved (`output_mode`: `file` or `both`), it is registered under a non-colliding unique ID and served on `localhost`-only `GET /screenshots/<id>.<ext>` (auto-pruned and cleaned on app exit).
- **MCP `2025-06-18` Streamable HTTP**: Exposes six tools with standard metadata:
  - `check_status` — Connection state, PID, endpoint, version, auth status, and active folder rules (read-only).
  - `run_project` — Builds and runs macOS projects (`./run.sh`, Xcode, SwiftPM).
  - `run_command` — Runs `zsh` commands in your macOS login session (Keychain, Homebrew, Xcode CLI, LaunchServices).
  - `manage_app` — Launches, terminates, or restarts macOS `.app` bundles.
  - `wda_screenshot` — Captures iOS screenshots from WebDriverAgent (`wda_url`, `output_mode`: `image` / `file` / `both`, default `image`). By default (`image`), returns MCP image content in memory without writing to disk; when `file` or `both` is requested, saves with a unique ID (defaulting to `FileManager.default.temporaryDirectory`) and returns its `GET /screenshots/<id>.<ext>` URL.
  - `wda_act` — Executes batched iOS UI actions via WebDriverAgent (`wda_url`, `actions`: `tap`, `swipe`, `type_text`, `wait`) with automatic session & logical `pt` window-size caching, per-step timing, and fail-fast execution. Coordinates use iOS logical `pt`; by default it returns a compact visible UI summary (`return_ui_summary: true`, `ui_summary_limit: 40`) without an image (`return_screenshot: false`, automatically capturing a screenshot if an action fails).
- **Per-Folder Access Control**: Configure **Read**, **Write**, or **Deny** rules per directory (most-specific path wins).
- **Token Authentication (Enabled by Default)**: Automatically generates a local auth token on first launch to protect the endpoint via URL query parameter or HTTP authentication header (can be toggled off in Settings).
- **Menu Bar UI & Live Localization**: Real-time request status, execution history log, instant pause/resume, Launch at Login, and live switching between **English** (default), **한국어**, and **日本語**.

## Architecture

```text
MCP Client (e.g., Gemini Desktop App)
   ├─ POST http://127.0.0.1:38080/mcp
   └─ GET  http://127.0.0.1:38080/screenshots/<id>.<ext>  (localhost-only, on-demand unique ID)
        ▼
GCMD.app (macOS Menu Bar App · User Login Session)
   ├─ Menu Bar Popover & Settings (Port, Token Auth, Folder Rules, Language, Login Item)
   └─ MCP Tools: check_status / run_project / run_command / manage_app / wda_screenshot / wda_act
```

## MCP Client Configuration

Register the local server endpoint in your MCP client:

- **Default (Token Auth Enabled)**: Copy the full endpoint URL (including the generated token) directly from **Settings → General & Server**.
- **If Token Auth is disabled**: `http://127.0.0.1:38080/mcp`
- **WDA Screenshot Example (Gemini App)**: `@GCMD Capture the iPhone screen from http://<wda-host>:8100 using wda_screenshot with output_mode both.`
- **WDA Act Example (Gemini App)**: `@GCMD Open Settings and scroll down on http://<wda-host>:8100 using wda_act with return_screenshot true.`

![Gemini MCP Setup Guide](Resources/guide.webp)

## Requirements

- macOS 15.0 or later
- Xcode 16 or later (Swift 6)
- Optional: `xcodegen` (only needed when editing `project.yml`), `xcbeautify` (formatted CLI build logs)

## Build & Deploy

- **Xcode**: `open GCMD.xcodeproj` → `⌘R`
- **CLI (`./run.sh`)**:
  - `./run.sh` — Build and launch in Debug mode (default)
  - `./run.sh --release` — Build and launch in Release mode
  - `./run.sh --install` — Build Release, install to `/Applications/GCMD.app`, and launch
  - `./run.sh --clean --install` — Clean DerivedData, build Release, install, and launch
  - `./run.sh --no-bump` — Skip automatic build number increment
  - `./run.sh --no-launch` — Build/install without launching the app

> If you modify `project.yml`, run `xcodegen generate` to regenerate `GCMD.xcodeproj`.
