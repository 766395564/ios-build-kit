#!/usr/bin/env bash
# OpenMinis 原生依赖构建（iOS）
# 用法（在仓库根目录）:
#   bash profiles/openminis/prebuild.sh
set -eux

# 构建期定制项：不填也能编
[ -f src/ios/Configs/ProviderCustomization.xcconfig ] || \
  cp src/ios/Configs/ProviderCustomization.xcconfig.example \
     src/ios/Configs/ProviderCustomization.xcconfig

# 顺序不能乱：FFmpeg 链接 LAME
./deps/build_lame.sh
./deps/build_ffmpeg.sh
./deps/build_ish.sh
./deps/prepare_alpine_rootfs.sh
./deps/build_rclone_ios.sh

echo "[openminis] native deps done"
ls -lh deps/frameworks deps/libs 2>/dev/null | head -30
