#!/usr/bin/env bash
# 从 GitHub Release 拉预编译的原生依赖快照。
#
# 用法:
#   fetch-deps.sh <owner/repo> <tag> <目标目录> [资产名]
#
# 例:
#   fetch-deps.sh 766395564/ios-build-kit openminis-deps-v1 .
#
# 作用: 下载 deps-<资产名>.tar.zst（或 .tar.gz），解压到目标目录。
#   解压后应该出现 deps/libs deps/frameworks deps/include deps/resources。
#
# token: 读 GITHUB_TOKEN 环境变量（私有 repo 需要；公开 repo 可以留空）
set -uo pipefail

REPO_SPEC="${1:?需要 owner/repo}"
TAG="${2:?需要 release tag}"
DEST="${3:?需要目标目录}"
NAME="${4:-deps}"

log() { echo "[fetch-deps] $*"; }

API="https://api.github.com/repos/${REPO_SPEC}/releases/tags/${TAG}"
AUTH=()
[ -n "${GITHUB_TOKEN:-}" ] && AUTH=(-H "Authorization: token ${GITHUB_TOKEN}")
UA=(-H "User-Agent: dsh-go" -H "Accept: application/vnd.github+json")

log "查询 ${REPO_SPEC}@${TAG}"
JSON="$(curl -sfL "${UA[@]}" "${AUTH[@]}" "${API}")" || { echo "ERR: release 不存在"; exit 1; }

URL="$(printf '%s' "${JSON}" | python3 -c '
import json,sys
d=json.load(sys.stdin)
want=sys.argv[1] if len(sys.argv)>1 else "deps"
cands=[a for a in d.get("assets",[]) if a["name"].startswith(want)]
cands.sort(key=lambda a: 0 if "zst" in a["name"] else 1)
print(cands[0]["browser_download_url"] if cands else "")
' "${NAME}")"

[ -z "${URL}" ] && { echo "ERR: 找不到资产 ${NAME}*"; exit 2; }
log "下载 ${URL}"

mkdir -p "${DEST}"
TMP="$(mktemp -d)"
BASE="$(basename "${URL}")"
curl -sfL "${AUTH[@]}" -o "${TMP}/${BASE}" "${URL}" || { echo "ERR: 下载失败"; exit 3; }
log "下载完成: $(du -h "${TMP}/${BASE}" | cut -f1)"

case "${BASE}" in
  *.tar.zst)
    if command -v zstd >/dev/null; then
      zstd -dc "${TMP}/${BASE}" | tar -xf - -C "${DEST}"
    else
      echo "ERR: 缺 zstd（brew install zstd）"; exit 4
    fi ;;
  *.tar.gz|*.tgz) tar -xzf "${TMP}/${BASE}" -C "${DEST}" ;;
  *.zip)          unzip -q "${TMP}/${BASE}" -d "${DEST}" ;;
  *) echo "ERR: 不认识的格式 ${BASE}"; exit 5 ;;
esac

rm -rf "${TMP}"
log "解压到 ${DEST} 完成"
ls -d "${DEST}"/deps/* 2>/dev/null | head -20 || true
