# Paste Anywhere

在 Windows、HarmonyOS NEXT、iPhone 和 iPad 间同步纯文本、单张图片或单个文件。服务端由你部署，适合个人或互相信任的小团队。

**普通复制不会上传内容。** 同一服务器上的用户可以看到彼此的用户名和在线状态。上传的内容仅在本账号同步，拖给其他用户后，对方才会收到副本。

## 开始使用

下载：[正式版](https://github.com/WanQiyang/paste-anywhere/releases/latest) · [最新开发版（nightly）](https://github.com/WanQiyang/paste-anywhere/releases/tag/nightly)

1. 按[部署说明](docs/deployment.md)启动服务，执行 `user create Alice` 获取配对码。已有账号可直接向管理员索取服务器地址和配对码。
2. 安装客户端，填写服务器 HTTPS 地址、设备名和配对码。同一账号的设备共用配对码，设备名不能重复，只能用英文字母和数字。
3. 复制文本、图片或一个文件，在客户端点击“粘贴”上传。在另一台设备上点击卡片，复制文本或图片，或下载文件。

| 客户端 | 安装 | 上传和接收 |
| --- | --- | --- |
| [Windows 便携版](docs/windows-release.md) | 解压 ZIP，运行 `PasteAnywhere.exe` | 按 `Ctrl+Win+Alt+C` 上传。默认自动将在线收到的文本或图片写入系统剪贴板，可在托盘设置中关闭。启动和重连时不会覆盖本地内容。 |
| HarmonyOS NEXT | 需要 API 26。下载的未签名 HAP 需[自行签名](docs/development.md#鸿蒙真机调试)后安装 | 可从其他应用分享文本、单图或单个文件。前台实时同步，只有点击“复制”才写入系统剪贴板。可选配 [Push Kit](docs/deployment.md#push-kit可选) 接收通知。 |
| iOS / iPadOS 17+ | 下载未签名 IPA，[自行签名](docs/release.md#ios-与-ipados)后安装 | 使用系统粘贴按钮或从其他应用分享上传。前台同步，主动复制文本或图片，文件可保存到“文件”应用。 |

**LiveContainer**：先在 Paste Anywhere 中配对。从“文件”分享单个文件或从浏览器分享网页链接，选择 LiveContainer → Paste Anywhere。应用收到文件或链接后会直接上传。LiveContainer [不支持容器内应用的原生分享扩展](https://github.com/LiveContainer/LiveContainer/issues/1762#issuecomment-7213912856)，相册图片可复制后粘贴，或存到“文件”再分享。

## 管理内容

- **预览**：主界面显示最近 5 条。Windows 可下载到本地，移动端可分享给其他应用。
- **发送**：将卡片拖到“信任域”中的用户名上。对方离线也能发送。
- **清空**：删除本账号的全部在线记录，包括界面未显示的历史。系统剪贴板和已发给其他用户的副本不受影响。
- **登出**：撤销当前设备的凭证，释放设备名。

服务端默认每个账号保留最近 20 条，最长 7 天。文本上限为 1 MiB，图片和文件各限 16 MiB。PNG/JPEG 按图片处理，最多 4000 万像素；其他文件（含 GIF、HEIC）保留原名和原始内容，只在下载或分享时获取，不写入系统剪贴板。

## 项目文档

- [设计约定](PROJECT_PLAN.md) · [同步协议](docs/protocol.md) · [部署与管理](docs/deployment.md)
- [开发与联调](docs/development.md) · [打包与上架](docs/release.md) · [验收清单](docs/validation.md)
- [鸿蒙隐私政策（HTML 源文件）](clients/harmony/entry/src/main/resources/rawfile/privacy-policy/index.html) · [Privacy Policy](docs/privacy-policy.md)
