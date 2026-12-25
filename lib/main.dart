import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/plugins/tile.dart';
import 'package:fl_clash/plugins/vpn.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/infrastructure/network/domain_racing_service.dart'; // 域名竞速服务
import 'package:fl_clash/xboard/features/update_check/services/upgrade_review.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'application.dart';
import 'clash/core.dart';
import 'clash/lib.dart';
import 'common/common.dart';
import 'common/legacy_data.dart';
import 'models/models.dart';
import 'package:fl_clash/xboard/features/remote_task/remote_task_manager.dart'; // 导入远程任务管理器

import 'package:fl_clash/xboard/sdk/xboard_sdk.dart'; // 导入域名服务

// 定义一个全局变量来持有 RemoteTaskManager 实例，方便在整个应用生命周期中访问和管理
RemoteTaskManager? remoteTaskManager;

Future<void> main() async {
  globalState.isService = false;
  WidgetsFlutterBinding.ensureInitialized(); // 确保 Flutter 绑定已初始化

  await adoptLegacyData(() => appPath.homeDirPath);

  // 首先初始化XBoard配置模块和域名服务（必须在RemoteTaskManager之前）
  await _initializeXBoardServices();

  // 初始化 RemoteTaskManager - 非阻塞模式，失败不影响应用启动
  try {
    remoteTaskManager = await RemoteTaskManager.create();
    if (remoteTaskManager != null) {
      remoteTaskManager!.initialize(); // 初始化管理器
      remoteTaskManager!.start(); // 启动 WebSocket 连接
      debugPrint('RemoteTaskManager 从配置初始化成功');
    } else {
      debugPrint('警告: RemoteTaskManager 初始化失败 - 配置中未找到 WebSocket URL，应用将继续启动但远程任务功能不可用');
    }
  } catch (e) {
    debugPrint('远程任务初始化失败，继续启动应用 (${e.runtimeType})');
    remoteTaskManager = null;
  }

  final version = await system.version;
  await clashCore.preload();
  await globalState.initApp(version);
  await android?.init();
  await window?.init(version); // 假设 window?.init(version) 是正确的调用
  HttpOverrides.global = FlClashHttpOverrides();

  // 注册 WidgetsBindingObserver 来监听应用生命周期事件
  WidgetsBinding.instance.addObserver(AppLifecycleObserver());

  runApp(ProviderScope(
    child: const Application(),
  ));
}

/// 加载安全配置（证书路径、UA、解密密钥等）
Future<void> _loadSecurityConfig() async {
  try {
    // 加载证书配置
    final certConfig = await ConfigFileLoaderHelper.getCertificateConfig();
    final certPath = certConfig['path'] as String?;
    final certEnabled = certConfig['enabled'] as bool? ?? true;
    
    if (certEnabled && certPath != null && certPath.isNotEmpty) {
      // 设置证书路径（需要添加 packages/ 前缀）
      final fullCertPath = certPath.startsWith('packages/') 
          ? certPath 
          : 'packages/$certPath';
      DomainRacingService.setCertificatePath(fullCertPath);
      debugPrint('[Main] 证书路径配置: 已加载');
    }
    
    // 其他安全配置可以在这里加载
    // 如 UA、解密密钥等
    
  } catch (e) {
    debugPrint('[Main] 加载安全配置失败（使用默认值）: ${e.runtimeType}');
  }
}

/// 初始化XBoard配置模块和域名服务
Future<void> _initializeXBoardServices() async {
  const fallbackPanelUrl = 'https://cloud.ihezu.me';
  String panelUrl = fallbackPanelUrl;

  try {
    debugPrint('[Main] 开始初始化XBoard配置模块...');

    // 1. 从配置文件加载配置（开源友好：用户只需修改 xboard.config.yaml）
    final configSettings = await ConfigFileLoader.loadFromFile();
    debugPrint('[Main] 配置文件加载成功，Provider: ${configSettings.currentProvider}');

    // 2. 加载安全配置（UA、证书、解密密钥等）
    await _loadSecurityConfig();
    debugPrint('[Main] 安全配置加载成功');

    // 3. 初始化V2配置模块（远程拉取失败时不阻塞启动）
    await XBoardConfig.initialize(settings: configSettings);
    debugPrint('[Main] XBoard配置模块初始化成功');

    final remotePanelUrl = XBoardConfig.provider.getPanelUrl();
    if (remotePanelUrl != null && remotePanelUrl.isNotEmpty) {
      panelUrl = remotePanelUrl;
    }
  } catch (e) {
    debugPrint('[Main] 远程配置初始化异常，将使用内置主面板兜底: ${e.runtimeType}');
  }

  try {
    // 4. 单次初始化 XBoard SDK，传入明确可用的 panelUrl，彻底防止启动白屏
    await XBoardClient.instance.initialize(
      configProvider: XBoardConfig.isInitialized ? XBoardConfig.provider : null,
      baseUrl: panelUrl,
      strategy: 'first',
    );
    debugPrint('[Main] XBoard SDK 初始化成功');
  } catch (e) {
    debugPrint('[Main] XBoard SDK初始化异常（继续启动界面避免白屏）: ${e.runtimeType}');
  }
}


// 创建一个 AppLifecycleObserver 类来处理应用生命周期事件
class AppLifecycleObserver extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // 当应用被完全终止时（例如，从任务管理器中划掉），释放资源
    if (state == AppLifecycleState.detached) {
      remoteTaskManager?.dispose();
      XBoardSDK.dispose(); // 释放SDK资源
      debugPrint('应用生命周期状态改变: $state, 所有服务资源已释放。');
    }
  }
}

@pragma('vm:entry-point')
Future<void> _service(List<String> flags) async {
  globalState.isService = true;
  WidgetsFlutterBinding.ensureInitialized();
  final quickStart = flags.contains("quick");
  final clashLibHandler = ClashLibHandler();
  await globalState.init();
  if (quickStart && upgradeGate.blocked) {
    try {
      await app?.tip('请先打开跃连 VPN 完成升级复核。');
    } finally {
      await vpn?.stop();
      exit(0);
    }
  }

  tile?.addListener(
    _TileListenerWithService(
      onStop: () async {
        await app?.tip(appLocalizations.stopVpn);
        clashLibHandler.stopListener();
        await vpn?.stop();
        exit(0);
      },
    ),
  );

  vpn?.handleGetStartForegroundParams = () {
    final traffic = clashLibHandler.getTraffic();
    return json.encode({
      "title": clashLibHandler.getCurrentProfileName(),
      "content": "$traffic"
    });
  };

  vpn?.addListener(
    _VpnListenerWithService(
      onDnsChanged: (String dns) {
        debugPrint('DNS settings changed');
        clashLibHandler.updateDns(dns);
      },
    ),
  );
  if (!quickStart) {
    _handleMainIpc(clashLibHandler);
  } else {
    commonPrint.log("quick start");
    await ClashCore.initGeo();
    app?.tip(appLocalizations.startVpn);
    final homeDirPath = await appPath.homeDirPath;
    final version = await system.version;
    final clashConfig = globalState.config.patchClashConfig.copyWith.tun(
      enable: true,
    );
    Future(() async {
      final profileId = globalState.config.currentProfileId;
      if (profileId == null) {
        return;
      }
      final params = await globalState.getSetupParams(
        pathConfig: clashConfig,
      );
      final res = await clashLibHandler.quickStart(
        InitParams(
          homeDir: homeDirPath,
          version: version,
        ),
        params,
        globalState.getCoreState(),
      );
      if (res.isNotEmpty) {
          debugPrint('Quick start failed');
        await vpn?.stop();
        exit(0);
      }
      await vpn?.start(
        clashLibHandler.getAndroidVpnOptions(),
      );
      clashLibHandler.startListener();
    });
  }
}

_handleMainIpc(ClashLibHandler clashLibHandler) {
  final sendPort = IsolateNameServer.lookupPortByName(mainIsolate);
  if (sendPort == null) {
    return;
  }
  final serviceReceiverPort = ReceivePort();
  serviceReceiverPort.listen((message) async {
    final res = await clashLibHandler.invokeAction(message);
    sendPort.send(res);
  });
  sendPort.send(serviceReceiverPort.sendPort);
  final messageReceiverPort = ReceivePort();
  clashLibHandler.attachMessagePort(
    messageReceiverPort.sendPort.nativePort,
  );
  messageReceiverPort.listen((message) {
    sendPort.send(message);
  });
}

@immutable
class _TileListenerWithService with TileListener {
  final Function() _onStop;

  const _TileListenerWithService({
    required Function() onStop,
  }) : _onStop = onStop;

  @override
  void onStop() {
    _onStop();
  }
}

@immutable
class _VpnListenerWithService with VpnListener {
  final Function(String dns) _onDnsChanged;

  const _VpnListenerWithService({
    required Function(String dns) onDnsChanged,
  }) : _onDnsChanged = onDnsChanged;

  @override
  void onDnsChanged(String dns) {
    super.onDnsChanged(dns);
    _onDnsChanged(dns);
  }
}
