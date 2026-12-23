import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/windows.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

class WindowsHotspotSession {
  final String ssid;
  final String password;
  final String? hotspotIp;
  final bool transparentVpn;
  final int clientCount;
  final int maxClients;
  final String? routingNote;

  const WindowsHotspotSession({
    required this.ssid,
    required this.password,
    required this.hotspotIp,
    required this.transparentVpn,
    required this.clientCount,
    required this.maxClients,
    this.routingNote,
  });

  WindowsHotspotSession copyWith({
    int? clientCount,
    int? maxClients,
    String? hotspotIp,
    bool? transparentVpn,
    String? routingNote,
  }) =>
      WindowsHotspotSession(
        ssid: ssid,
        password: password,
        hotspotIp: hotspotIp ?? this.hotspotIp,
        transparentVpn: transparentVpn ?? this.transparentVpn,
        clientCount: clientCount ?? this.clientCount,
        maxClients: maxClients ?? this.maxClients,
        routingNote: routingNote ?? this.routingNote,
      );

  String get wifiQrPayload => WindowsHotspot.buildWifiQr(ssid, password);
}

class WindowsHotspotException implements Exception {
  final String message;
  const WindowsHotspotException(this.message);
  @override
  String toString() => message;
}

/// Windows 10/11 原生移动热点 + Wintun 透明 ICS 共享控制器。
/// - 使用 WinRT `NetworkOperatorTetheringManager` 直接创建真实可连接 Wi-Fi；
/// - 开启 TUN 模式时，通过管理员权限调用 `HNetCfg.HNetShare` 将 Wintun 虚拟网卡
///   透明共享给移动热点虚拟网卡，连入热点的设备无需填任何代理即可走 VPN；
/// - 停止热点或断开 VPN 时自动清除 ICS 共享并关闭热点，不破坏本机原有网络。
class WindowsHotspot {
  static final instance = WindowsHotspot();

  final session = ValueNotifier<WindowsHotspotSession?>(null);

  Timer? _pollTimer;
  int _generation = 0;
  bool _icsBoundByUs = false;
  bool _polling = false;

  /// 生成 8 位易读随机 Wi-Fi 密码（符合 WPA2 8–63 字符要求）
  static String generatePassword({int length = 8}) {
    const alphabet = '23456789abcdefghjkmnpqrstuvwxyz';
    final rng = Random.secure();
    return List.generate(length, (_) => alphabet[rng.nextInt(alphabet.length)])
        .join();
  }

  /// 校验 Wi-Fi 名称（1..32 UTF-8 字节）与 WPA2 密码（8..63 可见 ASCII）
  static String? validateCredentials(String ssid, String password) {
    final s = ssid.trim();
    if (s.isEmpty || utf8.encode(s).length > 32) {
      return 'Wi-Fi 名称不能为空，且长度不能超过 32 字节（约 10 个汉字或 32 个英文字符）。';
    }
    if (!RegExp(r'^[ -~]{8,63}$').hasMatch(password)) {
      return 'Wi-Fi 密码需为 8 至 63 位英文、数字或常见符号。';
    }
    return null;
  }

  /// 生成标准 Wi-Fi 扫码内容（iOS / Android 相机可直接识别连接）
  static String buildWifiQr(String ssid, String password) {
    String esc(String v) => v
        .replaceAll(r'\', r'\\')
        .replaceAll(';', r'\;')
        .replaceAll(',', r'\,')
        .replaceAll(':', r'\:')
        .replaceAll('"', r'\"');
    return 'WIFI:T:WPA;S:${esc(ssid)};P:${esc(password)};;';
  }

  /// 将 PowerShell 脚本编码为 `-EncodedCommand` 所需的 UTF-16LE Base64
  static String encodePowerShell(String script) {
    final units = script.codeUnits;
    final bytes = Uint8List(units.length * 2);
    for (int i = 0; i < units.length; i++) {
      bytes[i * 2] = units[i] & 0xFF;
      bytes[i * 2 + 1] = (units[i] >> 8) & 0xFF;
    }
    return base64.encode(bytes);
  }

  static String _psSingleQuote(String value) => value.replaceAll("'", "''");

  Future<ProcessResult> _runPs(String script,
      {Duration timeout = const Duration(seconds: 25)}) async {
    return Process.run(
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-EncodedCommand',
        encodePowerShell(script),
      ],
    ).timeout(timeout);
  }

  static const _winrtPreamble = r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
[void][Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime]
[void][Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime]
[void][Windows.Networking.Connectivity.NetworkInformation,Windows.Networking.Connectivity,ContentType=WindowsRuntime]
$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]
$asTaskAction = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction'
})[0]
function Await-Op($op, $resultType) {
  $task = $asTaskGeneric.MakeGenericMethod($resultType).Invoke($null, @($op))
  $task.Wait(20000) | Out-Null
  return $task.Result
}
function Await-Act($act) {
  $task = $asTaskAction.Invoke($null, @($act))
  $task.Wait(15000) | Out-Null
}
function Get-TetheringManager {
  $candidates = New-Object System.Collections.ArrayList
  $inet = [Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
  if ($inet) { [void]$candidates.Add($inet) }
  $profiles = [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles()
  foreach ($cand in $profiles) {
    if ($cand -and $cand.GetNetworkConnectivityLevel().ToString() -ne 'None') {
      [void]$candidates.Add($cand)
    }
  }
  foreach ($cand in $candidates) {
    try {
      $mgr = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($cand)
      if ($mgr) { return $mgr }
    } catch {}
  }
  throw 'NO_INTERNET_PROFILE'
}
''';

  /// 查询当前热点状态与已连设备数
  Future<({bool on, int clients, int maxClients, String? ssid})?>
      probeStatus() async {
    if (!Platform.isWindows) return null;
    try {
      final r = await _runPs('''
$_winrtPreamble
\$m = Get-TetheringManager
if (\$m.TetheringOperationalState.ToString() -eq 'On') {
  [void](Await-Op (\$m.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]))
  Start-Sleep -Milliseconds 600
}
\$cfg = \$m.GetCurrentAccessPointConfiguration()
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Write-Output ("STATE=" + \$m.TetheringOperationalState)
Write-Output ("CLIENTS=" + \$m.ClientCount)
Write-Output ("MAX=" + \$m.MaxClientCount)
Write-Output ("SSID=" + \$cfg.Ssid)
''', timeout: const Duration(seconds: 10));
      if (r.exitCode != 0) return null;
      final lines = r.stdout.toString().split(RegExp(r'\r?\n'));
      final map = <String, String>{};
      for (final line in lines) {
        final idx = line.indexOf('=');
        if (idx > 0) {
          map[line.substring(0, idx).trim()] = line.substring(idx + 1).trim();
        }
      }
      return (
        on: map['STATE'] == 'On',
        clients: int.tryParse(map['CLIENTS'] ?? '') ?? 0,
        maxClients: int.tryParse(map['MAX'] ?? '') ?? 8,
        ssid: map['SSID'],
      );
    } catch (_) {
      return null;
    }
  }

  /// 一键创建可连接的 Windows Wi-Fi 热点，并在 TUN 模式开启时自动配置免代理 VPN 路由
  Future<WindowsHotspotSession> start({
    required String ssid,
    required String password,
    required bool enableTransparentTun,
    required bool Function() connected,
  }) async {
    if (!Platform.isWindows) {
      throw const WindowsHotspotException('当前仅支持在 Windows 电脑端一键创建 Wi-Fi 热点。');
    }
    final err = validateCredentials(ssid, password);
    if (err != null) {
      throw WindowsHotspotException(err);
    }
    if (!connected()) {
      throw const WindowsHotspotException('请先连接跃连 VPN，再开启 Wi-Fi 热点。');
    }
    final cleanSsid = ssid.trim();
    final gen = ++_generation;

    final startScript = '''
$_winrtPreamble
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
\$m = Get-TetheringManager
if (\$m.TetheringOperationalState.ToString() -eq 'On') {
  [void](Await-Op (\$m.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]))
  Start-Sleep -Milliseconds 600
}
\$cfg = \$m.GetCurrentAccessPointConfiguration()
\$cfg.Ssid = '${_psSingleQuote(cleanSsid)}'
\$cfg.Passphrase = '${_psSingleQuote(password)}'
Await-Act (\$m.ConfigureAccessPointAsync(\$cfg))
\$res = Await-Op (\$m.StartTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
if (\$res.Status.ToString() -ne 'Success' -and \$m.TetheringOperationalState.ToString() -ne 'On') {
  throw ('START_FAILED:' + \$res.Status.ToString() + ':' + \$res.AdditionalErrorMessage)
}
Start-Sleep -Milliseconds 1200
\$apIp = ''
for (\$i = 0; \$i -lt 8; \$i++) {
  \$ad = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { \$_.InterfaceDescription -like '*Wi-Fi Direct Virtual*' -and \$_.Status -eq 'Up' } | Select-Object -First 1
  if (\$ad) {
    \$ipObj = Get-NetIPAddress -InterfaceIndex \$ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
    if (\$ipObj -and \$ipObj.IPAddress) { \$apIp = \$ipObj.IPAddress; break }
  }
  Start-Sleep -Milliseconds 500
}
Write-Output ("STATE=" + \$m.TetheringOperationalState)
Write-Output ("CLIENTS=" + \$m.ClientCount)
Write-Output ("MAX=" + \$m.MaxClientCount)
Write-Output ("AP_IP=" + \$apIp)
''';

    final res = await _runPs(startScript, timeout: const Duration(seconds: 30));
    if (gen != _generation || !connected()) {
      unawaited(stop());
      throw const WindowsHotspotException('VPN 连接状态已变化，请重试。');
    }
    if (res.exitCode != 0) {
      final raw = '${res.stderr}\n${res.stdout}';
      if (raw.contains('NO_INTERNET_PROFILE')) {
        throw const WindowsHotspotException('未检测到可用的本机上网网卡，请确认电脑已联网。');
      }
      if (raw.contains('WiFiDeviceOff') || raw.contains('Bluetooth')) {
        throw const WindowsHotspotException('请先打开电脑的 Wi-Fi 无线开关后再开启热点。');
      }
      throw const WindowsHotspotException(
          '创建 Windows 移动热点失败，请确认电脑配有无线网卡且未禁用「移动热点」服务。');
    }

    final map = <String, String>{};
    for (final line in res.stdout.toString().split(RegExp(r'\r?\n'))) {
      final idx = line.indexOf('=');
      if (idx > 0) {
        map[line.substring(0, idx).trim()] = line.substring(idx + 1).trim();
      }
    }
    final apIp = (map['AP_IP'] ?? '').isNotEmpty ? map['AP_IP'] : '192.168.137.1';
    final clients = int.tryParse(map['CLIENTS'] ?? '') ?? 0;
    final maxClients = int.tryParse(map['MAX'] ?? '') ?? 8;

    bool transparentOk = false;
    String? routingNote;
    if (enableTransparentTun) {
      final ics = await _applyTunIcs(enable: true);
      if (ics == 'OK') {
        transparentOk = true;
        _icsBoundByUs = true;
      } else if (ics == 'NO_TUN') {
        routingNote = '未检测到 TUN 虚拟网卡，当前热点需配合下方代理端口使用。';
      } else if (ics == 'DENIED') {
        routingNote = '未授予管理员权限，热点已发但未绑定免代理转发（可点击重试或配合下方代理）。';
      } else {
        routingNote = '免代理转发未生效（$ics），当前热点可配合下方代理端口使用。';
      }
    } else {
      routingNote = '未开启 TUN 模式：Wi-Fi 热点已发出，开启 TUN 模式后可免填代理直接翻墙。';
    }

    final active = WindowsHotspotSession(
      ssid: cleanSsid,
      password: password,
      hotspotIp: apIp,
      transparentVpn: transparentOk,
      clientCount: clients,
      maxClients: maxClients,
      routingNote: routingNote,
    );
    session.value = active;

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (gen != _generation) return;
      if (!connected()) {
        unawaited(stop(allowElevation: false));
        return;
      }
      if (_polling) return;
      _polling = true;
      unawaited(() async {
        try {
          final st = await probeStatus();
          if (gen != _generation) return;
          if (st != null && !st.on) {
            await stop();
            return;
          }
          if (st != null && session.value != null) {
            session.value = session.value!.copyWith(
              clientCount: st.clients,
              maxClients: st.maxClients,
            );
          }
        } finally {
          _polling = false;
        }
      }());
    });
    return active;
  }

  /// 通过管理员权限把 Wintun 虚拟网卡与 Windows 移动热点虚拟网卡绑定 ICS（或卸载恢复）
  Future<String> _applyTunIcs({
    required bool enable,
    bool allowElevation = true,
  }) async {
    final tempDir = await appPath.tempPath;
    final token =
        '${DateTime.now().millisecondsSinceEpoch}_${Random.secure().nextInt(99999)}';
    final psFile = File(p.join(tempDir, 'yl_ics_$token.ps1'));
    final outFile = File(p.join(tempDir, 'yl_ics_$token.txt'));
    final outPathEsc = _psSingleQuote(outFile.path);
    final script = enable
        ? '''
\$ErrorActionPreference = 'Stop'
\$out = '$outPathEsc'
try {
  \$tun = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
    (\$_.InterfaceDescription -like '*Wintun*' -or \$_.Name -eq 'Cloud' -or \$_.Name -eq 'FlClash') -and \$_.Status -eq 'Up'
  } | Select-Object -First 1
  if (-not \$tun) { Set-Content -LiteralPath \$out -Value 'NO_TUN' -Encoding ascii; exit 0 }
  \$ap = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
    \$_.InterfaceDescription -like '*Wi-Fi Direct Virtual*' -and \$_.Status -eq 'Up'
  } | Select-Object -First 1
  if (-not \$ap) { Set-Content -LiteralPath \$out -Value 'NO_AP' -Encoding ascii; exit 0 }

  \$mgr = New-Object -ComObject HNetCfg.HNetShare
  \$tunCfg = \$null
  \$apCfg = \$null
  foreach (\$c in \$mgr.EnumEveryConnection) {
    \$props = \$mgr.NetConnectionProps(\$c)
    \$cfg = \$mgr.INetSharingConfigurationForINetConnection(\$c)
    if (\$props.Guid -eq \$tun.InterfaceGuid) { \$tunCfg = \$cfg }
    elseif (\$props.Guid -eq \$ap.InterfaceGuid) { \$apCfg = \$cfg }
    if (\$cfg.SharingEnabled) {
      try { \$cfg.DisableSharing() } catch {}
    }
  }
  if (-not \$tunCfg) { Set-Content -LiteralPath \$out -Value 'NO_TUN_ICS' -Encoding ascii; exit 0 }
  if (-not \$apCfg) { Set-Content -LiteralPath \$out -Value 'NO_AP_ICS' -Encoding ascii; exit 0 }
  \$tunCfg.EnableSharing(0)
  \$apCfg.EnableSharing(1)
  try { Set-NetIPInterface -InterfaceIndex \$tun.ifIndex -Forwarding Enabled -ErrorAction SilentlyContinue } catch {}
  try { Set-NetIPInterface -InterfaceIndex \$ap.ifIndex -Forwarding Enabled -ErrorAction SilentlyContinue } catch {}
  Set-Content -LiteralPath \$out -Value 'OK' -Encoding ascii
} catch {
  Set-Content -LiteralPath \$out -Value ('ERR:' + \$_.Exception.Message) -Encoding utf8
}
'''
        : '''
\$ErrorActionPreference = 'SilentlyContinue'
\$out = '$outPathEsc'
try {
  \$mgr = New-Object -ComObject HNetCfg.HNetShare
  foreach (\$c in \$mgr.EnumEveryConnection) {
    \$props = \$mgr.NetConnectionProps(\$c)
    \$cfg = \$mgr.INetSharingConfigurationForINetConnection(\$c)
    if (\$cfg.SharingEnabled -and (
      \$props.DeviceName -like '*Wintun*' -or
      \$props.DeviceName -like '*Wi-Fi Direct Virtual*' -or
      \$props.Name -eq 'Cloud'
    )) {
      try { \$cfg.DisableSharing() } catch {}
    }
  }
  Set-Content -LiteralPath \$out -Value 'OK' -Encoding ascii
} catch {
  Set-Content -LiteralPath \$out -Value 'ERR' -Encoding ascii
}
''';

    try {
      // UTF-8 with BOM，确保 PowerShell 5.1 正确读取路径中的中文字符
      await psFile.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(script)],
          flush: true);
      final isAdminCheck = await _runPs(
        r'([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)',
        timeout: const Duration(seconds: 6),
      );
      final alreadyAdmin =
          isAdminCheck.stdout.toString().trim().toLowerCase() == 'true';

      if (alreadyAdmin) {
        await Process.run('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          psFile.path,
        ]).timeout(const Duration(seconds: 20));
      } else {
        if (!allowElevation) return 'SKIP_ELEVATION';
        final ok = windows?.runas(
              'powershell.exe',
              '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "${psFile.path}"',
            ) ??
            false;
        if (!ok) return 'DENIED';
        for (int i = 0; i < 80; i++) {
          if (await outFile.exists()) break;
          await Future.delayed(const Duration(milliseconds: 250));
        }
      }
      if (await outFile.exists()) {
        return (await outFile.readAsString()).trim();
      }
      return 'TIMEOUT';
    } catch (_) {
      return 'ERR';
    } finally {
      try {
        if (await psFile.exists()) await psFile.delete();
      } catch (_) {}
      try {
        if (await outFile.exists()) await outFile.delete();
      } catch (_) {}
    }
  }

  /// 停止 Windows 移动热点并还原 ICS 共享状态
  Future<void> stop({bool allowElevation = true}) async {
    ++_generation;
    _pollTimer?.cancel();
    _pollTimer = null;
    final hadSession = session.value != null;
    final hadIcs = _icsBoundByUs;
    _icsBoundByUs = false;
    session.value = null;

    if (!Platform.isWindows || (!hadSession && !hadIcs)) return;

    if (hadIcs) {
      await _applyTunIcs(enable: false, allowElevation: allowElevation);
    }
    try {
      await _runPs('''
$_winrtPreamble
\$m = Get-TetheringManager
if (\$m.TetheringOperationalState.ToString() -ne 'Off') {
  [void](Await-Op (\$m.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]))
}
''', timeout: const Duration(seconds: 15));
    } catch (_) {}
  }
}
