#!/usr/bin/env bash
# 把 xcodebuild 产物组装成可装 IPA（adhoc 签名，TrollStore 可直接安装）。
# 用法:
#   assemble-ipa.sh <BuildProductsDir> <OutIpaPath> [--strip-plugins] [--no-sign]
set -uo pipefail

PRODUCTS="${1:?需要 Build/Products 目录}"
OUT="${2:?需要输出 ipa 路径}"
shift 2
STRIP_PLUGINS=0
SIGN=1
for a in "$@"; do
  case "${a}" in
    --strip-plugins) STRIP_PLUGINS=1 ;;
    --no-sign) SIGN=0 ;;
  esac
done

log() { echo "[ipa] $*"; }

# 递归找（xcodebuild -derivedDataPath build 时产物在 build/Build/Products/<Config>-<sdk>/ 下）
APP="$(find "${PRODUCTS}" -maxdepth 3 -name '*.app' -type d -not -path '*/.app/*' 2>/dev/null | head -1)"
if [ -z "${APP}" ]; then
  echo "ERR: ${PRODUCTS} 下没有 .app" >&2
  find "${PRODUCTS}" -maxdepth 3 -type d 2>/dev/null | head -20 >&2
  exit 1
fi
log "app: ${APP}"

APP_NAME="$(basename "${APP}")"
WORK="$(mktemp -d)"
mkdir -p "${WORK}/Payload"
cp -R "${APP}" "${WORK}/Payload/"

if [ "${STRIP_PLUGINS}" = "1" ]; then
  log "移除 PlugIns（只保留主 app）"
  rm -rf "${WORK}/Payload/${APP_NAME}/PlugIns" "${WORK}/Payload/${APP_NAME}/Watch" 2>/dev/null
fi

if [ "${SIGN}" = "1" ]; then
  log "adhoc 签名（由内向外）"
  # 1) 扩展
  find "${WORK}/Payload" -name '*.appex' -type d -print0 2>/dev/null | while IFS= read -r -d '' ext; do
    codesign -f -s - --timestamp=none "${ext}" 2>&1 | sed 's/^/  ext: /' || true
  done
  # 2) 内嵌 framework / dylib
  find "${WORK}/Payload" -name '*.framework' -type d -print0 2>/dev/null | while IFS= read -r -d '' fw; do
    codesign -f -s - --timestamp=none "${fw}" 2>&1 | sed 's/^/  fw: /' || true
  done
  find "${WORK}/Payload" \( -name '*.dylib' -o -name '*.so' \) -type f -print0 2>/dev/null | while IFS= read -r -d '' dy; do
    codesign -f -s - --timestamp=none "${dy}" 2>&1 | sed 's/^/  dylib: /' || true
  done
  # 3) 主 app
  codesign -f -s - --timestamp=none "${WORK}/Payload/${APP_NAME}" 2>&1 | sed 's/^/  app: /' || true
  log "签名完成"
fi

# 检查关键字段，缺了 TrollStore 会拒装
PL="${WORK}/Payload/${APP_NAME}/Info.plist"
for k in CFBundleExecutable CFBundleIdentifier CFBundleVersion; do
  v="$(/usr/libexec/PlistBuddy -c "Print :${k}" "${PL}" 2>/dev/null || true)"
  log "${k} = ${v:-<缺失>}"
done

mkdir -p "$(dirname "${OUT}")"
rm -f "${OUT}"
python3 - "${WORK}" "${OUT}" <<'PY'
import zipfile, os, sys
root, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    for r, d, f in os.walk(root):
        for n in f:
            p = os.path.join(r, n)
            z.write(p, os.path.relpath(p, root))
print("[ipa] size:", os.path.getsize(out), "bytes")
PY
ls -lh "${OUT}"
rm -rf "${WORK}"
