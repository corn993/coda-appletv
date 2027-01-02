#!/bin/bash
# Coda Native tvOS 本地构建脚本（在 macOS 虚拟机里运行，不依赖 GitHub Actions）。
#
# 用法：
#   ./scripts/local_tvos_build.sh              # 只编译未签名 IPA -> output/CodaNativeTV-vX.Y.Z.ipa
#   ./scripts/local_tvos_build.sh --sim        # 编译 IPA + tvOS 模拟器版并截图到 preview/
#   ./scripts/local_tvos_build.sh --sim-only   # 只编译模拟器版并截图（不打包 IPA）
#
# 前置条件（只需做一次）：
#   1. 安装 Xcode（26.x，带 tvOS 26 SDK）并启动过一次，同意许可协议：
#        sudo xcode-select -s /Applications/Xcode.app
#        sudo xcodebuild -license accept
#   2. 安装 tvOS 模拟器运行时（仅 --sim 需要）：
#        xcodebuild -downloadPlatform tvOS
#   3. 安装 xcodegen（脚本会在有 Homebrew 时自动装）：
#        brew install xcodegen

set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP_ID="com.cloudmusictv.app"

BUILD_IPA=1
RUN_SIM=0
for arg in "$@"; do
  case "$arg" in
    --sim) RUN_SIM=1 ;;
    --sim-only) BUILD_IPA=0; RUN_SIM=1 ;;
    -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
    *) echo "未知参数：$arg"; exit 2 ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ]; then
  echo "只能在 macOS 里运行。"; exit 1
fi

echo "== 环境检查 =="
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "未找到 xcodebuild：请先安装 Xcode 并执行 sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi
xcodebuild -version
SDK_TVOS=$(xcodebuild -showsdks 2>/dev/null | grep -oE 'appletvos[0-9.]+' | head -n 1 || true)
echo "tvOS SDK: ${SDK_TVOS:-未检测到（请确认 Xcode 完整安装并启动过一次）}"
if [ -z "$SDK_TVOS" ]; then
  echo "Xcode 里没有 tvOS SDK，请检查 Xcode 安装是否完整（首次启动需允许下载附加组件）。"
  exit 1
fi

if [ "$(uname -m)" = "arm64" ] && [ "$(sysctl -n machdep.cpu.brand_string 2>/dev/null | grep -c Apple || true)" = "0" ]; then
  echo "提示：当前系统是 arm64 架构。"
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "未找到 xcodegen，尝试通过 Homebrew 安装…"
  if command -v brew >/dev/null 2>&1; then
    brew install xcodegen || true
  fi
fi
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "仍未找到 xcodegen。手动安装："
  echo "  curl -fsSL https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip -o /tmp/xcodegen.zip"
  echo "  unzip -q /tmp/xcodegen.zip -d /tmp/xcodegen"
  echo "  sudo cp \"\$(find /tmp/xcodegen -type f -name xcodegen | head -n 1)\" /usr/local/bin/xcodegen"
  echo "  sudo chmod +x /usr/local/bin/xcodegen"
  exit 1
fi
xcodegen --version

echo "== 生成 Xcode 工程 =="
xcodegen generate --spec project.yml

# 首次编译需要联网拉取 SPM 依赖（Sparkle）；之后会走本地缓存。
echo "== 解析 Swift Package 依赖 =="
xcodebuild -project CodaNativeTV.xcodeproj -scheme CodaNativeTV -resolvePackageDependencies

# ---------------------------------------------------------------- 设备版 IPA
if [ "$BUILD_IPA" = "1" ]; then
  echo "== 编译 tvOS 设备版（Release，未签名）=="
  set -o pipefail
  xcodebuild \
    -project CodaNativeTV.xcodeproj \
    -scheme CodaNativeTV \
    -configuration Release \
    -sdk appletvos \
    -destination 'generic/platform=tvOS' \
    -derivedDataPath build \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    build 2>&1 | tee build.log | tail -n 8

  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" \
    build/Build/Products/Release-appletvos/CodaNativeTV.app/Info.plist)
  BUILD_NO=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" \
    build/Build/Products/Release-appletvos/CodaNativeTV.app/Info.plist)
  IPA="output/CodaNativeTV-v${VERSION}.ipa"
  rm -rf output/Payload "$IPA"
  mkdir -p output/Payload
  cp -R build/Build/Products/Release-appletvos/CodaNativeTV.app output/Payload/
  (cd output && zip -qry "../${IPA}" Payload && rm -rf Payload)
  echo "完成：$ROOT/$IPA（版本 ${VERSION} (${BUILD_NO})，未签名，完整日志 build.log）"
fi

# ---------------------------------------------------------------- 模拟器截图
if [ "$RUN_SIM" = "1" ]; then
  echo "== 编译 tvOS 模拟器版 =="
  set -o pipefail
  xcodebuild \
    -project CodaNativeTV.xcodeproj \
    -scheme CodaNativeTV \
    -configuration Release \
    -sdk appletvsimulator \
    -destination 'generic/platform=tvOS Simulator' \
    -derivedDataPath simbuild \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    build 2>&1 | tee simbuild.log | tail -n 8

  RUNTIME=$(xcrun simctl list runtimes | grep -oE 'com\.apple\.CoreSimulator\.SimRuntime\.tvOS-[0-9-]+' | sort -V | tail -n 1 || true)
  if [ -z "$RUNTIME" ]; then
    echo "没有可用的 tvOS 模拟器运行时，请先执行：xcodebuild -downloadPlatform tvOS"
    exit 1
  fi
  echo "使用运行时：$RUNTIME"

  UDID=$(xcrun simctl create "LocalPreviewATV" "Apple TV" "$RUNTIME")
  echo "模拟器 UDID：$UDID"
  trap 'xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true; xcrun simctl delete "$UDID" >/dev/null 2>&1 || true' EXIT
  xcrun simctl boot "$UDID" || true
  xcrun simctl bootstatus "$UDID" -b

  APP="simbuild/Build/Products/Release-appletvsimulator/CodaNativeTV.app"
  xcrun simctl install "$UDID" "$APP"
  mkdir -p preview
  # 先拍一张 Apple TV 主屏，验证应用图标（分层视差图标）已正确装入
  sleep 4
  xcrun simctl io "$UDID" screenshot "preview/appicon.png" || true

  shoot() {
    local name="$1" screen="$2" demo="$3" wait="$4" autoplay="${5:-}" fixture="${6:-}" focus="${7:-}" baidupreview="${8:-}"
    xcrun simctl terminate "$UDID" "$APP_ID" >/dev/null 2>&1 || true
    sleep 1
    SIMCTL_CHILD_CODA_TV_SCREEN="$screen" \
    SIMCTL_CHILD_CODA_TV_DEMO="$demo" \
    SIMCTL_CHILD_CODA_TV_MEDIA_TEST="$demo" \
    SIMCTL_CHILD_CODA_TV_AUTOPLAY="$autoplay" \
    SIMCTL_CHILD_CODA_TV_LYRIC_FIXTURE="$fixture" \
    SIMCTL_CHILD_CODA_TV_FOCUS="$focus" \
    SIMCTL_CHILD_CODA_TV_BAIDU_PREVIEW="$baidupreview" \
      xcrun simctl launch "$UDID" "$APP_ID" >/dev/null 2>&1 || true
    # 终止旧进程后 SpringBoard 回主屏可能比新进程启动慢，再激活一次确保在前台
    sleep 1.5
    xcrun simctl launch "$UDID" "$APP_ID" >/dev/null 2>&1 || true
    sleep "$wait"
    xcrun simctl io "$UDID" screenshot "preview/${name}.png" || true
    xcrun simctl spawn "$UDID" launchctl list | grep -i cloudmusic > "preview/${name}.running" || echo "NOT_RUNNING" > "preview/${name}.running"
  }

  # 与云端 sim-preview.yml 相同的场景
  shoot home "" "" 6
  shoot homesongs "" "1" 6
  shoot homeplay "" "1" 7 "1"
  shoot settings "settings" "" 4
  shoot source "source" "1" 4
  shoot lyrics "lyrics" "1" 14
  shoot about "about" "1" 4
  shoot playback "playback" "1" 5
  shoot coverflow "coverflow" "1" 9
  shoot baidu "baidu" "" 8
  shoot nowplaying "nowplaying" "1" 35
  shoot nowplayingbi "nowplaying" "1" 35 "" "1"
  shoot playbackfocus "playback" "1" 6 "" "" "back"
  shoot lyricsfocus "lyrics" "1" 15 "" "" "back"
  shoot baidufolders "baidu" "1" 9 "" "" "remove" "1"

  xcrun simctl spawn "$UDID" log show --last 4m --style compact \
    --predicate 'process == "CodaNativeTV" AND (eventMessage CONTAINS[c] "fatal" OR eventMessage CONTAINS[c] "exception" OR eventMessage CONTAINS[c] "crash")' \
    2>&1 | tail -n 200 > preview/app.log || true

  echo "截图完成：$ROOT/preview/（共 $(ls preview/*.png 2>/dev/null | wc -l | tr -d ' ') 张）"
fi
