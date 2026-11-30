#!/usr/bin/env bash
# 通用 iOS 工程探测：找 .xcworkspace / .xcodeproj，列 scheme，挑可用的那个。
# 用法:
#   detect-xcode-project.sh <搜索根目录>
# 输出（KEY=VALUE，供 GitHub Actions 写 GITHUB_OUTPUT / GITHUB_ENV）:
#   XC_CONTAINER=path/to/Foo.xcworkspace|-project path/to/Foo.xcodeproj
#   XC_CONTAINER_FLAG=-workspace|-project
#   XC_SCHEME=Foo
#   XC_BUNDLE_ID=com.example.foo (可能为空)
set -uo pipefail

ROOT="${1:-.}"
cd "$ROOT" || { echo "ERR: cannot cd $ROOT" >&2; exit 1; }

log() { echo "[detect] $*" >&2; }

# ---------- 1. 找容器 ----------
# 优先 workspace（CocoaPods / 多工程），但排除 Pods、Carthage、build 目录
WS="$(find . -maxdepth 4 -name '*.xcworkspace' \
        -not -path '*/Pods/*' -not -path '*/Carthage/*' \
        -not -path '*/.build/*' -not -path '*/build/*' 2>/dev/null | sort | head -1)"

PROJ="$(find . -maxdepth 4 -name '*.xcodeproj' \
        -not -path '*/Pods/*' -not -path '*/Carthage/*' \
        -not -path '*/.build/*' -not -path '*/build/*' 2>/dev/null | sort | head -1)"

CONTAINER=""; FLAG=""
if [ -n "${XC_CONTAINER_IN:-}" ]; then
  CONTAINER="$XC_CONTAINER_IN"
  case "$CONTAINER" in
    *.xcworkspace) FLAG="-workspace" ;;
    *.xcodeproj)   FLAG="-project" ;;
  esac
  log "使用显式指定容器: $CONTAINER"
elif [ -n "$WS" ]; then
  CONTAINER="$WS"; FLAG="-workspace"
  log "自动选中 workspace: $WS"
elif [ -n "$PROJ" ]; then
  CONTAINER="$PROJ"; FLAG="-project"
  log "自动选中 project: $PROJ"
else
  echo "ERR: 没找到 .xcworkspace 也没有 .xcodeproj（搜索深度 4）" >&2
  exit 2
fi

# 去掉 ./ 前缀
CONTAINER="${CONTAINER#./}"

# ---------- 2. 列 scheme ----------
LIST_JSON="$(xcodebuild -list "$FLAG" "$CONTAINER" -json 2>/dev/null)"
if [ -z "$LIST_JSON" ]; then
  log "xcodebuild -list 失败，回退纯文本解析"
  LIST_TXT="$(xcodebuild -list "$FLAG" "$CONTAINER" 2>&1)"
  echo "$LIST_TXT" >&2
  SCHEMES="$(echo "$LIST_TXT" | awk '/Schemes:/{f=1;next} f&&NF{print $1}')"
else
  SCHEMES="$(printf '%s' "$LIST_JSON" | python3 -c '
import json,sys
try: d=json.load(sys.stdin)
except Exception: sys.exit(0)
for k in ("workspace","project"):
    if k in d:
        for s in d[k].get("schemes",[]): print(s)
')"
fi

if [ -z "${SCHEMES:-}" ]; then
  echo "ERR: 没有解析到任何 scheme" >&2
  exit 3
fi
log "可用 scheme: $(echo $SCHEMES | tr '\n' ' ')"

# ---------- 3. 选 scheme ----------
if [ -n "${XC_SCHEME_IN:-}" ]; then
  SCHEME="$XC_SCHEME_IN"
  log "使用显式指定 scheme: $SCHEME"
else
  # 排除明显是测试/扩展的，优先名字短的主 scheme
  SCHEME="$(echo "$SCHEMES" | grep -viE 'test|uitest|extension|widget|share|framework|static' | head -1)"
  [ -z "$SCHEME" ] && SCHEME="$(echo "$SCHEMES" | head -1)"
  log "自动选中 scheme: $SCHEME"
fi

# ---------- 4. 尽力取 bundle id ----------
BUNDLE_ID=""
BUILD_SETTINGS="$(xcodebuild -showBuildSettings "$FLAG" "$CONTAINER" -scheme "$SCHEME" -configuration "${XC_CONFIG:-Release}" 2>/dev/null | head -400)"
if [ -n "$BUILD_SETTINGS" ]; then
  BUNDLE_ID="$(echo "$BUILD_SETTINGS" | awk -F' = ' '/ PRODUCT_BUNDLE_IDENTIFIER /{print $2; exit}' | tr -d ' ')"
  log "bundle id: ${BUNDLE_ID:-<未知>}"
fi

# ---------- 5. 输出 ----------
{
  echo "XC_CONTAINER=$CONTAINER"
  echo "XC_CONTAINER_FLAG=$FLAG"
  echo "XC_SCHEME=$SCHEME"
  echo "XC_BUNDLE_ID=$BUNDLE_ID"
} | tee /dev/stderr
