#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_FILE="$PROJECT_DIR/GCMD.xcodeproj"
SCHEME="GCMD"
APP_NAME="GCMD.app"
DERIVED_DATA_DIR="/tmp/GCMD-DerivedData"
INSTALL_PATH="/Applications/$APP_NAME"
BUILD_NUMBER_FILE="$PROJECT_DIR/.build-number"

CONFIG="Debug"
DO_INSTALL=false
DO_CLEAN=false
DO_LAUNCH=true
NO_BUMP=false

usage() {
    cat <<'EOF'
사용법: ./run.sh [옵션]

옵션:
  --debug        Debug 구성으로 빌드 후 실행 (기본값)
  --release      Release 구성으로 빌드 후 실행
  --install      Release 빌드 후 /Applications/GCMD.app 으로 배포 및 실행
  --clean        이전 DerivedData(/tmp/GCMD-DerivedData) 삭제 후 클린 빌드
  --no-bump      이번 빌드에서 빌드 번호 자동 증가 생략
  --no-launch    빌드/배포 후 앱 자동 실행 생략
  -h, --help     도움말 출력
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug)
            CONFIG="Debug"
            shift
            ;;
        --release)
            CONFIG="Release"
            shift
            ;;
        --install)
            CONFIG="Release"
            DO_INSTALL=true
            shift
            ;;
        --clean)
            DO_CLEAN=true
            shift
            ;;
        --no-bump)
            NO_BUMP=true
            shift
            ;;
        --no-launch)
            DO_LAUNCH=false
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "알 수 없는 옵션입니다: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

# project.yml이 수정되었고 xcodegen이 있으면 프로젝트 파일 자동 갱신
if [[ -f "$PROJECT_DIR/project.yml" ]] && command -v xcodegen >/dev/null 2>&1; then
    if [[ ! -f "$PROJECT_FILE/project.pbxproj" || "$PROJECT_DIR/project.yml" -nt "$PROJECT_FILE/project.pbxproj" ]]; then
        echo "[1/4] xcodegen으로 Xcode 프로젝트 갱신..."
        (cd "$PROJECT_DIR" && xcodegen generate)
    fi
fi

if [[ "$DO_CLEAN" == true ]]; then
    echo "[클린] 기존 빌드 캐시 삭제: $DERIVED_DATA_DIR"
    rm -rf "$DERIVED_DATA_DIR"
fi

# Git 추적 파일(Resources/Info.plist)을 더럽히지 않도록 로컬 .build-number와
# CURRENT_PROJECT_VERSION 빌드 설정으로만 빌드 번호를 주입한다.
SAVED_BUILD=0
if [[ -f "$BUILD_NUMBER_FILE" ]]; then
    RAW_SAVED=$(tr -d '[:space:]' < "$BUILD_NUMBER_FILE" 2>/dev/null || echo "0")
    if [[ "$RAW_SAVED" =~ ^[0-9]+$ ]]; then
        SAVED_BUILD="$RAW_SAVED"
    fi
fi

INSTALLED_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$INSTALL_PATH/Contents/Info.plist" 2>/dev/null || echo "0")
if [[ ! "$INSTALLED_BUILD" =~ ^[0-9]+$ ]]; then
    INSTALLED_BUILD=0
fi

GIT_COUNT=$(git -C "$PROJECT_DIR" rev-list --count HEAD 2>/dev/null || echo "0")
if [[ ! "$GIT_COUNT" =~ ^[0-9]+$ ]]; then
    GIT_COUNT=0
fi

CURRENT_BUILD="$SAVED_BUILD"
if (( INSTALLED_BUILD > CURRENT_BUILD )); then
    CURRENT_BUILD="$INSTALLED_BUILD"
fi
if (( GIT_COUNT > CURRENT_BUILD )); then
    CURRENT_BUILD="$GIT_COUNT"
fi

if [[ "$NO_BUMP" == false ]]; then
    BUILD_NUMBER=$((CURRENT_BUILD + 1))
    printf '%s\n' "$BUILD_NUMBER" > "$BUILD_NUMBER_FILE"
    echo "[빌드 번호] $CURRENT_BUILD -> $BUILD_NUMBER"
else
    BUILD_NUMBER=$((CURRENT_BUILD > 0 ? CURRENT_BUILD : 1))
    echo "[빌드 번호] $BUILD_NUMBER 유지 (--no-bump)"
fi

echo "[빌드] $SCHEME ($CONFIG) 빌드 중..."
if command -v xcbeautify >/dev/null 2>&1; then
    xcodebuild \
        -project "$PROJECT_FILE" \
        -scheme "$SCHEME" \
        -configuration "$CONFIG" \
        -derivedDataPath "$DERIVED_DATA_DIR" \
        CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        build | xcbeautify
else
    xcodebuild \
        -project "$PROJECT_FILE" \
        -scheme "$SCHEME" \
        -configuration "$CONFIG" \
        -derivedDataPath "$DERIVED_DATA_DIR" \
        CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        build
fi

BUILT_APP="$DERIVED_DATA_DIR/Build/Products/$CONFIG/$APP_NAME"
if [[ ! -d "$BUILT_APP" ]]; then
    echo "오류: 빌드 산출물을 찾을 수 없습니다: $BUILT_APP" >&2
    exit 1
fi

APP_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$BUILT_APP/Contents/Info.plist" 2>/dev/null || echo "?")
APP_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$BUILT_APP/Contents/Info.plist" 2>/dev/null || echo "?")

stop_running_app() {
    if pgrep -x "GCMD" >/dev/null 2>&1; then
        echo "[종료] 실행 중인 GCMD 종료 중..."
        pkill -x "GCMD" || true
        for _ in {1..20}; do
            if ! pgrep -x "GCMD" >/dev/null 2>&1; then
                break
            fi
            sleep 0.1
        done
    fi
}

TARGET_APP="$BUILT_APP"

if [[ "$DO_INSTALL" == true ]]; then
    stop_running_app
    echo "[배포] $INSTALL_PATH 으로 설치 중..."
    rm -rf "$INSTALL_PATH"
    ditto "$BUILT_APP" "$INSTALL_PATH"
    xattr -dr com.apple.quarantine "$INSTALL_PATH" 2>/dev/null || true
    TARGET_APP="$INSTALL_PATH"
    echo "[완료] 배포 완료: $INSTALL_PATH (v$APP_VERSION ($APP_BUILD))"
else
    echo "[완료] 빌드 완료: $BUILT_APP (v$APP_VERSION ($APP_BUILD))"
fi

if [[ "$DO_LAUNCH" == true ]]; then
    stop_running_app
    echo "[실행] $TARGET_APP 실행 중..."
    open "$TARGET_APP"
fi
