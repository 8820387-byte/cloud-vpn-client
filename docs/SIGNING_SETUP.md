# Cloud. 四端签名与公证配置指南（GitHub Actions）

本仓库为公开仓库，GitHub Actions 标准构建机（Android / Windows / macOS Apple Silicon / macOS Intel）**完全免费使用**。所有签名私钥均保存在 **GitHub Repository Secrets**，切勿提交到仓库源码。

## 一、GitHub Secrets 清单（按平台配置）

在仓库页面进入 **Settings → Secrets and variables → Actions**：

### 1. Android（正式签名 APK）
| Secret 名称 | 说明 |
| --- | --- |
| `KEYSTORE` | 正式 `.jks` 签名文件的 Base64 字符串 |
| `KEY_ALIAS` | Keystore 别名 |
| `STORE_PASSWORD` | Keystore 密码 |
| `KEY_PASSWORD` | Key 密码 |

> 未配置时仅在预览（`pre`）构建回退 debug 签名；正式（`stable`）且开启签名更新时构建会主动拒绝回退。

### 2. Windows（Authenticode 代码签名，消除 SmartScreen 警告）
| Secret 名称 | 说明 |
| --- | --- |
| `WIN_CERT_PFX_BASE64` | 代码签名证书 `.pfx` 的 Base64 字符串 |
| `WIN_CERT_PASSWORD` | `.pfx` 导出密码 |

- **0 元方案**：不配置以上两项即可构建安装包与便携版；应用内更新仍受 ECDSA P-256 清单验签 + SHA-256 保护，仅首次下载安装时需在 SmartScreen 点「更多信息 → 仍要运行」。
- **低成本正式证书方案**：申请 **Certum Open Source Code Signing**（面向开源项目，约 €30–€60/年）或常规 OV/EV 代码签名证书，导出后配置到上述 Secrets，CI 自动给安装版 `.exe` 及便携版 `.zip` 内可执行文件加 SHA-256 签名与 DigiCert 时间戳。

### 3. macOS（Apple Silicon + Intel 签名与苹果官方公证）
| Secret 名称 | 说明 |
| --- | --- |
| `MACOS_CERT_P12_BASE64` | `Developer ID Application` 证书 `.p12` 的 Base64 字符串 |
| `MACOS_CERT_PASSWORD` | `.p12` 导出密码 |
| `MACOS_SIGN_IDENTITY` | 证书完整名称，如 `Developer ID Application: Your Name (TEAMID)` |
| `APPLE_ID` | Apple 开发者账号邮箱（用于 `notarytool` 公证） |
| `APPLE_APP_PASSWORD` | Apple ID 专用密码（App-Specific Password） |
| `APPLE_TEAM_ID` | 10 位 Apple Developer Team ID |

- **0 元方案**：不配置 Apple 证书时，CI 自动对 `Cloud.app` 做 **Ad-hoc 自签名**（避免 Apple Silicon 报「文件已损坏」），同时产出 `.dmg` 与 `.zip`。用户拖入「应用程序」后在终端执行 `xattr -cr /Applications/Cloud.app` 即可打开。
- **零弹窗正式方案**：开通 **Apple Developer Program（$99/年）** 并配置上述 6 个 Secrets，CI 自动完成 Hardened Runtime 签名、苹果官方公证与装订（staple），用户双击 `.dmg` 直接安装且 Sparkle 全自动无缝更新。

---

## 二、GitHub Variables 清单（应用内自动更新公钥与地址，仅公开信息）

在 **Settings → Secrets and variables → Actions → Variables** 配置（均为公开信息，不含私钥）：

| Variable 名称 | 说明 |
| --- | --- |
| `CLOUD_UPDATE_PUBKEY_HEX` | Windows/Android 正式更新清单 ECDSA P-256 公钥（130 位 hex） |
| `CLOUD_UPDATE_BASE_URL` | Windows/Android 正式更新根地址（HTTPS） |
| `CLOUD_PRE_UPDATE_PUBKEY_HEX` | Windows/Android 预览通道公钥 |
| `CLOUD_PRE_UPDATE_BASE_URL` | Windows/Android 预览通道更新根地址 |
| `CLOUD_MAC_UPDATE_PUBLIC_KEY` | macOS Sparkle 正式通道 EdDSA 公钥（Base64） |
| `CLOUD_MAC_UPDATE_BASE_URL` | macOS Sparkle 正式通道更新根地址 |
| `CLOUD_MAC_PRE_UPDATE_PUBLIC_KEY` | macOS Sparkle 预览通道 EdDSA 公钥 |
| `CLOUD_MAC_PRE_UPDATE_BASE_URL` | macOS Sparkle 预览通道更新根地址 |
