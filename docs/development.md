# 开发与联调

以下命令从仓库根目录运行。`server/` 是 Go 服务端，`clients/windows/`、`clients/harmony/` 和 `clients/ios/` 分别是 WPF、ArkUI 和 SwiftUI 客户端。除 iOS 构建外使用 Windows x64 和 PowerShell 7。

## 工具链

| 平台 | 版本 |
| --- | --- |
| 服务端 | Go 1.27.4，`GOTOOLCHAIN=local` |
| Windows | .NET SDK 10.0.404；便携版 `net10.0-windows`，MSIX 使用 `-p:StoreBuild=true` 和 `net10.0-windows10.0.17763.0` |
| 鸿蒙 | DevEco Studio 26.0.0.865（261.23567.138.36.2600865），HarmonyOS SDK 26.0.0.105，API 26 |
| iOS / iPadOS | GitHub Actions `macos-15`、Xcode、XcodeGen，最低系统 17.0 |
| DevEco 内置工具 | Hvigor 6.26.9、OHPM 26.0.0.630、Node.js 24.14.1、JBR 25.0.2+1-329.117-nomod |

DevEco 默认目录为 `C:\Program Files\Huawei\DevEco Studio`，可设置 `DEVECO_HOME` 或传入 `-DevEcoHome`。无需单独安装 Node.js 或 Visual Studio。

## 检查与构建

| 命令 | 检查范围 |
| --- | --- |
| `./scripts/check-public.ps1` | 工作区和 Git 暂存区中的敏感路径、密钥及密码模式，仅报告文件名 |
| `./scripts/check-server.ps1` | `go vet`、`go test`、Windows amd64 服务端构建 |
| `./scripts/check-windows.ps1` | 客户端构建、设置、剪贴板快照、下载取消和缓存。使用隔离数据及本地 HTTP 服务，不修改系统剪贴板 |
| `./scripts/check-harmony.ps1` | 用 DevEco Node.js 和模拟接口验证下载、缓存、会话、授权和推送登记 |
| `./scripts/build-harmony.ps1 -BuildMode release` | 用 Hvigor 编译 ArkTS，生成未签名 HAP |
| `bash scripts/package-ios.sh` | 在 macOS 上生成 Xcode 工程，编译真机 Release，校验主应用及扩展并打包未签名 IPA |

修改 Go 代码后运行 `gofmt -w server`。涉及客户端交互或系统能力时，按[验收清单](validation.md)在目标设备上验证。版本、签名和发布渠道见[打包与上架](release.md)。

## 本地联调

运行 `check-server.ps1` 后，创建两个测试用户并记下各自的配对码。复用数据库时跳过创建步骤。

```powershell
$server = './build/server/windows-amd64/paste-anywhere.exe'
& $server user create Alice --db data/local/dev.db
& $server user create Bob --db data/local/dev.db
& $server serve --db data/local/dev.db --listen 127.0.0.1:18080
```

另开终端启动 Windows 客户端：

```powershell
dotnet run --project clients/windows/PasteAnywhere/PasteAnywhere.csproj -c Release
```

服务器地址填 `http://127.0.0.1:18080`。用同一配对码和不同设备名验证同步，再用另一账号验证转发。`user reset Alice` 会生成新码并撤销 Alice 的全部设备。每个数据库只启动一个服务进程。

## iOS 调试

macOS 安装 Xcode 和 `brew install xcodegen`，执行 `xcodegen generate --spec clients/ios/project.yml`，打开 `clients/ios/PasteAnywhere.xcodeproj`，选择 PasteAnywhere 方案。工程由 `project.yml` 生成，修改构建设置时更新源配置。模拟器可连接同一台 Mac 上的 `http://127.0.0.1:18080`；真机使用 HTTPS 和[共享钥匙串签名](release.md#ios-与-ipados)。

## 鸿蒙真机调试

1. 用 DevEco 打开 `clients/harmony`，为 `com.ribo.pasteanywhere` 配置证书和设备 Profile。将完整签名配置保存在本机 `build-profile.local.json5`，每个产品的 `signingConfig` 必须对应 `signingConfigs` 中的名称。提交的 `build-profile.json5` 保持空签名数组，产品不引用签名。
2. 执行 `./scripts/build-harmony.ps1 -UseLocalSigning`。如果本机默认使用发布签名，可追加 `-SigningConfig debug` 选用本机名为 `debug` 的调试签名。脚本临时合入本机签名，结束后恢复公共配置。手机开启开发者调试并授权电脑后，用 HDC 安装 `build/harmony/debug/entry-default-signed.hap`。也可在 DevEco 中签名运行。
3. 执行 `hdc rport tcp:18080 tcp:18080`，手机使用与 Windows 相同的本地地址。连接公网服务时填写 HTTPS 域名。

剪贴板读取使用系统 `PasteButton` 临时授权，按钮样式需符合安全组件约束，无需 `READ_PASTEBOARD` ACL。

调试 [Push Kit](deployment.md#push-kit可选) 时，在启动服务前将 `HUAWEI_PUSH_KEY_FILE` 设为服务账号 JSON 的路径。服务端自动测试使用临时 RSA 密钥和本地模拟响应，不访问华为服务。
