# Cloud. VPN 跨端客户端（Android / Windows / macOS）部署与出包指南

本工程基于 **FlClash + Mihomo (Clash Meta) 内核 + XBoard SDK** 深度定制，已预配置对接 `https://cloud.ihezu.me`，完整支持你现有的 XBoard 账号登录/注册、`/opt/subproxy` 订阅、**AnyTLS**、**🤖 AI 服务**分流、**🏠 国内分流** 与 DNS 防泄露规则。

## 已完成的定制项

1. **品牌与包名**
   - 应用名：`Cloud.`
   - 包名 / Bundle ID：`me.ihezu.cloud`（与原版 FlClash 独立共存，不冲突）
   - 主题色：粉紫品牌色 `#8B7CF6`
   - 全平台图标：已替换为 `cloud.ihezu.me` 官方 3D 云朵图标（Android / Windows / macOS / 托盘）
2. **后端对接**
   - 面板配置：[assets/config/xboard.config.yaml](assets/config/xboard.config.yaml)
   - 远程主源：`https://cloud.ihezu.me/nft/app-config.json`（以后换域名、加备用地址、改客服入口，只需改服务器这个 JSON，客户端免重新发版）
   - 订阅模式：`prefer_encrypt: false`，无混淆前缀，直连标准 XBoard 订阅
3. **三端自动构建**
   - 工作流：[.github/workflows/build.yaml](.github/workflows/build.yaml)
   - 已修复原仓库的 SSH 子模块（全部改为 HTTPS）、移除自托管 Windows runner 与多余 Telegram 依赖、支持无签名 Secrets 时自动回退调试签名。

---

## 两步拿到 Android / Windows / macOS 三端安装包

### 第 1 步：把 `app-config.json` 放到香港服务器静态目录

将本工程中的 [deploy/app-config.json](deploy/app-config.json) 上传到香港服务器 `/var/www/nft/app-config.json`：

```bash
scp -o BindAddress=192.168.50.30 deploy/app-config.json yezi:/var/www/nft/app-config.json
```

验证可访问：浏览器打开 `https://cloud.ihezu.me/nft/app-config.json` 能看到 JSON 即成功。

### 第 2 步：推送到 GitHub 一键编译三端安装包

1. 在 GitHub 新建一个私有（或公开）仓库，例如 `cloud-vpn-client`。
2. 将 `Xboard-Mihomo-main` 目录内的全部文件推送到该仓库的 `main` 分支。
3. 在 GitHub 仓库页面点击 **Actions → Build Cloud VPN (Android / Windows / macOS) → Run workflow**（或推送标签 `git tag v1.0.0 && git push origin v1.0.0` 自动发布到 Releases）。
4. 等待约 10–15 分钟，即可直接下载全套安装包：
   - **Android**：`cloud-vpn-android`（`.apk`）
   - **Windows**：`cloud-vpn-windows-amd64`（`.exe` 安装包 / `.zip` 便携版）
   - **macOS**：`cloud-vpn-macos-arm64`（M 芯片 `.dmg`）与 `cloud-vpn-macos-amd64`（Intel `.dmg`）

> 如需给 Android 正式版签名，可在 GitHub 仓库 **Settings → Secrets and variables → Actions** 中添加：`KEYSTORE`（jks 文件的 base64）、`KEY_ALIAS`、`STORE_PASSWORD`、`KEY_PASSWORD`；未配置时也会自动打出可直接安装的 APK。
