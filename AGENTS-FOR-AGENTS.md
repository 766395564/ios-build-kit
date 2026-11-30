# 给其他智能体 / 协作者的操作手册

这套东西的全部资产都在两个地方：

| 资产 | 位置 | 访问方式 |
|---|---|---|
| 构建套件 | `github.com/766395564/ios-build-kit` | public，可直接 clone / 浏览 |
| 依赖快照 | 同仓库的 Releases | 见下方「快照清单」 |
| 触发器 | GitHub Actions 的 4 个 workflow | 用 API 或网页 |

**不需要**本机环境、不需要 Mac、不需要证书。

---

---

## 零、动手前必做：读仓库自己的构建手册

**这一步不能跳。** 每个项目作者都会把自己的构建方式写下来，而通用探测只能猜。跳过这一步的代价是反复失败 —— 我在 OpenMinis 上白跑了四轮，原因全都在它自己的 `BUILDING.md` 里写着。

### 自动扫描（已内置）

`build-any-repo` 的 `Survey build docs` 步骤会自动找并打印这些文件的前 60 行：

```
BUILDING.md  BUILD.md  BUILDING  BUILD.txt  CONTRIBUTING.md
docs/BUILDING.md  docs/BUILD.md  docs/build.md
.github/CONTRIBUTING.md  INSTALL.md  SETUP.md
```

同时从 `README.md` 里 grep 出构建相关行，并列出所有依赖清单文件：

```
Package.swift / Package.resolved / Podfile / Podfile.lock / Cartfile
go.mod / rust-toolchain.toml / Cargo.toml / package.json
.swift-version / Makefile / CMakeLists.txt / meson.build
```

日志开头就能看到，不用单独去翻仓库。

### 从手册里要提取的四类信息

| 类型 | 例子（OpenMinis 的 BUILDING.md） | 对应参数 |
|---|---|---|
| 工具链版本 | `Go | 1.25+ (brew install go)` + `go.mod` 写 `go 1.25.5` | `gotoolchain: go1.25.5` |
| 必装系统包 | `brew install ninja llvm libarchive pkg-config` | `install: "ninja llvm libarchive pkg-config"` |
| 额外组件 | `xcodebuild -downloadComponent MetalToolchain` | `metal: true` |
| 原生依赖构建顺序 | `build_lame.sh` → `build_ffmpeg.sh` → `build_ish.sh` → ... | `prebuild` 里的 profile 脚本 |

### 一个真实的反面例子

OpenMinis 的 `BUILDING.md` 明写：

```
| Python 3 + Meson | pip3 install meson |
| Go | **1.25+** (`brew install go`), for rclone |
```

我第一次没照着做，自己拼了命令，结果：

```
❌ Meson is required. Install with: pip3 install meson
undefined: json.SkipFunc        ← Go 版本不对，1.27 里那套实验 API 已经变了
```

补上 `pip3 install meson` + `GOTOOLCHAIN=go1.25.5` 之后，一次就过。

### 手册与自动探测的优先级

```
仓库手册明确写的  >  go.mod / Package.swift 等清单文件  >  通用探测
```

三者冲突时以手册为准。手册说要特殊编译参数、特殊 target、特殊环境变量，就按手册来，别指望自动探测能猜对。

### 手册没说的情况

有些仓库的构建说明散在 README、issue、wiki 里，或者根本没有。这时候：

1. 看 `Package.swift` / `Podfile` 判断依赖形态
2. 看有没有 `.xcodeproj` / `.xcworkspace`，以及 `xcodebuild -list` 的输出
3. 先跑一次，让 `xcodebuild.log` 说话

不要在没有依据的情况下凭经验堆参数。

## 一、最简用法：三个 curl 搞定

### 1. 触发构建

```bash
curl -X POST \
  -H "Authorization: token $GH_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/766395564/ios-build-kit/actions/workflows/build-any-repo.yml/dispatches \
  -d '{
    "ref": "main",
    "inputs": {
      "repo": "owner/name",
      "min_sdk": "26.2",
      "deps_release": "openminis-deps-20261130-0447",
      "prebuild": "bash \"$KIT_DIR/profiles/openminis/prebuild.sh\""
    }
  }'
```

返回 `204` 就是提交成功。

### 2. 查状态

```bash
curl -H "Authorization: token $GH_TOKEN" \
  "https://api.github.com/repos/766395564/ios-build-kit/actions/runs?per_page=3"
```

找 `status: completed` + `conclusion: success` 的那个 run，记下 `id`。

### 3. 下产物

```bash
# 列 artifact
curl -H "Authorization: token $GH_TOKEN" \
  "https://api.github.com/repos/766395564/ios-build-kit/actions/runs/<RUN_ID>/artifacts"

# 下载（注意：必须处理 302，且重定向时去掉 Authorization）
curl -L -o ipa.zip \
  -H "Authorization: token $GH_TOKEN" \
  "https://api.github.com/repos/766395564/ios-build-kit/actions/artifacts/<ARTIFACT_ID>/zip"

unzip ipa.zip        # → out/<Scheme>.ipa
```

**注意 curl 的 `-L` 会把 Authorization 带到重定向后的 blob 存储，导致 403。** 正确写法是用 Python 自定义 opener，或者分两步：

```bash
# 第一步：不跟随，拿 Location
LOC=$(curl -s -o /dev/null -w '%{redirect_url}' \
  -H "Authorization: token $GH_TOKEN" \
  "https://api.github.com/repos/766395564/ios-build-kit/actions/artifacts/<ARTIFACT_ID>/zip")

# 第二步：不带 auth 去下载
curl -L -o ipa.zip "$LOC"
```

Python 版（更稳）：

```python
import urllib.request

class NoAuthRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return urllib.request.Request(newurl, headers={"User-Agent": "dsh-go"})

opener = urllib.request.build_opener(NoAuthRedirect)
req = urllib.request.Request(url, headers={"Authorization": f"token {TOKEN}", ...})
data = opener.open(req, timeout=180).read()
```

---

## 二、参数全表

| 参数 | 必填 | 说明 |
|---|---|---|
| `repo` | ✅ | `owner/name` 或完整 URL |
| `ref` | | 分支 / tag / commit，空则默认分支 |
| `project` | | `.xcodeproj` / `.xcworkspace` 路径，空则自动探测 |
| `scheme` | | scheme 名，空则自动选（优先同名匹配，再验证 PRODUCT_TYPE） |
| `configuration` | | `Release`（默认）/ `Debug` |
| `min_sdk` | | 如 `26.2`。自动挑**满足该 SDK 的最低** Xcode。空间不足时用它，别用 `xcode_app` |
| `xcode_app` | | 直接指定，如 `Xcode_26.2.app`，优先于 `min_sdk` |
| `deps_release` | | 预编译依赖快照 tag，如 `openminis-deps-20261130-0447`。**这是提速的关键** |
| `prebuild` | | 构建前命令，多行。`$KIT_DIR` 指向 kit 仓库根 |
| `install` | | 空格分隔的 brew 包，如 `"go ninja llvm libarchive pkg-config lld zstd"` |
| `gotoolchain` | | 钉 Go 版本，如 `go1.25.5`。项目的 `go.mod` 声明低于 runner 默认时必须填 |
| `metal` | | `true` 下载 Metal Toolchain（FFmpeg 需要） |
| `strip_plugins` | | `true` 删掉 PlugIns，扩展装不上时用 |
| `sign_adhoc` | | 默认 `true` |
| `cache_key` / `cache_paths` | | 同仓库重复构建加速，`cache_paths` 逗号分隔 |

---

## 三、快照清单

| tag | 内容 | 大小 | 适用 |
|---|---|---|---|
| `openminis-deps-20261130-0447` | LAME 3.100 + FFmpeg 6.1.2 + iSH(libish/libish_emu/libfakefs) + Alpine rootfs + rclone XCFramework | 52.6 MB → 解压 216 MB | OpenMinis 及任何依赖同一套 iSH/FFmpeg 的工程 |

下载地址模板：

```
https://github.com/766395564/ios-build-kit/releases/download/<TAG>/deps-<profile>.tar.zst
```

解压后结构：

```
deps/
  libs/          libish.a  libish_emu.a  libfakefs.a
  frameworks/    FFmpeg.framework + 6 个 libav*.framework + Rclone.xcframework
  include/       iSH 头文件
  resources/     alpine-rootfs.zip
```

**快照是纯设备 arm64 产物**，不含模拟器 slice，也不绑定任何宿主工程 —— 任何工程只要期望这个目录结构都能用。

---

## 四、走快照 vs 不走快照

### 有快照（推荐）

```json
{
  "repo": "owner/name",
  "deps_release": "openminis-deps-20261130-0447",
  "prebuild": "bash \"$KIT_DIR/profiles/openminis/prebuild.sh\""
}
```

`prebuild.sh` 检测到 `deps/frameworks/FFmpeg.framework` + `deps/libs` + `deps/resources/alpine-rootfs.zip` 齐了，直接 `exit 0`。**实测 2 秒**。

### 没快照（首次）

不填 `deps_release`，同样的 `prebuild`，会完整编一遍：**6 分 10 秒**。编完如果想给别人用，跑 `Publish native deps` workflow 发布新快照。

---

## 五、自己加一个 profile

如果你的项目依赖结构不同（比如用 OpenCV 而不是 FFmpeg），加一个 profile：

```
profiles/<yourname>/
  prebuild.sh     # 构建前准备，需自己判断「已就位则跳过」
  publish.sh      # 完整编一遍，用于产出快照
```

`prebuild.sh` 必须遵守的约定（**这是踩过坑的**）：

```bash
#!/usr/bin/env bash
set -eux

have() { [ -e "$1" ]; }

# 1. 无条件执行必须的准备（配置文件生成之类）
prepare_configs() { ... }

# 2. 快照就位 → 只做配置，别急着 exit
if have deps/frameworks/Foo.framework && have deps/libs; then
  prepare_configs      # ← 这一行不能少
  exit 0
fi

# 3. 没有快照 → 编，编完也要做配置
prepare_configs
step "Foo" deps/frameworks/Foo.framework ./deps/build_foo.sh
```

**坑在哪**：上一版我把 `cp ProviderCustomization.xcconfig` 放在 `exit 0` 之后，结果走快照路径时配置文件没生成，xcodebuild 直接：

```
error: Unable to open base configuration reference file
```

提前返回时，所有「仍然必须做」的事都要搬到 exit 之前。

---

## 六、常见失败对照

| 现象 | 原因 | 处理 |
|---|---|---|
| `Meson is required` | 没装 meson 或不在 PATH | `pip install --break-system-packages --user meson` + 把 `$HOME/Library/Python/*/bin` 加进 PATH |
| `invalid linker name in argument '-fuse-ld=lld'` | 缺 lld | `install` 里加 `lld` |
| `undefined: json.SkipFunc` | Go 版本太新 | 填 `gotoolchain`，取项目 `go.mod` 里声明的版本 |
| `Unable to open base configuration reference file` | prebuild 提前 return 漏了配置生成 | 见上面第五节 |
| scheme 选中了库 target | 工程里有多个 scheme | 显式填 `scheme`，或者让脚本的 PRODUCT_TYPE 验证生效 |
| `没有生成 .app` | 编译真失败 | 看 artifact 里的 `xcodebuild.log` |
| 装到手机 `Failed to load` | 扩展签名问题 | `strip_plugins: true` 重出 |
| 下载 artifact 403 | 重定向带了 Authorization | 见第一节的两步法 |

---

## 七、Xcode 与 SDK 现状（2026-11-30 实测）

`macos-26-arm64` 镜像里现成的：

```
Xcode_26.0.1   SDK 26.0
Xcode_26.1.1   SDK 26.1
Xcode_26.2     SDK 26.2    ← OpenMinis 用这个
Xcode_26.3     SDK 26.2
Xcode_26.4.1   SDK 26.4
Xcode_26.5     SDK 26.5
Xcode_26.6     SDK 26.5    默认
```

预装：brew 7.0.15 / git 2.56.1 / python 3.15.2 / ninja 1.13.2 / cmake 4.5.1
缺失：go / meson / ldid / lld / zstd —— 用 `install` 参数补

用 `Probe runner` workflow 可以随时重新确认这些。

---

## 八、给智能体的最简提示词

把这段直接丢给任何能调 GitHub API 的智能体：

```
用 GitHub Actions 打包 iOS 工程。

套件仓库: 766395564/ios-build-kit（public）

【第一步 — 必做，不许跳】
clone 目标仓库，读它自己的构建手册：BUILDING.md / BUILD.md / CONTRIBUTING.md /
docs/BUILD*.md，以及 README 里 Build 段落、go.mod 的 go 行、Package.swift。
从中提取：需要的 brew 包、Go 版本、额外组件（如 Metal Toolchain）、原生依赖构建顺序。
手册写的优先于一切自动探测。

【第二步 — 触发】
POST /repos/766395564/ios-build-kit/actions/workflows/build-any-repo.yml/dispatches
参数: {"ref":"main","inputs":{
  "repo":"<目标仓库>",
  "install":"<手册要求的 brew 包>",
  "gotoolchain":"<go.mod 里的版本，如 go1.25.5>",
  "metal":<手册要求就填 true>,
  "deps_release":"openminis-deps-20261130-0447",
  "prebuild":"bash \"$KIT_DIR/profiles/openminis/prebuild.sh\""
}}

需要 token: repo + workflow scope
产物: 下载 artifact zip，里面 out/<Scheme>.ipa 是 adhoc 签名包，TrollStore 可装

【注意】
1. 日志开头有 "Survey build docs" 一节，自动打印了仓库的构建手册，先看那里
2. 下载 artifact 必须两步（先取 redirect_url，再不带 auth 下载），否则 403
3. 失败先看 artifact 里的 xcodebuild.log
4. 详细参数与坑见 README.md 和 AGENTS-FOR-AGENTS.md
```

---

## 九、权限与安全

- 套件仓库是 **public**，Actions 分钟数不计费，随便跑
- `GITHUB_TOKEN`（`repo` + `workflow` scope）只用于触发与下载，**不要写进任何仓库文件**
- 产物是 adhoc 签名，只能 TrollStore 装；不能上架、不能 TestFlight、不能给非巨魔设备装
- 快照里的二进制来自上游源码，遵循上游许可证（OpenMinis 是 GPL-3.0）
