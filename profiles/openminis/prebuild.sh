#!/usr/bin/env bash
# OpenMinis 原生依赖（严格照 BUILDING.md 顺序）
#
# 两个优化：
#   1. 已存在预编译 deps（fetch-deps.sh 放好的）→ 全跳过
#   2. 逐步断点续传：某一步的产物已在就跳过该步（失败重跑不用从头来）
set -eux

# 手册: Go 1.25+（rclone-mobile/go.mod 声明 go 1.25.5）
# runner 上 brew 装的是 1.27.x，与 go-json-experiment 的 encoding/json/v2 实验 API 不兼容
export GOTOOLCHAIN="${GOTOOLCHAIN:-go1.25.5}"
export CGO_ENABLED=1

have() { [ -e "$1" ]; }

# ---------- 快速全跳过 ----------
if have deps/frameworks/FFmpeg.framework && have deps/libs && have deps/resources/alpine-rootfs.zip; then
  echo "[openminis] 预编译依赖已就位，全部跳过"
  du -sh deps/frameworks deps/libs deps/resources
  exit 0
fi

echo "[openminis] 开始编译原生依赖"
go version

# 手册: Python 3 + Meson (pip3 install meson)
# brew 的 python 是 externally-managed，脚本 bin 不在默认 PATH
python3 -m pip install --break-system-packages --user meson 2>&1 | tail -3 || true
PYPATH="$(python3 -c 'import sys;print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
export PATH="$HOME/Library/Python/$PYPATH/bin:$PATH"
command -v meson || python3 -m mesonbuild.mesonmain --version
meson --version || true

# 手册: 构建期定制项不填也能编
[ -f src/ios/Configs/ProviderCustomization.xcconfig ] || \
  cp src/ios/Configs/ProviderCustomization.xcconfig.example \
     src/ios/Configs/ProviderCustomization.xcconfig

# ---------- 逐步续传（手册顺序：LAME -> FFmpeg -> iSH -> rootfs -> rclone）----------
step() {
  local name="$1" marker="$2"; shift 2
  if have "$marker"; then
    echo "[openminis] 跳过 $name（产物已存在: $marker）"
    return 0
  fi
  echo "[openminis] >>> $name"
  "$@"
}

step "LAME"    deps/lame-build/lib/libmp3lame.a       ./deps/build_lame.sh
step "FFmpeg"  deps/frameworks/FFmpeg.framework        ./deps/build_ffmpeg.sh
step "iSH"     deps/libs/libish.a                      ./deps/build_ish.sh
step "rootfs"  deps/resources/alpine-rootfs.zip        ./deps/prepare_alpine_rootfs.sh
step "rclone"  deps/frameworks/Rclone.xcframework      ./deps/build_rclone_ios.sh

echo "[openminis] done"
du -sh deps/frameworks deps/libs deps/include deps/resources
