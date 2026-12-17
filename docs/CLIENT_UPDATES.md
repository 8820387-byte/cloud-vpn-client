# Cloud. 四端更新与 S5 升级复核

本地源码版本为 **2.6.2+2026121701**，面向 Windows、Android、Intel Mac 和 Apple 芯片 Mac。当前交付为源码。未上传安装包或更新清单，未启用生产更新服务。旧版没有新的升级逻辑，第一次需手动安装相同应用标识和签名的新版。Android 测试签名不能代替生产签名。

## 用户使用

- 在「邀请」右上角用户菜单或「关于」里点「检查更新」。关闭自动检查不会关闭手动检查。
- Windows 和 Android 在启用自动检查且已配置更新源时，启动后约 5 秒检查一次。下载不主动断线，安装需要用户确认。Android 会先检查安装权限、包名、签名和目标构建号，系统安装器允许取消。Windows 识别安装版和便携版，便携版使用本机 PowerShell，系统策略阻止脚本时需要手动安装。
- macOS 12 及以上使用 Sparkle。默认检查间隔为一天，Intel 和 Apple 芯片使用独立清单。安装时先断开代理。普通退出不会触发升级快照。构建、Developer ID 签名、公证和 Appcast 流程见 [Mac 更新说明](MAC_UPDATES.md)。
- 四端都保留用户确认步骤，不静默强装。没有签名源时不能通过新协议更新。

## 固定出口复核

1. 使用独享加速时，请在全局模式选「🔒 我的独享」组。升级前核对当前订阅、核心实际选组、有效订单和有效入口集合，保存订单号、固定出口、分组及两端版本。升级记录只保留账号和订阅地址的 SHA-256 摘要。命中单个独享入口、规则分流或无法唯一确定独享订单时会提示重新选组。
2. 安装新版后，在自动连接、手动启动和 Android 快捷启动之前读取记录。正常登录后重新请求订单，验证账号、订阅、模式、订单、有效期、固定 IP、已验证的入口和当前选组。复核期间不开放代理端口或 TUN。
3. 代理内核通过已选 GLOBAL → 独享组 → 经核准的 Hysteria2 入口，分别向 api.ipify.org 和 checkip.amazonaws.com 发起 HTTPS 查询。至少一个有效响应须命中登记的固定 IPv4，任何有效结果不同都会阻止恢复。不会为复核向查询站发送账号、订单号、订阅地址或预期 IP。
4. 失败后保持客户端断开，保留记录，不自动切普通节点。检查网络、登录、全局模式、订阅和订单后点击「复核」或重新点击连接。明确要换线路时可在提示栏的更多菜单确认放弃复核，该操作本身不会连接。正常使用普通节点不会请求 S5 订单。
5. 老客户端手动覆盖安装时没有升级前快照，只能基于保留的独享组和当前订单复核，无法追溯旧 IP。此机制验证升级恢复时的代理出口，不能保证后续所有请求的 IP，也不会在断开时阻止其他软件直接联网。

## 构建与发布

请同时重编 Flutter、原生插件和 Go 内核。旧内核不认识 verifyS5Exit，新界面配旧内核会暂停独享恢复。源码包已包含必要的子模块源码。使用 Git 检出时先初始化子模块。项目使用 Flutter 3.32.8 和 Go 1.23，按 .github/workflows/build.yaml 准备平台工具链。依次运行 flutter pub get，在 lib/sdk/flutter_xboard_sdk 目录运行 flutter pub get 和 dart run build_runner build --delete-conflicting-outputs，回根目录重复代码生成命令，然后运行 flutter test。Windows 和 Android 的打包入口是 dart setup.dart windows --env pre 与 dart setup.dart android --env pre。正式版使用 --env stable。

| 通道 | Windows 和 Android 验签公钥 | HTTPS 更新根地址 |
| --- | --- | --- |
| pre / test | CLOUD_PRE_UPDATE_PUBKEY_HEX | CLOUD_PRE_UPDATE_BASE_URL |
| stable | CLOUD_UPDATE_PUBKEY_HEX | CLOUD_UPDATE_BASE_URL |

两项成对配置。公钥为 P-256 非压缩点十六进制，04 开头共 130 字符。根地址不含查询参数和接口后缀。正式 Android 构建在启用签名更新时要求已有正式签名配置。预览与正式版应使用各自的密钥和地址。Mac 使用自己的 Sparkle 密钥和发布流程。私钥留在独立签名环境，不放进客户端、源码包或日志。

### Windows 和 Android 更新清单

客户端 GET 根地址下的 /api/v1/check-update，附带 version、build、platform、arch、channel 和 install_type。用 HTTPS 直接返回 200 及已签名的 JSON，包下载也须直接返回成功响应。按渠道和真实构建号分发。分包 APK 的 build_number 必须等于实际 versionCode。Windows 使用 x64 或 arm64 和 portable / installer，Android 使用 arm64-v8a 等实际 ABI 和 apk。

在待发布包同一目录放 plan.json。下例为下一次测试发布的格式示例，示例地址不可直接发布。

```json
{
  "channel": "test",
  "latest_version": "2.6.3",
  "build_number": 2026121702,
  "release_notes": "测试通道升级验证",
  "artifacts": [
    {
      "file": "Cloud-Windows-x64.zip",
      "platform": "windows",
      "arch": "x64",
      "install_type": "portable",
      "download_url": "https://updates.example.org/test/Cloud-Windows-x64.zip"
    }
  ]
}
```

- Android 条目还需填写 signing_cert_sha256，为真实签名证书的 64 位小写十六进制 SHA-256。发布前独立核实包名、架构、平台签名与构建号。清单工具仅依据计划和文件计算摘要，不会替代原生签名验证。
- 执行 `dart run tool/client_manifest.dart prepare plan.json canonical.json`。工具读取本地包，计算文件长度及摘要。
- 独立签名系统对 canonical.json 原始字节做 ECDSA P-256 / SHA-256 签名，输出 64 字节的 r 和 s 拼接结果的 Base64 文本至 signature.txt。不要添加换行到待签名文件。
- 设置对应通道的公钥和根地址后执行 `dart run tool/client_manifest.dart verify canonical.json signature.txt response.json`。工具验签通过才写出响应文件，拒绝覆盖已有文件。部署时先上传安装包并验证摘要，再原子切换清单。该工具不会上传任何文件。tools/mock_update_server.dart 仅用于本机回归。

## 发布前验收

用两个递增构建号在隔离通道验证首次手装、自动提醒、关闭自动检查后手动检查、签名失败、取消安装和升级后恢复。需要在真实 Windows 安装版及便携版、Android 同签设备和两种 Mac 上验证。对有效独享订单复测正常恢复、修改出口、订单失效及断网重试。没有生效独享订单的测试账号只能验证普通线路和过期保护。
