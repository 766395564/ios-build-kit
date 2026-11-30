#!/usr/bin/env bash
# OpenMinis 构建前准备。
# 若已通过 fetch-deps.sh 放好预编译产物，直接跳过编译。
set -eux

# rclone 依赖 encoding/json/v2 的实验 API（json.SkipFunc 等）
export GOEXPERIMENT=jsonv2
export CGO_ENABLED=1

SKIP=1
[ -d deps/frameworks ] || SKIP=0
[ -d deps/libs ] || SKIP=0
[ -f deps/resources/alpine-rootfs.zip ] || SKIP=0

if [ "$SKIP" = "1" ]; then
  echo "[openminis] 预编译依赖已就位，跳过原生编译"
  du -sh deps/frameworks deps/libs deps/resources
  exit 0
fi

echo "[openminis] 未发现预编译依赖，开始编译（约 30-50 分钟）"
[ -f src/ios/Configs/ProviderCustomization.xcconfig ] || \
  cp src/ios/Configs/ProviderCustomization.xcconfig.example \
     src/ios/Configs/ProviderCustomization.xcconfig
./deps/build_lame.sh
./deps/build_ffmpeg.sh
./deps/build_ish.sh
./deps/prepare_alpine_rootfs.sh
./deps/build_rclone_ios.sh
echo "[openminis] native deps done"
