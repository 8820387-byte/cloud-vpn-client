import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/common/windows.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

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

/// Windows 10/11 原生移动热点 + 跃连 VPN 网卡共享控制器。
/// - 使用 WinRT `NetworkOperatorTetheringManager` 直接创建真实可连接 Wi-Fi；
/// - 开启 TUN 时，经管理员授权用 `HNetCfg.HNetShare` 把 VPN 网卡共享给热点网卡，
///   连入热点的设备无需填写代理；
/// - 停止时撤销本 App 建立的共享，恢复用户原来的共享和热点名称。自动断开时
///   没有管理员权限，会记下待还原项（[restorePending]），由用户点一下还原。
class WindowsHotspot {
  static final instance = WindowsHotspot();

  final session = ValueNotifier<WindowsHotspotSession?>(null);

  /// 共享设置还没有还原，需要用户确认一次管理员权限。
  final restorePending = ValueNotifier<bool>(false);

  static const _icsKey = 'windows_hotspot_ics_restore';

  Timer? _pollTimer;
  int _generation = 0;
  bool _polling = false;
  bool _starting = false;
  bool _tetherByUs = false;
  ({String ssid, String password})? _userAp;

  /// null 表示没有待还原项；空字符串表示只需撤销本 App 的共享。
  Future<String?> _savedIcs() async =>
      (await SharedPreferences.getInstance()).getString(_icsKey);

  Future<void> _saveIcs(String? value) async {
    final store = await SharedPreferences.getInstance();
    if (value == null) {
      await store.remove(_icsKey);
    } else {
      await store.setString(_icsKey, value);
    }
  }

  /// 打开共享页时调用：上次没来得及还原的，提示用户处理。
  Future<void> loadPending() async {
    if (!Platform.isWindows || session.value != null || _starting) return;
    restorePending.value = await _savedIcs() != null;
  }

  Future<bool> restoreSharing() => _restoreIcs(allowElevation: true);

  Future<bool> _restoreIcs({required bool allowElevation}) async {
    final saved = await _savedIcs();
    if (saved == null) {
      restorePending.value = false;
      return true;
    }
    final result = await _runIcs(buildIcsDisableScript(saved),
        allowElevation: allowElevation);
    final ok = result == 'OK';
    if (ok) await _saveIcs(null);
    restorePending.value = !ok;
    return ok;
  }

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

  /// 任意文字安全放进脚本。PowerShell 会把 ‘ ’ 等弯引号也当成引号，
  /// 所以不拼接原文，只传 Base64。
  static String psText(String value) =>
      '([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('
      "'${base64.encode(utf8.encode(value))}')))";

  static String get _powershell => p.join(
      Platform.environment['SystemRoot'] ?? r'C:\Windows',
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe');

  Future<ProcessResult> _runPs(String script,
      {Duration timeout = const Duration(seconds: 25)}) async {
    return Process.run(
      _powershell,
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

  static Map<String, String> _pairs(Object? output) {
    final map = <String, String>{};
    for (final line in output.toString().split(RegExp(r'\r?\n'))) {
      final idx = line.indexOf('=');
      if (idx > 0) {
        map[line.substring(0, idx).trim()] = line.substring(idx + 1).trim();
      }
    }
    return map;
  }

  static String? _decode(String? value) {
    if (value == null || value.isEmpty) return null;
    try {
      return utf8.decode(base64.decode(value));
    } catch (_) {
      return null;
    }
  }

  /// 只读取状态，绝不能改动热点：它会在热点运行期间反复执行。
  @visibleForTesting
  static const probeScript = '$_winrtPreamble'
      r'''
$m = Get-TetheringManager
Write-Output ("STATE=" + $m.TetheringOperationalState)
Write-Output ("CLIENTS=" + $m.ClientCount)
Write-Output ("MAX=" + $m.MaxClientCount)
''';

  /// 查询当前热点状态与已连设备数
  Future<({bool on, int clients, int maxClients})?> probeStatus() async {
    if (!Platform.isWindows) return null;
    try {
      final r =
          await _runPs(probeScript, timeout: const Duration(seconds: 10));
      if (r.exitCode != 0) return null;
      final map = _pairs(r.stdout);
      return (
        on: map['STATE'] == 'On',
        clients: int.tryParse(map['CLIENTS'] ?? '') ?? 0,
        maxClients: int.tryParse(map['MAX'] ?? '') ?? 8,
      );
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static String buildStartScript(String ssid, String password) =>
      '$_winrtPreamble\n'
      '\$newSsid = ${psText(ssid)}\n'
      '\$newPass = ${psText(password)}\n'
      r'''
function To-B64($v) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]$v)) }
$m = Get-TetheringManager
if ($m.TetheringOperationalState.ToString() -eq 'On') {
  [void](Await-Op ($m.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]))
  Start-Sleep -Milliseconds 600
}
$cfg = $m.GetCurrentAccessPointConfiguration()
Write-Output ("OLD_SSID=" + (To-B64 $cfg.Ssid))
Write-Output ("OLD_PASS=" + (To-B64 $cfg.Passphrase))
$cfg.Ssid = $newSsid
$cfg.Passphrase = $newPass
Await-Act ($m.ConfigureAccessPointAsync($cfg))
$res = Await-Op ($m.StartTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
if ($res.Status.ToString() -ne 'Success' -and $m.TetheringOperationalState.ToString() -ne 'On') {
  throw ('START_FAILED:' + $res.Status.ToString() + ':' + $res.AdditionalErrorMessage)
}
Start-Sleep -Milliseconds 1200
$apIp = ''
for ($i = 0; $i -lt 8; $i++) {
  $ad = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -like '*Wi-Fi Direct Virtual*' -and $_.Status -eq 'Up' } | Select-Object -First 1
  if ($ad) {
    $ipObj = Get-NetIPAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($ipObj -and $ipObj.IPAddress) { $apIp = $ipObj.IPAddress; break }
  }
  Start-Sleep -Milliseconds 500
}
Write-Output ("STATE=" + $m.TetheringOperationalState)
Write-Output ("CLIENTS=" + $m.ClientCount)
Write-Output ("MAX=" + $m.MaxClientCount)
Write-Output ("AP_IP=" + $apIp)
''';

  /// 关闭热点；给出名称和密码时，顺便恢复用户原来的热点配置。
  @visibleForTesting
  static String buildStopScript(String? ssid, String? password) =>
      '$_winrtPreamble'
      r'''
$m = Get-TetheringManager
if ($m.TetheringOperationalState.ToString() -ne 'Off') {
  [void](Await-Op ($m.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]))
}
'''
      '${ssid == null || password == null ? '' : '\$cfg = \$m.GetCurrentAccessPointConfiguration()\n'
          '\$cfg.Ssid = ${psText(ssid)}\n'
          '\$cfg.Passphrase = ${psText(password)}\n'
          'Await-Act (\$m.ConfigureAccessPointAsync(\$cfg))\n'}';

  /// 一键创建可连接的 Windows Wi-Fi 热点，并在 TUN 开启时让热点设备直接走 VPN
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
    if (err != null) throw WindowsHotspotException(err);
    if (!connected()) {
      throw const WindowsHotspotException('请先连接跃连 VPN，再开启 Wi-Fi 热点。');
    }
    if (_starting) {
      throw const WindowsHotspotException('热点正在开启，请稍候。');
    }
    _starting = true;
    try {
      return await _start(
          ssid.trim(), password, enableTransparentTun, connected);
    } finally {
      _starting = false;
    }
  }

  Future<WindowsHotspotSession> _start(
    String cleanSsid,
    String password,
    bool enableTransparentTun,
    bool Function() connected,
  ) async {
    final gen = ++_generation;

    // 启动过程中热点随时可能已经打开。中途断开 VPN 或点了关闭，都由这里收尾。
    Future<Never> abort(String message) async {
      _tetherByUs = true;
      await stop();
      throw WindowsHotspotException(message);
    }

    Future<void> ensureCurrent() async {
      if (gen != _generation || !connected()) {
        await abort('VPN 连接状态已变化，请重试。');
      }
    }

    _tetherByUs = true;
    final ProcessResult res;
    try {
      res = await _runPs(buildStartScript(cleanSsid, password),
          timeout: const Duration(seconds: 30));
    } catch (_) {
      await abort('创建热点超时，请重试。');
    }
    final map = _pairs(res.stdout);
    final oldSsid = _decode(map['OLD_SSID']);
    final oldPass = _decode(map['OLD_PASS']);
    if (oldSsid != null && oldPass != null && oldSsid != cleanSsid) {
      _userAp ??= (ssid: oldSsid, password: oldPass);
    }
    await ensureCurrent();
    if (res.exitCode != 0) {
      final raw = '${res.stderr}\n${res.stdout}';
      await abort(raw.contains('NO_INTERNET_PROFILE')
          ? '未检测到可用的本机上网网卡，请确认电脑已联网。'
          : raw.contains('WiFiDeviceOff') || raw.contains('Bluetooth')
              ? '请先打开电脑的 Wi-Fi 无线开关后再开启热点。'
              : '创建 Windows 移动热点失败，请确认电脑配有无线网卡且未禁用「移动热点」服务。');
    }

    final apIp =
        (map['AP_IP'] ?? '').isNotEmpty ? map['AP_IP'] : '192.168.137.1';

    bool transparentOk = false;
    String? routingNote;
    if (enableTransparentTun) {
      final earlier = await _savedIcs();
      final ics = await _runIcs(icsEnableScript);
      if (ics.startsWith('OK|')) {
        transparentOk = true;
        // 更早一次还没还原的记录才是用户原来的设置，优先保留。
        await _saveIcs(
            earlier == null || earlier.isEmpty ? ics.substring(3) : earlier);
        restorePending.value = false;
      } else if (ics == 'NO_TUN') {
        routingNote = '没有检测到跃连 VPN 网卡，热点设备还不会经过 VPN。请使用下方「手动共享」。';
      } else if (ics == 'DENIED') {
        routingNote =
            '没有获得管理员权限，热点设备还不会经过 VPN。请关闭热点后重新开启并点「是」，或使用下方「手动共享」。';
      } else {
        routingNote = '热点能连，但热点设备还不会经过 VPN。请重新开启热点，或使用下方「手动共享」。';
      }
    } else {
      routingNote =
          '热点能连，但热点设备还不会经过 VPN。请先在首页打开「接管全部应用流量」，再重新开启热点。';
    }
    await ensureCurrent();

    final active = WindowsHotspotSession(
      ssid: cleanSsid,
      password: password,
      hotspotIp: apIp,
      transparentVpn: transparentOk,
      clientCount: int.tryParse(map['CLIENTS'] ?? '') ?? 0,
      maxClients: int.tryParse(map['MAX'] ?? '') ?? 8,
      routingNote: routingNote,
    );
    session.value = active;

    _pollTimer?.cancel();
    var ticks = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (gen != _generation) return;
      if (!connected()) {
        unawaited(stop(allowElevation: false));
        return;
      }
      // VPN 断线每 5 秒检查一次；查询系统热点较耗资源，每 15 秒一次。
      if (++ticks % 3 != 0 || _polling) return;
      _polling = true;
      unawaited(() async {
        try {
          final st = await probeStatus();
          if (gen != _generation || st == null) return;
          if (!st.on) {
            await stop(allowElevation: false);
            return;
          }
          session.value = session.value?.copyWith(
            clientCount: st.clients,
            maxClients: st.maxClients,
          );
        } finally {
          _polling = false;
        }
      }());
    });
    return active;
  }

  /// 按名称找本 App 的网卡，避免误用其他 VPN 软件的虚拟网卡。
  static const _icsAdapters = r'''
$tun = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and ($_.Name -eq 'Cloud' -or $_.Name -eq 'FlClash') } | Select-Object -First 1
$ap = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -like '*Wi-Fi Direct Virtual*' -and $_.Status -eq 'Up' } | Select-Object -First 1
$mgr = New-Object -ComObject HNetCfg.HNetShare
''';

  /// 结果为 `OK|网卡GUID,类型;…`，竖线后是用户原来就开着的共享，停止时恢复。
  @visibleForTesting
  static const icsEnableScript = '$_icsAdapters'
      r'''
if (-not $tun) { return 'NO_TUN' }
if (-not $ap) { return 'NO_AP' }
$tunCfg = $null; $apCfg = $null; $on = @()
foreach ($c in $mgr.EnumEveryConnection) {
  $props = $mgr.NetConnectionProps($c)
  $cfg = $mgr.INetSharingConfigurationForINetConnection($c)
  if ($props.Guid -eq $tun.InterfaceGuid) { $tunCfg = $cfg }
  elseif ($props.Guid -eq $ap.InterfaceGuid) { $apCfg = $cfg }
  if ($cfg.SharingEnabled) { $on += [pscustomobject]@{ Guid = $props.Guid; Kind = [int]$cfg.SharingConnectionType; Cfg = $cfg } }
}
if (-not $tunCfg) { return 'NO_TUN_ICS' }
if (-not $apCfg) { return 'NO_AP_ICS' }
$ours = @($tun.InterfaceGuid, $ap.InterfaceGuid)
$saved = ''
if (-not ($on | Where-Object { $ours -contains $_.Guid })) {
  $saved = @($on | ForEach-Object { $_.Guid + ',' + $_.Kind }) -join ';'
}
try {
  foreach ($x in $on) { [void]$x.Cfg.DisableSharing() }
  [void]$tunCfg.EnableSharing(0)
  [void]$apCfg.EnableSharing(1)
} catch {
  try { [void]$tunCfg.DisableSharing() } catch {}
  try { [void]$apCfg.DisableSharing() } catch {}
  if ($saved) { foreach ($x in $on) { try { [void]$x.Cfg.EnableSharing($x.Kind) } catch {} } }
  return 'ERR'
}
foreach ($i in @($tun.ifIndex, $ap.ifIndex)) {
  try { Set-NetIPInterface -InterfaceIndex $i -Forwarding Enabled -ErrorAction SilentlyContinue } catch {}
}
return 'OK|' + $saved
''';

  /// [saved] 来自 [icsEnableScript]；格式不对的条目直接忽略。
  @visibleForTesting
  static String buildIcsDisableScript(String saved) {
    final entry = RegExp(r'^\{[0-9A-Fa-f-]{36}\},[01]$');
    final back = saved.split(';').where(entry.hasMatch).join(';');
    return "\$back = '$back'\n$_icsAdapters"
        r'''
$all = @{}
foreach ($c in $mgr.EnumEveryConnection) {
  $props = $mgr.NetConnectionProps($c)
  $cfg = $mgr.INetSharingConfigurationForINetConnection($c)
  $all[$props.Guid] = $cfg
  if ($cfg.SharingEnabled -and ($props.Name -eq 'Cloud' -or $props.Name -eq 'FlClash' -or $props.DeviceName -like '*Wi-Fi Direct Virtual*')) {
    [void]$cfg.DisableSharing()
  }
}
if ($back) {
  foreach ($item in $back.Split(';')) {
    $guid, $kind = $item.Split(',')
    if ($all.ContainsKey($guid) -and -not $all[$guid].SharingEnabled) { [void]$all[$guid].EnableSharing([int]$kind) }
  }
}
return 'OK'
''';
  }

  @visibleForTesting
  static String wrapIcsScript(String body, String outPath) =>
      "\$ErrorActionPreference = 'Stop'\n"
      'function Invoke-Share {\n$body\n}\n'
      "try { \$r = Invoke-Share } catch { \$r = 'ERR' }\n"
      '[IO.File]::WriteAllText(${psText(outPath)}, [string]\$r)\n';

  /// 以管理员权限运行共享脚本。脚本随命令行传入而不写成文件，
  /// 其他程序没有机会在提权前替换它。
  Future<String> _runIcs(String body, {bool allowElevation = true}) async {
    final rng = Random.secure();
    final token =
        List.generate(16, (_) => rng.nextInt(16).toRadixString(16)).join();
    final outFile =
        File(p.join(Directory.systemTemp.path, 'yl_ics_$token.txt'));
    final script = wrapIcsScript(body, outFile.path);
    try {
      final admin = await _runPs(
        r'([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)',
        timeout: const Duration(seconds: 6),
      );
      if (admin.stdout.toString().trim().toLowerCase() == 'true') {
        await _runPs(script, timeout: const Duration(seconds: 20));
      } else {
        if (!allowElevation) return 'SKIP_ELEVATION';
        final ok = windows?.runas(
              _powershell,
              '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -EncodedCommand ${encodePowerShell(script)}',
            ) ??
            false;
        if (!ok) return 'DENIED';
      }
      for (var i = 0; i < 80; i++) {
        if (await outFile.exists()) {
          final text = (await outFile.readAsString()).trim();
          if (text.isNotEmpty) return text;
        }
        await Future.delayed(const Duration(milliseconds: 250));
      }
      return 'TIMEOUT';
    } catch (_) {
      return 'ERR';
    } finally {
      try {
        if (await outFile.exists()) await outFile.delete();
      } catch (_) {}
    }
  }

  /// 停止热点并还原系统设置。返回 false 表示共享设置还需要用户点一次还原。
  Future<bool> stop({bool allowElevation = true}) async {
    ++_generation;
    _pollTimer?.cancel();
    _pollTimer = null;
    final hadTether = _tetherByUs;
    _tetherByUs = false;
    session.value = null;
    // 只处理本次开的热点；上次遗留的由共享页提示，不在断线时打扰用户。
    if (!Platform.isWindows || !hadTether) return true;

    final restored = await _restoreIcs(allowElevation: allowElevation);
    final ap = _userAp;
    _userAp = null;
    try {
      await _runPs(buildStopScript(ap?.ssid, ap?.password),
          timeout: const Duration(seconds: 15));
    } catch (_) {}
    return restored;
  }
}
