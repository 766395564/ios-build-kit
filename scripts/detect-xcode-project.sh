#!/usr/bin/env bash
# 通用 iOS 工程探测。
# 关键点：
#   1. 排除子模块/vendor/deps 里的 .xcodeproj（iSH 这类依赖会自带完整工程，误选就编错东西）
#   2. 候选按路径深度排序，浅的优先（主工程通常在仓库上层）
#   3. scheme 必须真的能产出 .app（PRODUCT_TYPE=application）才算数
set -uo pipefail

ROOT="${1:-.}"
cd "${ROOT}" || { echo "ERR: cannot cd ${ROOT}" >&2; exit 1; }
log() { echo "[detect] $*" >&2; }

EXCLUDES=(-not -path '*/Pods/*' -not -path '*/Carthage/*' -not -path '*/.build/*'
          -not -path '*/build/*' -not -path '*/deps/*' -not -path '*/vendor/*'
          -not -path '*/node_modules/*' -not -path '*/.git/*' -not -path '*/submodules/*')

collect() {
  local pat="$1"
  find . -maxdepth 5 -name "${pat}" -type d "${EXCLUDES[@]}" 2>/dev/null \
    | sed 's|^\./||' \
    | awk '{ print length($0) "\t" $0 }' | sort -n | cut -f2
}

list_schemes() {
  local flag="$1" cont="$2"
  local j
  j="$(xcodebuild -list "${flag}" "${cont}" -json 2>/dev/null)"
  if [ -n "${j}" ] && printf '%s' "${j}" | grep -q '"schemes"'; then
    printf '%s' "${j}" | python3 -c '
import json,sys
d=json.load(sys.stdin)
for k in ("workspace","project"):
    if k in d:
        for s in d[k].get("schemes",[]): print(s)
'
  else
    xcodebuild -list "${flag}" "${cont}" 2>/dev/null \
      | awk '/Schemes:/{f=1;next} f&&NF{print $1}'
  fi
}

is_app_scheme() {
  local flag="$1" cont="$2" s="$3"
  local pt
  pt="$(xcodebuild -showBuildSettings "${flag}" "${cont}" -scheme "${s}" -configuration "${XC_CONFIG:-Release}" 2>/dev/null \
        | awk -F' = ' '/^ *PRODUCT_TYPE /{print $2; exit}')"
  [ "${pt}" = "com.apple.product-type.application" ]
}

# ---------- 显式指定 ----------
if [ -n "${XC_CONTAINER_IN:-}" ]; then
  CONTAINER="${XC_CONTAINER_IN#./}"
  case "${CONTAINER}" in
    *.xcworkspace) FLAG="-workspace" ;;
    *.xcodeproj)   FLAG="-project" ;;
    *) echo "ERR: 无法识别的容器 ${CONTAINER}" >&2; exit 2 ;;
  esac
  SCHEMES="$(list_schemes "${FLAG}" "${CONTAINER}")"
  if [ -n "${XC_SCHEME_IN:-}" ]; then SCHEME="${XC_SCHEME_IN}"; else
    SCHEME="$(echo "${SCHEMES}" | head -1)"
    for s in ${SCHEMES}; do is_app_scheme "${FLAG}" "${CONTAINER}" "${s}" && { SCHEME="${s}"; break; }; done
  fi
  log "显式容器 ${CONTAINER} / scheme ${SCHEME}"
else
  # 候选：workspace 优先于 project；同等则浅路径优先
  CANDS=()
  while IFS= read -r w; do [ -n "${w}" ] && CANDS+=("-workspace|${w}"); done < <(collect '*.xcworkspace')
  while IFS= read -r p; do [ -n "${p}" ] && CANDS+=("-project|${p}"); done < <(collect '*.xcodeproj')

  if [ ${#CANDS[@]} -eq 0 ]; then
    echo "ERR: 没找到 .xcworkspace 也没找到 .xcodeproj" >&2
    exit 3
  fi

  CONTAINER=""; FLAG=""; SCHEME=""

  # 快速路径：.xcodeproj/.xcworkspace 名字与某个 scheme 同名（大小写无关）→ 直接采用
  # 绝大多数主工程都是这样命名的（Minis.xcodeproj → Minis），能省掉逐个跑 build settings
  if [ -z "${XC_SCHEME_IN:-}" ]; then
    for c in "${CANDS[@]}"; do
      f="${c%%|*}"; p="${c#*|}"
      base="$(basename "${p}")"; base="${base%.xcworkspace}"; base="${base%.xcodeproj}"
      sch="$(list_schemes "${f}" "${p}")"
      [ -z "${sch}" ] && continue
      for s in ${sch}; do
        if [ "$(echo "${s}" | tr 'A-Z' 'a-z')" = "$(echo "${base}" | tr 'A-Z' 'a-z')" ]; then
          CONTAINER="${p}"; FLAG="${f}"; SCHEME="${s}"
          log "同名快速路径命中: ${p} / ${s}"
          break 2
        fi
      done
    done
  fi

  # 慢路径：逐个验证 PRODUCT_TYPE
  if [ -z "${SCHEME}" ]; then
    for c in "${CANDS[@]}"; do
      f="${c%%|*}"; p="${c#*|}"
      [ -n "${XC_SCHEME_IN:-}" ] && continue
      sch="$(list_schemes "${f}" "${p}")"
      [ -z "${sch}" ] && continue
      log "检查容器 ${p}（scheme: $(echo ${sch} | tr '\n' ' ')）"
      for s in ${sch}; do
        if is_app_scheme "${f}" "${p}" "${s}"; then
          CONTAINER="${p}"; FLAG="${f}"; SCHEME="${s}"
          log "命中: ${p} / ${s}"
          break 2
        fi
      done
    done
  fi

  # 兜底：没有任何 application scheme，退第一个容器的第一个 scheme
  if [ -z "${SCHEME}" ]; then
    first="${CANDS[0]}"; FLAG="${first%%|*}"; CONTAINER="${first#*|}"
    SCHEME="$(list_schemes "${FLAG}" "${CONTAINER}" | head -1)"
    log "无 application target，兜底: ${CONTAINER} / ${SCHEME}"
  fi
fi

[ -z "${CONTAINER}" ] && { echo "ERR: 未能确定工程" >&2; exit 4; }

BUNDLE_ID=""
BS="$(xcodebuild -showBuildSettings "${FLAG}" "${CONTAINER}" -scheme "${SCHEME}" -configuration "${XC_CONFIG:-Release}" 2>/dev/null)"
[ -n "${BS}" ] && BUNDLE_ID="$(echo "${BS}" | awk -F' = ' '/ PRODUCT_BUNDLE_IDENTIFIER /{print $2; exit}' | tr -d ' ')"
log "bundle id: ${BUNDLE_ID:-<未知>}"

{ echo "XC_CONTAINER=${CONTAINER}"; echo "XC_CONTAINER_FLAG=${FLAG}"; echo "XC_SCHEME=${SCHEME}"; echo "XC_BUNDLE_ID=${BUNDLE_ID}"; } | tee /dev/stderr
