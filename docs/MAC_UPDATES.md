# Cloud. Mac 本地构建与在线更新

交付基线为 `9dae6cf`。Mac 新版采用 [Sparkle 2.11.0](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0)，部署目标为 macOS 12 及以上。保留旧版 Intel DMG 中实测的应用标识 `com.follow.clash`。旧包是 `2.6.1+2025091115`，没有 Sparkle，首次需手动将带更新配置的 Cloud.app 安装到“应用程序”。不要覆盖其他使用同一标识符的应用。

新版可以从 Mac 托盘、邀请页右上角用户菜单或“关于”手动检查更新。用户菜单中的自动检查开关同步给 Sparkle，默认检查间隔为一天。关闭定时检查后仍可手动检查。下载与安装由用户确认。连接中选择安装时会暂缓，先断开再试。主动退出会等待网络设置恢复和内核结束。

## 先在 Mac 构建

1. 使用一份新的源码目录，路径尽量不含空格。压缩包已经包含三个子模块的源码。若使用 Git 克隆，需初始化子模块。准备 Flutter 3.32.8、Xcode 命令行工具、CocoaPods、Go 1.23 和 Python 3。不要将本机 Windows 的构建目录复制到 Mac。
2. 下载 [Sparkle 官方发布包](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0) 并定位其 `bin` 目录。先在签名 Mac 上用 `generate_keys -p` 查看是否有预期的公钥。只在首次创建独立签名身份时按[官方说明](https://sparkle-project.org/documentation/)使用 `generate_keys`。后续版本沿用原身份。构建工具仅读取公钥。保管好钥匙串中的私钥，勿上传到网站或源码库。
3. 以下命令在 Mac 的工程根目录执行。把工具路径与示例 HTTPS 地址改成自己控制的测试环境。这里的版本号仅供首次测试，未发布。预发布与正式环境使用不同的目录和签名身份。Intel 在对应 Mac 上将 `arm64` 改为 `amd64`。

```sh
SPARKLE_BIN="$HOME/Downloads/Sparkle-2.11.0/bin"
python3 tool/build_macos_local.py \
  --bin "$SPARKLE_BIN" --arch arm64 --channel pre \
  --version 2.6.2+2026121701 \
  --base-url https://example.org/cloud-preview/macos
```

脚本在这份副本中生成代码，编译内核和 Flutter 运行器，检查成品的标识、版本、更新公钥、地址、架构及框架。输出在 `build/macos/Build/Products/Release/Cloud.app`。版本参数只影响本次 Mac 构建，不修改 Windows 或 Android 的版本。换架构前单独保存第一份成品，建议分别使用不同目录。

`dart setup.dart macos --arch arm64 --env stable` 也可使用原 DMG 流程。该流程仍读取 pubspec 版本，发新版前必须递增版本和构建号。正式配置读取 `CLOUD_MAC_UPDATE_PUBLIC_KEY` 与 `CLOUD_MAC_UPDATE_BASE_URL`，测试配置读取 `CLOUD_MAC_PRE_UPDATE_PUBLIC_KEY` 与 `CLOUD_MAC_PRE_UPDATE_BASE_URL`。两个字段都为空时生成关闭更新的开发包，单项缺失或无效时构建失败。更新配置写入已忽略的 `CloudUpdates.generated.xcconfig`。从 Xcode 手动构建前确认没有复用旧配置。

## 创建下一版更新包

使用同一条通道和同一签名身份构建第二版，例如 `2.6.3+2026121702`。完成 Developer ID 签名、公证和装订后再运行以下命令。签名必须覆盖嵌套框架和内核。脚本不会创建 Apple 证书、申请公证、修改线上文件或上传安装包。

```sh
python3 tool/macos_release.py \
  --app build/macos/Build/Products/Release/Cloud.app \
  --bin "$SPARKLE_BIN" --previous-build 2026121701 \
  --output dist/updates/2026121702/arm64
```

工具会检查旧版标识、递增的 CFBundleVersion、主程序与内核架构、签名、Gatekeeper 和公钥，调用官方工具生成 ZIP 与签名的 appcast.xml，再校验两份签名和文件长度。为每个架构指定新的空输出目录。测试时在独立站点先放 ZIP，最后放原样的 appcast.xml，禁止改写或压缩 XML 内容。路径是构建时指定的 HTTPS 基址后接以下目录。

| 类型 | 更新清单 | 示例完整包 |
| --- | --- | --- |
| Apple Silicon | `arm64/appcast.xml` | `arm64/Cloud-2026121702-arm64.zip` |
| Intel | `amd64/appcast.xml` | `amd64/Cloud-2026121702-amd64.zip` |

## 验收边界

- 本地运行 `flutter test` 和 `python3 -B -m unittest discover -s tool -p 'test_*macos*.py'`。Python 测试模拟 macOS 原生命令。Windows 下的 Swift 语法检查不等同于 Xcode 编译。
- 两台 Mac 分别从已安装的第一版检查第二版，确认只能得到相同架构的包，断线重试、篡改、降级及取消时保留旧应用。新版本重启后检查原登录、节点和 S5 固定出口。只使用测试账号。
- 线上发布前核对两个架构的历史标识和签名团队。旧安装包只复核了 Intel 版。当前没有为官网开启更新地址，也没有将任何包上传。
