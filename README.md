# ios-build-kit

一台免费 Mac（GitHub Actions `macos-26`）出任意 iOS 工程的 **IPA**，不需要 Apple 开发者账号、不需要证书。产物是 adhoc 签名的包，TrollStore 可以直接安装。

## 用法一：打包任意仓库（不用碰目标仓库）

进 **Actions → Build IPA (any repo) → Run workflow**，填：

| 输入 | 说明 |
|---|---|
| `repo` | `owner/name` 或完整 URL |
| `ref` | 分支 / tag / 留空 |
| `project` / `scheme` | 留空自动探测 |
| `prebuild` | 要编原生依赖时填命令，例如 OpenMinis 用 `bash profiles/openminis/prebuild.sh`（需先 clone 本 kit 里的脚本，或在目标仓库里放一份） |
| `cache_key` + `cache_paths` | 想加速重复构建时填，例如 `openminis` + `deps/frameworks,deps/libs` |
| `strip_plugins` | 扩展装不上时打开，只留主 app |

跑完在 run 页面底部下载 `ipa-<run_id>` artifact。

## 用法二：给目标仓库加常驻 CI

在目标仓库加 `.github/workflows/ipa.yml`：

```yaml
name: IPA
on: [workflow_dispatch, push]
jobs:
  ipa:
    uses: 766395564/ios-build-kit/.github/workflows/ios-ipa.yml@main
    with:
      prebuild: |
        ./deps/build_lame.sh
        ./deps/build_ffmpeg.sh
      cache_key: myapp-ios
      cache_paths: deps/frameworks,deps/libs
```

之后每次 push 或手动触发都出包。

## 现成的 profile

| profile | 适用 |
|---|---|
| `profiles/openminis/prebuild.sh` | OpenMinis（iSH + FFmpeg + LAME + rclone + Alpine rootfs） |

## 关键机制

- **不需要证书**：全程 `CODE_SIGNING_ALLOWED=NO`，最后用 `codesign -s -` 做 adhoc。TrollStore 安装时会用自己的 ldid 重签，所以这个 adhoc 只是让 bundle 结构完整。
- **缓存按仓库隔离**：`actions/cache` 属于调用方仓库，换仓库要重新暖。想跨仓库共享，把 `deps/` 产物打成 Release 附件，prebuild 里先下载。
- **额度**：公开仓库的 Actions 不计费；私有仓库 2000 分钟/月，macOS 10 倍计费。

## 脚本

| 脚本 | 作用 |
|---|---|
| `scripts/detect-xcode-project.sh` | 找 `.xcworkspace`/`.xcodeproj`，列 scheme，自动选主 scheme，读 bundle id |
| `scripts/assemble-ipa.sh` | 从 `Build/Products` 组装 `Payload/`，由内向外 adhoc 签名，zip 成 ipa，校验 Info.plist 三个必填键 |

## 常见失败

| 现象 | 处理 |
|---|---|
| `没找到 .xcworkspace 也没有 .xcodeproj` | 加 `project:` 显式指定路径，或确认仓库确实有 iOS 工程 |
| `没有解析到任何 scheme` | 显式填 `scheme:` |
| `SDK 版本低于工程要求` | 换 `xcode_app`，或等 runner 镜像更新 |
| 装到手机报 `Failed to load` | 开 `strip_plugins`，只留主 app |
| 构建 30 分钟还没完 | 首次编原生依赖正常；填 `cache_key` 后第二次会快很多 |

---

## 用其他智能体 / 外部工具来打包

完整操作手册见 **[AGENTS-FOR-AGENTS.md](AGENTS-FOR-AGENTS.md)** —— 三个 curl 触发、参数全表、快照清单、失败对照、给智能体的提示词模板。

最短路径：

```bash
# 触发
curl -X POST -H "Authorization: token $GH_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/766395564/ios-build-kit/actions/workflows/build-any-repo.yml/dispatches \
  -d '{"ref":"main","inputs":{"repo":"owner/name","deps_release":"openminis-deps-20261130-0447","prebuild":"bash \"$KIT_DIR/profiles/openminis/prebuild.sh\""}}'
```

## 依赖快照

| tag | 内容 | 大小 |
|---|---|---|
| `openminis-deps-20261130-0447` | LAME + FFmpeg 6.1.2 + iSH + Alpine rootfs + rclone | 52.6 MB（解压 216 MB） |

带快照：Prebuild **2 秒**。无快照：6 分 10 秒。
