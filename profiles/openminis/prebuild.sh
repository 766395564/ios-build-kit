#!/usr/bin/env bash
# OpenMinis 原生依赖（严格照 BUILDING.md 顺序）
# 若 deps 产物已就位（fetch-deps.sh 放好的），直接跳过。
set -eux

# 手册: Go 1.25+（rclone-mobile/go.mod 声明 go 1.25.5）
# runner 上 brew 装的是 1.27.x，与 go-json-experiment 的 encoding/json/v2 实验 API 不兼容
export GOTOOLCHAIN="${GOTOOLCHAIN:-go1.25.5}"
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

echo "[openminis] 开始编译原生依赖"
go version

# 手册: 构建期定制项不填也能编
[ -f src/ios/Configs/ProviderCustomization.xcconfig ] || \
  cp src/ios/Configs/ProviderCustomization.xcconfig.example \
     src/ios/Configs/ProviderCustomization.xcconfig

# 手册顺序: LAME -> FFmpeg -> iSH -> rootfs -> rclone
./deps/build_lame.sh
./deps/build_ffmpeg.sh
./deps/build_ish.sh
./deps/prepare_alpine_rootfs.sh
./deps/build_rclone_ios.sh

echo "[openminis] done"
du -sh deps/frameworks deps/libs deps/include deps/resources
