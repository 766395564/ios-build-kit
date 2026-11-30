#!/usr/bin/env bash
# OpenMinis 原生依赖：完整编一遍（用于产出可复用的 Release 快照）
set -eux

export GOTOOLCHAIN="${GOTOOLCHAIN:-go1.25.5}"
export CGO_ENABLED=1

# 手册: Python 3 + Meson
python3 -m pip install --break-system-packages --user meson 2>&1 | tail -2 || true
PYPATH="$(python3 -c 'import sys;print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
export PATH="${HOME}/Library/Python/${PYPATH}/bin:${PATH}"
[ -f src/ios/Configs/ProviderCustomization.xcconfig ] || \
  cp src/ios/Configs/ProviderCustomization.xcconfig.example \
     src/ios/Configs/ProviderCustomization.xcconfig
./deps/build_lame.sh
./deps/build_ffmpeg.sh
./deps/build_ish.sh
./deps/prepare_alpine_rootfs.sh
./deps/build_rclone_ios.sh
du -sh deps/libs deps/frameworks deps/include deps/resources
