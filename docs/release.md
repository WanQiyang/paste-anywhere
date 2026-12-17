# 打包与上架

在仓库根目录使用 PowerShell 7。工具版本、检查命令和鸿蒙本机签名配置见[开发指南](development.md)。

## 发布前

1. 单独发布 Windows 时只更新 `clients/windows/VERSION`，运行下方对应的单独打包命令。发布服务端和鸿蒙时更新根目录 `VERSION`、`clients/harmony/AppScope/app.json5` 的 `versionName` 以及 `clients/harmony/` 和 `entry/` 下两个 `oh-package.json5` 的 `version`，递增 `versionCode`。
2. 配置鸿蒙本机签名，按[验收清单](validation.md)验证目标平台。证书、Profile、服务账号私钥和运行数据仅放在忽略目录或仓库外。
3. 需要保留的旧包先移出 `dist/`。运行 `./scripts/build-all.ps1`，脚本先检查仓库和版本，再清空 `build/`、`dist/`，执行三端检查、打包并核对四个文件的 SHA-256。

## 分发包

| 单独打包命令 | `dist/` 产物 |
| --- | --- |
| `./scripts/package-server.ps1` | Linux amd64 `.tar.gz`，含预编译程序、Compose 配置和部署说明 |
| `./scripts/package-windows.ps1 -FrameworkDependent` | Windows x64 ZIP，需 .NET 10 Windows Desktop Runtime |
| `./scripts/package-harmony.ps1` | Release `*-signed.hap` 和 `*-unsigned.hap` |

每个包附带同名 `.sha256` 文件。Windows 省略 `-FrameworkDependent` 可打包运行时。构建 ARM64 时，Windows 用 `-Runtime win-arm64`，服务端用 `-Architecture arm64`。

GitHub Release 分发未签名 HAP，下载者自行签名。签名 HAP 仅供证书和 Profile 允许的设备安装。只需未签名构建时运行 `./scripts/build-harmony.ps1 -BuildMode release`，产物在 `build/harmony/release/`。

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
