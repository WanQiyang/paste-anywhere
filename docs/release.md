# 打包与上架

在仓库根目录使用 PowerShell 7。工具版本、检查命令和鸿蒙本机签名配置见[开发指南](development.md)。

## GitHub 自动发布

推送 `master` 或在 **Actions → Release → Run workflow** 选择 `master`，更新 [nightly 预发布版](https://github.com/WanQiyang/paste-anywhere/releases/tag/nightly)。文件名固定，版本、提交和 UTC 构建时间见发布说明。首次推送 `v*` 标签（例如 `git push origin v1.2.0`）会为该标签新建正式 Release，文件名使用各端版本号。移动已有标签不会重新发布。标签需预先在目标提交上创建。

仓库检查通过后，服务端和各客户端并行构建。发布任务核验 Linux amd64 和 arm64 部署包、Windows x64 的 `standalone` 和 `framework-dependent` 两种便携 ZIP、鸿蒙未签名 Release HAP、iOS 未签名 Release IPA 及各自的 SHA-256。任一构建或校验失败均不发布。`nightly` 标签需要允许 Actions 更新，正式标签可单独保护。

### iOS 与 iPadOS

`Release` 工作流的 `ios` 任务在 macOS 上构建 `PasteAnywhere-<版本>-ios-release-unsigned.ipa` 和校验文件，无需 Apple 证书或 App Store Connect。各端中间产物在 Actions 中保留 2 天，长期下载请使用 GitHub Releases。

安装前用同一开发团队的证书与对应描述文件重签 `Payload/PasteAnywhere.app/PlugIns/Share.appex` 和主应用，先签扩展再签主应用。扩展的 Bundle ID 要以主应用 ID 加 `.` 开头。扩展的 `keychain-access-groups` 首项设为主应用的默认访问组，即 App ID Prefix 加 `.` 和重签后的主应用 Bundle ID；两份描述文件均需允许访问该组。未保留扩展或共享组时可在主应用粘贴上传，无法从其他应用直接分享上传。覆盖安装应保持标识和访问组一致。

### 鸿蒙工具链

工作流从私有仓库 `WanQiyang/harmony-sdk` 的 Release 下载 Windows 工具链分卷。首次使用或令牌过期时，在 GitHub 创建 fine-grained personal access token，仅选择 `harmony-sdk` 并授予 **Contents: Read-only**。在主仓库 **Settings → Secrets and variables → Actions → New repository secret** 保存为 `HARMONY_SDK_TOKEN`。只有下载步骤使用此令牌。主项目发布使用内置 `GITHUB_TOKEN`。

更新工具链时，在 Windows 安装指定版本 DevEco Studio，使用有私有仓库写权限的本机 GitHub CLI（`gh auth login`）：

1. 执行 `./scripts/export-harmony-tools.ps1` 导出 `build/ci/deveco-windows.tar.gz`，记录 SHA-256。脚本只读取安装目录中的构建工具。
2. 执行 `./scripts/upload-harmony-tools.ps1 -Tag <工具链版本>`，脚本检查仓库可见性，将工具包分卷上传至草稿，完成后发布。中断时以同一工具包重跑，已发布版本需使用新标签。
3. 同步更新 `.github/workflows/release.yml` 的下载标签、`scripts/install-harmony-tools.ps1` 的 SHA-256 及 `scripts/build-harmony.ps1` 的版本检查。工作流按文件名排序合并，在解压前验证完整哈希。工具包不进入共享缓存或主项目 Release。

## 本机打包

### 发布前

1. 服务端和 Windows 分别更新 `server/VERSION`、`clients/windows/VERSION`。移动端更新根目录 `VERSION`、`clients/harmony/AppScope/app.json5` 的 `versionName`、两个鸿蒙 `oh-package.json5` 的 `version` 和 `clients/ios/project.yml` 的 `MARKETING_VERSION`，递增鸿蒙 `versionCode`。
2. 配置鸿蒙本机签名，按[验收清单](validation.md)验证目标平台。证书、Profile、服务账号私钥和运行数据仅放在忽略目录或仓库外。
3. 需要保留的旧包先移出 `dist/`。Windows 上运行 `./scripts/build-all.ps1`，脚本先检查仓库和版本，再清空 `build/`、`dist/`，检查并打包服务端、Windows 和鸿蒙，核对五个文件的 SHA-256。IPA 单独使用 macOS 构建。

### 分发包

| 单独打包命令 | `dist/` 产物 |
| --- | --- |
| `./scripts/package-server.ps1` | Linux amd64 `.tar.gz`，含预编译程序、Compose 配置和部署说明 |
| `./scripts/package-windows.ps1` | Windows x64 `standalone` ZIP，自带运行时 |
| `./scripts/package-windows.ps1 -FrameworkDependent` | Windows x64 `framework-dependent` ZIP，需 .NET 10 Windows Desktop Runtime x64 |
| `./scripts/package-harmony.ps1` | Release `*-signed.hap` 和 `*-unsigned.hap` |
| `bash scripts/package-ios.sh`（macOS） | Release `*-ios-release-unsigned.ipa`，适用于 iPhone 和 iPad |

每个包附带同名 `.sha256` 文件。构建 ARM64 时，Windows 用 `-Runtime win-arm64`，服务端用 `-Architecture arm64`。

GitHub Release 分发未签名 HAP，下载者自行签名。签名 HAP 仅供证书和 Profile 允许的设备安装。只需未签名包时运行 `./scripts/package-harmony.ps1 -UnsignedOnly`，输出到 `dist/`。

`./scripts/clean-build.ps1` 清理中间文件，加 `-IncludeOutputs` 会同时删除 `build/` 和 `dist/`。

## Microsoft Store

使用 `./scripts/package-windows-msix.ps1` 单独生成自包含 MSIX，最低系统版本为 Windows 10.0.17763.0。参数取自 Partner Center 的“产品管理 → 产品标识”：

| 参数 | 来源 |
| --- | --- |
| `-PackageName` | `Package/Identity/Name` |
| `-Publisher` | `Package/Identity/Publisher` |
| `-PublisherDisplayName` | 发布者显示名称 |
| `-DisplayName` | 已保留的应用名，默认 `Paste Anywhere` |

脚本从 Windows SDK 查找 `MakeAppx.exe`，也可用 `-MakeAppx` 指定。默认 x64，ARM64 需另传 `-Runtime win-arm64`。包版本为 `clients/windows/VERSION` 加 `.0`。上传 `dist/*-store.msix`，由 Microsoft Store 签名。

## 华为应用市场

1. 在本机名为 `release` 的签名配置中指定发布证书和发布 Profile，执行 `./scripts/package-harmony-app.ps1`，调用工程级任务 `assembleApp`。
2. 将 `dist/PasteAnywhere-<版本>-harmony-release-signed.app` 上传至 AppGallery Connect。
3. 将[隐私政策](../clients/harmony/entry/src/main/resources/rawfile/privacy-policy/index.html)所在的 `privacy-policy/` 目录上传到 Cloudflare Pages，确保站点根目录直接提供 `index.html`。验证无需登录即可访问，再填写公开 HTTPS 网址。政策更新时同步部署网页和重新打包应用。

桌面图标位于 `clients/harmony/AppScope/resources/base/media/`。`app.json5` 和 `EntryAbility.icon` 共用 `app_layered_icon.json`。前景、背景均为 1024×1024 PNG；前景主体外透明，背景纯色不透明，不预裁圆角。打包后为 512×512。启动页、配对页和 Windows 图标生成使用 `app_icon.svg`。
