<div align="center">

<img src="assets/images/icon.png" width="96" height="96" alt="跃连 VPN 图标">

# 跃连 VPN

Windows、macOS 和 Android 客户端

[官网](https://cloud.ihezu.me/) · [下载](https://cloud.ihezu.me/nft/download/) · [许可证](LICENSE)

</div>

## 主要功能

- 自动选择线路，支持测速、搜索和收藏
- 极速模式智能分流，安全模式全部走线路
- 流媒体和 AI 服务可单独选择地区
- 独享住宅 IP 与自带 S5
- 扫码登录新设备
- Wi-Fi 与热点共享
- App 内购买套餐和联系客服

## 支持的系统

| 系统 | 要求 |
|---|---|
| Windows | Windows 10 及以上，64 位 |
| macOS | macOS 12 及以上，Apple 芯片与 Intel |
| Android | ARM64 手机 |

请从[官网下载页](https://cloud.ihezu.me/nft/download/)安装，页面上有每个安装包的 SHA-256 校验值。

## 从源码构建

```bash
git submodule update --init --recursive
flutter pub get
dart setup.dart android   # 或 windows、macos
```

完整步骤见[构建说明](docs/build-guide.md)，更新与签名见[客户端更新](docs/CLIENT_UPDATES.md)、[Mac 更新](docs/MAC_UPDATES.md)和[签名配置](docs/SIGNING_SETUP.md)。

## 反馈

使用中遇到问题，请在 App 或官网里联系客服。截图前请遮住密码和订阅链接。

## 开源说明

本项目以 [GPL-3.0](LICENSE) 发布，是在 FlClash 等开源项目基础上修改而来的版本。原作者、来源和修改说明见 [NOTICE.md](NOTICE.md)。
