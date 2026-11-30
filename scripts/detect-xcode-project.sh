#!/usr/bin/env bash
# 通用 iOS 工程探测：找 .xcworkspace / .xcodeproj，挑一个真能产出 .app 的 scheme。
# 用法:
#   detect-xcode-project.sh <搜索根目录>
# 输出（KEY=VALUE）:
#   XC_CONTAINER / XC_CONTAINER_FLAG / XC_SCHEME / XC_BUNDLE_ID
set -uo pipefail

ROOT="${1:-.}"
cd "$ROOT" || { echo "ERR: cannot cd $ROOT" >&2; exit 1; }
log() { echo "[detect] $*" >&2; }

# ---------- 1. 找容器 ----------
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
  log "显式容器: $CONTAINER"
elif [ -n "$WS" ]; then
  CONTAINER="$WS"; FLAG="-workspace"; log "自动 workspace: $WS"
elif [ -n "$PROJ" ]; then
  CONTAINER="$PROJ"; FLAG="-project"; log "自动 project: $PROJ"
else
  echo "ERR: 没找到 .xcworkspace 也没有 .xcodeproj（深度 4）" >&2
  exit 2
fi
CONTAINER="${CONTAINER#./}"

# ---------- 2. 列 scheme ----------
LIST_JSON="$(xcodebuild -list "$FLAG" "$CONTAINER" -json 2>/dev/null)"
if [ -n "$LIST_JSON" ] && printf '%s' "$LIST_JSON" | grep -q '"schemes"'; then
  SCHEMES="$(printf '%s' "$LIST_JSON" | python3 -c '
import json,sys
d=json.load(sys.stdin)
for k in ("workspace","project"):
    if k in d:
        for s in d[k].get("schemes",[]): print(s)
')"
else
  log "回退文本解析"
  LIST_TXT="$(xcodebuild -list "$FLAG" "$CONTAINER" 2>&1)"
  echo "$LIST_TXT" >&2
  SCHEMES="$(echo "$LIST_TXT" | awk '/Schemes:/{f=1;next} f&&NF{print $1}')"
fi
[ -z "${SCHEMES:-}" ] && { echo "ERR: 没有解析到 scheme" >&2; exit 3; }
log "候选 scheme: $(echo $SCHEMES | tr '\n' ' ')"

# ---------- 3. 验证 scheme 能产出 application ----------
is_app_scheme() {
  local s="$1"
  local out
  out="$(xcodebuild -showBuildSettings "$FLAG" "$CONTAINER" -scheme "$s" -configuration "${XC_CONFIG:-Release}" 2>/dev/null \
        | awk -F' = ' '/^ *PRODUCT_TYPE /{print $2; exit}')"
  [ "$out" = "com.apple.product-type.application" ]
}

if [ -n "${XC_SCHEME_IN:-}" ]; then
  SCHEME="$XC_SCHEME_IN"; log "显式 scheme: $SCHEME"
else
  # 先按名字排除明显不是 app 的，再逐个验证 PRODUCT_TYPE
  CAND="$(echo "$SCHEMES" | grep -viE 'test|uitest|extension|widget|share|framework|static|prv|lib$')"
  [ -z "$CAND" ] && CAND="$SCHEMES"
  SCHEME=""
  N=0
  for s in $CAND; do
    N=$((N+1)); [ "$N" -gt 8 ] && break
    if is_app_scheme "$s"; then SCHEME="$s"; log "验证通过（application）: $s"; break; fi
    log "跳过非 app scheme: $s"
  done
  # 兜底：全部候选都不行时，扩到全集再试
  if [ -z "$SCHEME" ]; then
    for s in $SCHEMES; do
      if is_app_scheme "$s"; then SCHEME="$s"; log "兜底命中: $s"; break; fi
    done
  fi
  [ -z "$SCHEME" ] && SCHEME="$(echo "$CAND" | head -1)" && log "无 application target，退回名字启发式: $SCHEME"
fi

# ---------- 4. bundle id ----------
BUNDLE_ID=""
BS="$(xcodebuild -showBuildSettings "$FLAG" "$CONTAINER" -scheme "$SCHEME" -configuration "${XC_CONFIG:-Release}" 2>/dev/null)"
[ -n "$BS" ] && BUNDLE_ID="$(echo "$BS" | awk -F' = ' '/ PRODUCT_BUNDLE_IDENTIFIER /{print $2; exit}' | tr -d ' ')"
log "bundle id: ${BUNDLE_ID:-<未知>}"

{ echo "XC_CONTAINER=$CONTAINER"; echo "XC_CONTAINER_FLAG=$FLAG"; echo "XC_SCHEME=$SCHEME"; echo "XC_BUNDLE_ID=$BUNDLE_ID"; } | tee /dev/stderr
