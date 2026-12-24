import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fl_clash/clash/clash.dart';
import 'package:fl_clash/clash/dedicated_route.dart';
import 'package:fl_clash/clash/proxy_groups.dart';
import 'package:fl_clash/common/archive.dart';
import 'package:fl_clash/common/mac_updates.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/widgets/dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart';
import 'package:url_launcher/url_launcher.dart';

import 'common/common.dart';
import 'common/lan_share.dart';
import 'common/windows_hotspot.dart';
import 'common/personal_s5.dart';
import 'common/vpn_pause.dart';
import 'common/host_traffic.dart';
import 'xboard/features/update_check/services/upgrade_review.dart';
import 'models/models.dart';
import 'views/profiles/override_profile.dart';
import 'views/about.dart';

part 'personal_s5_controller.dart';

class AppController {
  PersonalS5? _personal;
  Future<void> _setups = Future.value();
  Future<void>? _stoppingS5;
  int? lastProfileModified;
  String? _appliedProfileId;

  final BuildContext context;
  final WidgetRef _ref;

  AppController(this.context, WidgetRef ref) : _ref = ref;
  Future<void> checkDesktopUpdate() async {
    final target=globalState.homeScaffoldKey.currentContext;
    if(target!=null && target.mounted)await AboutView.checkUpdate(target,_ref);
  }

  setupClashConfigDebounce() {
    debouncer.call(FunctionTag.setupClashConfig, () async {
      await setupClashConfig();
    });
  }

  updateClashConfigDebounce() {
    debouncer.call(FunctionTag.updateClashConfig, () async {
      await updateClashConfig();
    });
  }

  updateGroupsDebounce() {
    debouncer.call(FunctionTag.updateGroups, updateGroups);
  }

  addCheckIpNumDebounce() {
    debouncer.call(FunctionTag.addCheckIpNum, () {
      _ref.read(checkIpNumProvider.notifier).add();
    });
  }

  applyProfileDebounce({
    bool silence = false,
  }) {
    debouncer.call(FunctionTag.applyProfile, (silence) {
      applyProfile(silence: silence);
    }, args: [silence]);
  }

  savePreferencesDebounce() {
    debouncer.call(FunctionTag.savePreferences, savePreferences);
  }

  Future<void> _selectionQueue = Future<void>.value();
  int _groupsVersion = 0;
  String? _groupsProfileId;
  bool _modeChanged = false;

  restartCore() async {
    if (macUpdates.preparing || upgradeGate.blocked) return;
    commonPrint.log("restart core");
    await clashService?.reStart();
    await _initCore();
    if (_ref.read(runTimeProvider.notifier).isStart) {
      await globalState.handleStart();
    }
  }

  updateStatus(bool isStart, {PersonalS5? personal}) async {
    if (!isStart && (_personal != null || _stoppingS5 != null)) {
      await stopPersonalS5();
      return;
    }
    if (_stoppingS5 != null || _personal != personal) return;
    if (Platform.isMacOS && macUpdates.preparing) return;
    if (isStart) {
      if (upgradeGate.handingOff) return;
      final profile = _ref.read(currentProfileProvider);
      if (profile == null) return;
      // A listener without a successfully applied profile can leave the
      // system proxy pointing at a port which has no usable routes.
      if (!globalState.isStart &&
          (_appliedProfileId != profile.id ||
              lastProfileModified == null ||
              _ref.read(groupsProvider).isEmpty ||
              (await profile.check() &&
                  await profile.profileLastModified != lastProfileModified))) {
        await applyProfile(silence: true);
        if (_appliedProfileId != profile.id ||
            _ref.read(currentProfileIdProvider) != profile.id ||
            lastProfileModified == null ||
            (_ref.read(patchClashConfigProvider).mode != Mode.direct &&
                _ref.read(currentGroupsStateProvider).value.isEmpty)) {
          globalState.showNotifier('节点未就绪，请刷新订阅后重试');
          return;
        }
      }
      if (_ref.read(patchClashConfigProvider).mode != Mode.direct &&
          !await _ensureDedicated()) {
        return;
      }
      if (profile.id != _ref.read(currentProfileIdProvider) ||
          _personal != personal || _stoppingS5 != null) {
        return;
      }
      await globalState.handleStart([
        updateRunTime,
        updateTraffic,
      ]);
      if (globalState.isStart) vpnPause.cancel();
      addCheckIpNumDebounce();
    } else {
      vpnPause.cancel();
      hostTraffic = HostTraffic();
      await globalState.handleStop();
      await clashCore.resetTraffic();
      _ref.read(trafficsProvider.notifier).clear();
      _ref.read(totalTrafficProvider.notifier).value = Traffic();
      _ref.read(runTimeProvider.notifier).value = null;
      addCheckIpNumDebounce();
    }
  }

  updateRunTime() {
    final startTime = globalState.startTime;
    if (startTime != null) {
      final startTimeStamp = startTime.millisecondsSinceEpoch;
      final nowTimeStamp = DateTime.now().millisecondsSinceEpoch;
      _ref.read(runTimeProvider.notifier).value = nowTimeStamp - startTimeStamp;
    } else {
      _ref.read(runTimeProvider.notifier).value = null;
    }
  }

  HostTraffic hostTraffic = HostTraffic();
  bool _sampling = false;

  Future<void> _sampleHosts() async {
    if (_sampling || !globalState.isStart) return;
    _sampling = true;
    final session = hostTraffic;
    try {
      session.sample(await clashCore.getConnections());
    } catch (_) {
      // A missing snapshot must not interrupt the normal traffic monitor.
    } finally {
      _sampling = false;
    }
  }

  updateTraffic() async {
    unawaited(_sampleHosts());
    final traffic = await clashCore.getTraffic();
    _ref.read(trafficsProvider.notifier).addTraffic(traffic);
    _ref.read(totalTrafficProvider.notifier).value =
        await clashCore.getTotalTraffic();
  }

  addProfile(Profile profile) async {
    _ref.read(profilesProvider.notifier).setProfile(profile);
    if (_ref.read(currentProfileIdProvider) != null) return;
    _ref.read(currentProfileIdProvider.notifier).value = profile.id;
  }

  deleteProfile(String id) async {
    _ref.read(profilesProvider.notifier).deleteProfileById(id);
    clearEffect(id);
    if (globalState.config.currentProfileId == id) {
      final profiles = globalState.config.profiles;
      final currentProfileId = _ref.read(currentProfileIdProvider.notifier);
      if (profiles.isNotEmpty) {
        final updateId = profiles.first.id;
        currentProfileId.value = updateId;
      } else {
        currentProfileId.value = null;
        updateStatus(false);
      }
    }
  }

  updateProviders() async {
    _ref.read(providersProvider.notifier).value =
        await clashCore.getExternalProviders();
  }

  updateLocalIp() async {
    _ref.read(localIpProvider.notifier).value = null;
    await Future.delayed(commonDuration);
    _ref.read(localIpProvider.notifier).value = await utils.getLocalIpAddress();
  }

  Future<void> updateProfile(
    Profile profile, {
    String? previousUrl,
    bool showProgress = false,
  }) async {
    // Only the edit form can replace a URL. A late background refresh must
    // never bring a deleted subscription back or replace a newer selection.
    final expectedUrl = previousUrl ?? profile.url;
    Profile? latest() => _ref
        .read(profilesProvider)
        .where(
          (p) => p.id == profile.id && p.url == expectedUrl,
        )
        .firstOrNull;

    final before = latest();
    if (before == null) return;
    if (showProgress) setProfile(before.copyWith(isUpdating: true));
    try {
      final refreshed = await profile.update(canWrite: () => latest() != null);
      final current = latest();
      if (current == null) return;
      final target = previousUrl == null
          ? current
          : current.copyWith(
              url: profile.url,
              label: profile.label,
              autoUpdate: profile.autoUpdate,
              autoUpdateDuration: profile.autoUpdateDuration,
            );
      setProfile(target.copyWith(
        lastUpdateDate: refreshed.lastUpdateDate,
        subscriptionInfo: refreshed.subscriptionInfo,
        isUpdating: false,
      ));
    } catch (_) {
      final current = latest();
      if (showProgress && current != null) {
        setProfile(current.copyWith(isUpdating: false));
      }
      rethrow;
    }
    if (profile.id == _ref.read(currentProfileIdProvider)) {
      applyProfileDebounce(silence: true);
    }
  }

  setProfile(Profile profile) {
    _ref.read(profilesProvider.notifier).setProfile(profile);
  }

  setProfileAndAutoApply(Profile profile) {
    _ref.read(profilesProvider.notifier).setProfile(profile);
    if (profile.id == _ref.read(currentProfileIdProvider)) {
      applyProfileDebounce(silence: true);
    }
  }

  setProfiles(List<Profile> profiles) {
    _ref.read(profilesProvider.notifier).value = profiles;
  }

  addLog(Log log) {
    _ref.read(logsProvider).add(log);
  }

  updateOrAddHotKeyAction(HotKeyAction hotKeyAction) {
    final hotKeyActions = _ref.read(hotKeyActionsProvider);
    final index =
        hotKeyActions.indexWhere((item) => item.action == hotKeyAction.action);
    if (index == -1) {
      _ref.read(hotKeyActionsProvider.notifier).value = List.from(hotKeyActions)
        ..add(hotKeyAction);
    } else {
      _ref.read(hotKeyActionsProvider.notifier).value = List.from(hotKeyActions)
        ..[index] = hotKeyAction;
    }

    _ref.read(hotKeyActionsProvider.notifier).value = index == -1
        ? (List.from(hotKeyActions)..add(hotKeyAction))
        : (List.from(hotKeyActions)..[index] = hotKeyAction);
  }

  List<Group> getCurrentGroups() {
    return _ref.read(currentGroupsStateProvider.select((state) => state.value));
  }

  String getRealTestUrl(String? url) {
    return _ref.read(getRealTestUrlProvider(url));
  }

  int getProxiesColumns() {
    return _ref.read(getProxiesColumnsProvider);
  }

  addSortNum() {
    return _ref.read(sortNumProvider.notifier).add();
  }

  getCurrentGroupName() {
    final currentGroupName = _ref.read(currentProfileProvider.select(
      (state) => state?.currentGroupName,
    ));
    return currentGroupName;
  }

  ProxyCardState getProxyCardState(proxyName) {
    return _ref.read(getProxyCardStateProvider(proxyName));
  }

  getSelectedProxyName(groupName) {
    return _ref.read(getSelectedProxyNameProvider(groupName));
  }

  updateCurrentGroupName(String groupName) {
    final profile = _ref.read(currentProfileProvider);
    if (profile == null || profile.currentGroupName == groupName) {
      return;
    }
    setProfile(
      profile.copyWith(currentGroupName: groupName),
    );
  }

  Future<void> updateClashConfig() async {
    final commonScaffoldState = globalState.homeScaffoldKey.currentState;
    if (commonScaffoldState?.mounted != true) return;
    await commonScaffoldState?.loadingRun(() async {
      await _updateClashConfig();
    });
  }

  Future<void> _updateClashConfig() async {
    var updateParams = _ref.read(updateParamsProvider);
    final res = await _requestAdmin(updateParams.tun.enable);
    if (res.isError) {
      return;
    }
    final realTunEnable = _ref.read(realTunEnableProvider);
    if (_personal != null) {
      updateParams = updateParams.copyWith(
        allowLan: false, mode: Mode.rule, externalController: ExternalControllerStatus.close,
        logLevel: LogLevel.silent, ipv6: false);
    }
    final message = await clashCore.updateConfig(
      updateParams.copyWith.tun(
        enable: realTunEnable,
      ),
    );
    if (message.isNotEmpty) throw message;
    if (_modeChanged &&
        updateParams.mode == _ref.read(patchClashConfigProvider).mode) {
      _modeChanged = false;
      await _refreshRoute();
    }
  }

  Future<Result<bool>> _requestAdmin(bool enableTun) async {
    final realTunEnable = _ref.read(realTunEnableProvider);
    if (enableTun != realTunEnable && realTunEnable == false) {
      final code = await system.authorizeCore();
      switch (code) {
        case AuthorizeCode.success:
          await restartCore();
          return Result.error("");
        case AuthorizeCode.none:
          break;
        case AuthorizeCode.error:
          enableTun = false;
          break;
      }
    }
    _ref.read(realTunEnableProvider.notifier).value = enableTun;
    return Result.success(enableTun);
  }

  Future<void> setupClashConfig() async {
    final commonScaffoldState = globalState.homeScaffoldKey.currentState;
    if (commonScaffoldState == null || !commonScaffoldState.mounted) {
      await _setupClashConfig();
      return;
    }
    await commonScaffoldState.loadingRun(_setupClashConfig);
  }

  Future<void> _setupClashConfig() {
    final pending = _setups.then((_) => _configureCore());
    _setups = pending.catchError((Object _) {});
    return pending;
  }

  Future<void> _configureCore() async {
    final session = _personal;
    final profile = _ref.read(currentProfileProvider);
    lastProfileModified = null;
    _appliedProfileId = null;
    await profile?.checkAndUpdate();
    final modified = await profile?.profileLastModified;
    final patchConfig = _ref.read(patchClashConfigProvider);
    final res = await _requestAdmin(patchConfig.tun.enable);
    if (res.isError) {
      return;
    }
    final realTunEnable = _ref.read(realTunEnableProvider);
    final realPatchConfig = patchConfig.copyWith.tun(enable: realTunEnable);
    final params = await globalState.getSetupParams(
      pathConfig: realPatchConfig,
    );
    if (profile?.id != _ref.read(currentProfileIdProvider)) return;
    if (session != _personal) return;
    final runtime = session == null ? params : _personalParams(session, params);
    final message = await clashCore.setupConfig(runtime);
    if (session != _personal) return;
    if (message.isNotEmpty) {
      if (session != null) throw const S5Issue('加速配置加载失败，请刷新订阅。');
      throw message;
    }
    if (profile?.id != _ref.read(currentProfileIdProvider)) return;
    lastProfileModified = modified;
    _appliedProfileId = profile?.id;
  }

  bool get hasDedicatedRoute {
    final groups = _ref.read(groupsProvider);
    return groups.isEmpty || groups.any((g) =>
        g.name.contains('独享') || g.name.contains('住宅') || g.name.contains('🔒'));
  }

  Future<void> reloadSiteRoutes() => reloadRouting();

  Future<void> reloadRouting() async {
    if (_ref.read(currentProfileProvider) == null) return;
    await _applyProfile();
    if (_appliedProfileId == null) throw StateError('Profile not applied');
  }

  Future _applyProfile() async {
    await clashCore.requestGc();
    await _setupClashConfig();
    await updateGroups();
    await updateProviders();
  }

  Future applyProfile({bool silence = false}) async {
    final scaffold = globalState.homeScaffoldKey.currentState;
    if (silence || scaffold == null || !scaffold.mounted) {
      try {
        await _applyProfile();
      } catch (error) {
        commonPrint.log('配置加载失败：${error.runtimeType}');
      }
    } else {
      await scaffold.loadingRun(_applyProfile);
    }
    addCheckIpNumDebounce();
  }

  handleChangeProfile() async {
    final profile = _ref.read(currentProfileProvider);
    if (_personal != null && (profile == null || !_personal!.belongs(profile.id, profile.url))) {
      await stopPersonalS5();
    }
    _ref.read(delayDataSourceProvider.notifier).value = {};
    applyProfile();
    _ref.read(logsProvider.notifier).value = FixedList(500);
    _ref.read(requestsProvider.notifier).value = FixedList(500);
    globalState.cacheHeightMap = {};
    globalState.cacheScrollPosition = {};
  }

  updateBrightness(Brightness brightness) {
    _ref.read(appBrightnessProvider.notifier).value = brightness;
  }

  autoUpdateProfiles() async {
    for (final profile in _ref.read(profilesProvider)) {
      if (!profile.autoUpdate) continue;
      final isNotNeedUpdate = profile.lastUpdateDate
          ?.add(
            profile.autoUpdateDuration,
          )
          .isBeforeNow;
      if (isNotNeedUpdate == false || profile.type == ProfileType.file) {
        continue;
      }
      try {
        await updateProfile(profile);
      } catch (e) {
        commonPrint.log(e.toString());
      }
    }
  }

  Future<void> updateGroups() async {
    final version = ++_groupsVersion;
    final profileId = _ref.read(currentProfileIdProvider);
    try {
      final groups = await retry(
        task: () async {
          return await clashCore.getProxiesGroups();
        },
        retryIf: (res) => res.isEmpty,
      );
      if (version == _groupsVersion &&
          profileId == _ref.read(currentProfileIdProvider)) {
        _groupsProfileId = profileId;
        _ref.read(groupsProvider.notifier).value = groups;
      }
    } catch (_) {
      // A transient core timeout should not erase a working selector.
      if (version == _groupsVersion &&
          (profileId == null || profileId != _groupsProfileId)) {
        _ref.read(groupsProvider.notifier).value = [];
      }
    }
  }

  updateProfiles() async {
    for (final profile in _ref.read(profilesProvider)) {
      if (profile.type == ProfileType.file) {
        continue;
      }
      await updateProfile(profile);
    }
  }

  savePreferences() async {
    commonPrint.log("save preferences");
    await preferences.saveConfig(globalState.config);
  }

  /// Choose only the exact, freshly verified order group in GLOBAL. Never
  /// rewrite the user's rule selector or tear down unrelated connections.
  Future<bool> selectS5Group({
    required String profileId,
    required String proxyName,
    required bool Function(List<Group>) stillValid,
  }) {
    bool ready() =>
        profileId == _ref.read(currentProfileIdProvider) &&
        profileId == _appliedProfileId &&
        !_modeChanged &&
        _ref.read(patchClashConfigProvider).mode == Mode.global;
    final request = _selectionQueue.then((_) async {
      if (!ready()) return false;
      final groups = await clashCore.getProxiesGroups();
      if (!ready() || !stillValid(groups)) return false;
      final current = groups.getGroup('GLOBAL');
      final target = groups.getGroup(proxyName);
      if (current?.type != GroupType.Selector ||
          target?.type != GroupType.Fallback ||
          !current!.all.any((p) => p.name == proxyName)) {
        return false;
      }
      if (current.now != proxyName) {
        final message = await clashCore.changeProxy(
          ChangeProxyParams(groupName: 'GLOBAL', proxyName: proxyName),
        );
        if (message.isNotEmpty || !ready()) return false;
      }
      final live = await clashCore.getProxiesGroups();
      if (!ready() ||
          live.getGroup('GLOBAL')?.now != proxyName ||
          !stillValid(live)) {
        return false;
      }
      updateCurrentSelectedMap('GLOBAL', proxyName);
      detectionState.invalidateRoute();
      ++_groupsVersion;
      _groupsProfileId = profileId;
      _ref.read(groupsProvider.notifier).value = live;
      addCheckIpNumDebounce();
      return true;
    }).catchError((Object _) => false);
    _selectionQueue = request.then<void>((_) {});
    return request;
  }

  Future<bool> _ensureDedicated({String? requested}) {
    final profileId = _ref.read(currentProfileIdProvider);
    final target = requested ?? dedicatedTarget(_ref.read(groupsProvider));
    if (target == null) return Future.value(true);
    void checkProfile() {
      if (profileId == null ||
          profileId != _appliedProfileId ||
          profileId != _ref.read(currentProfileIdProvider)) {
        throw StateError('Profile changed');
      }
    }

    final request = _selectionQueue.then((_) async {
      try {
        checkProfile();
        final live = await selectDedicatedRoute(
          target: target,
          read: clashCore.getProxiesGroups,
          select: (name, proxy) async {
            checkProfile();
            return await clashCore.changeProxy(
                ChangeProxyParams(groupName: name, proxyName: proxy));
          },
        );
        checkProfile();
        for (final name in dedicatedSelectors) {
          updateCurrentSelectedMap(name, target);
        }
        ++_groupsVersion;
        _groupsProfileId = profileId;
        _ref.read(groupsProvider.notifier).value = live;
        detectionState.invalidateRoute();
        if (globalState.isStart &&
            _ref.read(appSettingProvider).closeConnections) {
          await clashCore.closeConnections();
        }
        addCheckIpNumDebounce();
        return true;
      } catch (_) {
        await updateGroups();
        globalState.showNotifier('未能锁定独享住宅 IP，请刷新订阅后重试');
        return false;
      }
    });
    _selectionQueue = request.then<void>((_) {});
    return request;
  }

  Future<void> changeProxy({
    required String groupName,
    required String proxyName,
  }) {
    final profileId = _ref.read(currentProfileIdProvider);
    // Serialize rapid taps instead of dropping changes to unrelated groups.
    return _selectionQueue = _selectionQueue.then((_) async {
      if (profileId == null ||
          profileId != _ref.read(currentProfileIdProvider)) {
        return;
      }
      final groups = _ref.read(groupsProvider);
      final peer = mirrorSelector(groupName, proxyName, {
        for (final group in groups)
          if (group.type == GroupType.Selector)
            group.name: group.all.map((proxy) => proxy.name),
      });
      try {
        for (final name in [groupName, if (peer != null) peer]) {
          if (profileId != _ref.read(currentProfileIdProvider)) return;
          final message = await clashCore.changeProxy(
            ChangeProxyParams(groupName: name, proxyName: proxyName),
          );
          if (message.isNotEmpty) throw StateError('Selector rejected choice');
          if (profileId != _ref.read(currentProfileIdProvider)) return;
          updateCurrentSelectedMap(name, proxyName);
        }
      } catch (_) {
        globalState.showNotifier(appLocalizations.xboardOperationFailed);
      } finally {
        await _refreshRoute();
      }
    });
  }

  Future<void> _refreshRoute() async {
    detectionState.invalidateRoute();
    try {
      if (_ref.read(appSettingProvider).closeConnections &&
          !await clashCore.closeConnections()) {
        globalState.showNotifier(appLocalizations.xboardOperationFailed);
      }
    } catch (_) {
      globalState.showNotifier(appLocalizations.xboardOperationFailed);
    }
    await updateGroups();
    addCheckIpNumDebounce();
  }

  handleBackOrExit() async {
    if (_ref.read(backBlockProvider)) {
      return;
    }
    if (_ref.read(appSettingProvider).minimizeOnExit) {
      if (system.isDesktop) {
        await savePreferencesDebounce();
      }
      await system.back();
    } else {
      await handleExit();
    }
  }

  backBlock() {
    _ref.read(backBlockProvider.notifier).value = true;
  }

  unBackBlock() {
    _ref.read(backBlockProvider.notifier).value = false;
  }

  handleExit() async {
    if (Platform.isMacOS &&
        (macUpdates.preparing || await macUpdates.requestQuit())) {
      return;
    }
    Future.delayed(commonDuration, () {
      system.exit();
    });
    try {
      await savePreferences();
      await system.setMacOSDns(true);
      await proxy?.stopProxy();
      await clashCore.shutdown();
      await clashService?.destroy();
    } finally {
      system.exit();
    }
  }

  Future handleClear() async {
    await preferences.clearPreferences();
    commonPrint.log("clear preferences");
    globalState.config = Config(
      themeProps: defaultThemeProps,
    );
  }

  autoCheckUpdate() async {
    if (!_ref.read(appSettingProvider).autoCheckUpdate) return;
    final res = await request.checkForUpdate();
    checkUpdateResultHandle(data: res);
  }

  checkUpdateResultHandle({
    Map<String, dynamic>? data,
    bool handleError = false,
  }) async {
    if (globalState.isPre) {
      return;
    }
    if (data != null) {
      final tagName = data['tag_name'];
      final body = data['body'];
      final submits = utils.parseReleaseBody(body);
      final textTheme = context.textTheme;
      final res = await globalState.showMessage(
        title: appLocalizations.discoverNewVersion,
        message: TextSpan(
          text: "$tagName \n",
          style: textTheme.headlineSmall,
          children: [
            TextSpan(
              text: "\n",
              style: textTheme.bodyMedium,
            ),
            for (final submit in submits)
              TextSpan(
                text: "- $submit \n",
                style: textTheme.bodyMedium,
              ),
          ],
        ),
        confirmText: appLocalizations.goDownload,
      );
      if (res != true) {
        return;
      }
      launchUrl(
        Uri.parse("https://github.com/$repository/releases/latest"),
      );
    } else if (handleError) {
      globalState.showMessage(
        title: appLocalizations.checkUpdate,
        message: TextSpan(
          text: appLocalizations.checkUpdateError,
        ),
      );
    }
  }

  _handlePreference() async {
    if (await preferences.isInit) {
      return;
    }
    final res = await globalState.showMessage(
      title: appLocalizations.tip,
      message: TextSpan(text: appLocalizations.cacheCorrupt),
    );
    if (res == true) {
      final file = File(await appPath.sharedPreferencesPath);
      final isExists = await file.exists();
      if (isExists) {
        await file.delete();
      }
    }
    await handleExit();
  }

  Future<void> _initCore() async {
    final isInit = await clashCore.isInit;
    if (!isInit) {
      await clashCore.init();
      await clashCore.setState(
        globalState.getCoreState(),
      );
    }
    // Startup authentication mounts HomePage later. Its first frame will
    // restore the matching subscription, even if the ID has not changed.
    if (globalState.homeScaffoldKey.currentState?.mounted == true) {
      await applyProfile();
    }
  }

  init() async {
    FlutterError.onError = (details) {
      commonPrint.log(details.stack.toString());
    };
    updateTray(true);
    await _initCore();
    await _initStatus();
    autoLaunch?.updateStatus(
      _ref.read(appSettingProvider).autoLaunch,
    );
    autoUpdateProfiles();
    // Application checks Cloud updates after startup. Do not offer FlClash releases.
    if (!_ref.read(appSettingProvider).silentLaunch) {
      window?.show();
    } else {
      window?.hide();
    }
    await _handlePreference();
    await _handlerDisclaimer();
    _ref.read(initProvider.notifier).value = true;
  }

  _initStatus() async {
    if (Platform.isAndroid) {
      await globalState.updateStartTime();
    }
    if (upgradeGate.blocked) {
      if (globalState.isStart) await updateStatus(false);
      return;
    }
    if (await vpnPause.restore()) return;
    final status = globalState.isStart == true
        ? true
        : _ref.read(appSettingProvider).autoRun;

    await updateStatus(status);
    if (!status) {
      addCheckIpNumDebounce();
    }
  }

  setDelay(Delay delay) {
    _ref.read(delayDataSourceProvider.notifier).setDelay(delay);
  }

  toPage(PageLabel pageLabel) {
    _ref.read(currentPageLabelProvider.notifier).value = pageLabel;
  }

  toProfiles() {
    toPage(PageLabel.profiles);
  }

  initLink() {
    linkManager.initAppLinksListen(
      (url) async {
        final res = await globalState.showMessage(
          title: "${appLocalizations.add}${appLocalizations.profile}",
          message: TextSpan(
            children: [
              TextSpan(text: appLocalizations.doYouWantToPass),
              TextSpan(
                text: " $url ",
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  decoration: TextDecoration.underline,
                  decorationColor: Theme.of(context).colorScheme.primary,
                ),
              ),
              TextSpan(
                  text:
                      "${appLocalizations.create}${appLocalizations.profile}"),
            ],
          ),
        );

        if (res != true) {
          return;
        }
        addProfileFormURL(url);
      },
    );
  }

  Future<bool> showDisclaimer() async {
    return await globalState.showCommonDialog<bool>(
          dismissible: false,
          child: CommonDialog(
            title: appLocalizations.disclaimer,
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop<bool>(false);
                },
                child: Text(appLocalizations.exit),
              ),
              TextButton(
                onPressed: () {
                  _ref.read(appSettingProvider.notifier).updateState(
                        (state) => state.copyWith(disclaimerAccepted: true),
                      );
                  Navigator.of(context).pop<bool>(true);
                },
                child: Text(appLocalizations.agree),
              )
            ],
            child: SelectableText(
              appLocalizations.disclaimerDesc,
            ),
          ),
        ) ??
        false;
  }

  _handlerDisclaimer() async {
    if (_ref.read(appSettingProvider).disclaimerAccepted) {
      return;
    }
    final isDisclaimerAccepted = await showDisclaimer();
    if (!isDisclaimerAccepted) {
      await handleExit();
    }
    return;
  }

  Future<void> importProfileInBackground(String url) async {
    try {
      // 先删除所有现有的URL订阅（非文件类型的订阅）
      final profiles = globalState.config.profiles;
      final urlProfiles =
          profiles.where((profile) => profile.type == ProfileType.url).toList();

      for (final profile in urlProfiles) {
        commonPrint.log(
            'Removing existing URL profile: ${profile.label ?? profile.id}');
        deleteProfile(profile.id);
      }

      // 然后添加新的订阅
      final profile = await Profile.normal(
        url: url,
      ).update();
      await addProfile(profile);
      app?.tip("${appLocalizations.add} ${appLocalizations.profile}");
    } catch (e) {
      commonPrint.log('Failed to import profile in background: $e');
      app?.tip(appLocalizations.checkError);
    }
  }

  addProfileFormURL(String url) async {
    if (globalState.navigatorKey.currentState?.canPop() ?? false) {
      globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    toProfiles();
    final commonScaffoldState = globalState.homeScaffoldKey.currentState;
    if (commonScaffoldState?.mounted != true) return;
    final profile = await commonScaffoldState?.loadingRun<Profile>(
      () async {
        return await Profile.normal(
          url: url,
        ).update();
      },
      title: "${appLocalizations.add}${appLocalizations.profile}",
    );
    if (profile != null) {
      await addProfile(profile);
    }
  }

  addProfileFormFile() async {
    final platformFile = await globalState.safeRun(picker.pickerFile);
    final bytes = platformFile?.bytes;
    if (bytes == null) {
      return null;
    }
    if (!context.mounted) return;
    globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    toProfiles();
    final commonScaffoldState = globalState.homeScaffoldKey.currentState;
    if (commonScaffoldState?.mounted != true) return;
    final profile = await commonScaffoldState?.loadingRun<Profile?>(
      () async {
        await Future.delayed(const Duration(milliseconds: 300));
        return await Profile.normal(label: platformFile?.name).saveFile(bytes);
      },
      title: "${appLocalizations.add}${appLocalizations.profile}",
    );
    if (profile != null) {
      await addProfile(profile);
    }
  }

  addProfileFormQrCode() async {
    final url = await globalState.safeRun(picker.pickerConfigQRCode);
    if (url == null) return;
    addProfileFormURL(url);
  }

  updateViewSize(Size size) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ref.read(viewSizeProvider.notifier).value = size;
    });
  }

  setProvider(ExternalProvider? provider) {
    _ref.read(providersProvider.notifier).setProvider(provider);
  }

  List<Proxy> _sortOfName(List<Proxy> proxies) {
    return List.of(proxies)
      ..sort(
        (a, b) => utils.sortByChar(
          utils.getPinyin(a.name),
          utils.getPinyin(b.name),
        ),
      );
  }

  List<Proxy> _sortOfDelay({
    required List<Proxy> proxies,
    String? testUrl,
  }) {
    return List.of(proxies)
      ..sort(
        (a, b) {
          final aDelay = _ref.read(getDelayProvider(
            proxyName: a.name,
            testUrl: testUrl,
          ));
          final bDelay = _ref.read(
            getDelayProvider(
              proxyName: b.name,
              testUrl: testUrl,
            ),
          );
          if (aDelay == null && bDelay == null) {
            return 0;
          }
          if (aDelay == null || aDelay == -1) {
            return 1;
          }
          if (bDelay == null || bDelay == -1) {
            return -1;
          }
          return aDelay.compareTo(bDelay);
        },
      );
  }

  List<Proxy> getSortProxies(List<Proxy> proxies, [String? url]) {
    return switch (_ref.read(proxiesStyleSettingProvider).sortType) {
      ProxiesSortType.none => proxies,
      ProxiesSortType.delay => _sortOfDelay(
          proxies: proxies,
          testUrl: url,
        ),
      ProxiesSortType.name => _sortOfName(proxies),
    };
  }

  clearEffect(String profileId) async {
    final profilePath = await appPath.getProfilePath(profileId);
    final providersDirPath = await appPath.getProvidersDirPath(profileId);
    return await Isolate.run(() async {
      final profileFile = File(profilePath);
      final isExists = await profileFile.exists();
      if (isExists) {
        profileFile.delete(recursive: true);
      }
      final providersFileDir = File(providersDirPath);
      final providersFileIsExists = await providersFileDir.exists();
      if (providersFileIsExists) {
        providersFileDir.delete(recursive: true);
      }
    });
  }

  updateTun() {
    _ref.read(patchClashConfigProvider.notifier).updateState(
          (state) => state.copyWith.tun(enable: !state.tun.enable),
        );
  }

  updateSystemProxy() {
    _ref.read(networkSettingProvider.notifier).updateState(
          (state) => state.copyWith(
            systemProxy: !state.systemProxy,
          ),
        );
  }

  Future<List<Package>> getPackages() async {
    if (_ref.read(isMobileViewProvider)) {
      await Future.delayed(commonDuration);
    }
    if (_ref.read(packagesProvider).isEmpty) {
      _ref.read(packagesProvider.notifier).value =
          await app?.getPackages() ?? [];
    }
    return _ref.read(packagesProvider);
  }

  updateStart() {
    updateStatus(!_ref.read(runTimeProvider.notifier).isStart);
  }

  updateCurrentSelectedMap(String groupName, String proxyName) {
    final currentProfile = _ref.read(currentProfileProvider);
    if (currentProfile != null &&
        currentProfile.selectedMap[groupName] != proxyName) {
      final SelectedMap selectedMap = Map.from(
        currentProfile.selectedMap,
      )..[groupName] = proxyName;
      _ref.read(profilesProvider.notifier).setProfile(
            currentProfile.copyWith(
              selectedMap: selectedMap,
            ),
          );
    }
  }

  updateCurrentUnfoldSet(Set<String> value) {
    final currentProfile = _ref.read(currentProfileProvider);
    if (currentProfile == null) {
      return;
    }
    _ref.read(profilesProvider.notifier).setProfile(
          currentProfile.copyWith(
            unfoldSet: value,
          ),
        );
  }

  int _modeRequest = 0;

  Future<void> changeMode(Mode mode, {String? dedicated}) async {
    if (_personal != null) {
      globalState.showNotifier('请先断开自带 S5，再切换模式。');
      return;
    }
    final request = ++_modeRequest;
    if (mode == Mode.global && !await _ensureDedicated(requested: dedicated)) {
      return;
    }
    if (request != _modeRequest) return;
    if (_ref.read(patchClashConfigProvider).mode == mode) return;
    _modeChanged = true;
    _ref.read(patchClashConfigProvider.notifier).updateState(
          (state) => state.copyWith(mode: mode),
        );
    if (mode == Mode.global) {
      updateCurrentGroupName(GroupName.GLOBAL.name);
    } else if (mode == Mode.rule) {
      final visible = _ref.read(currentGroupsStateProvider).value;
      if (visible.isNotEmpty) updateCurrentGroupName(visible.first.name);
    }
  }

  updateAutoLaunch() {
    _ref.read(appSettingProvider.notifier).updateState(
          (state) => state.copyWith(
            autoLaunch: !state.autoLaunch,
          ),
        );
  }

  updateVisible() async {
    final visible = await window?.isVisible;
    if (visible != null && !visible) {
      window?.show();
    } else {
      window?.hide();
    }
  }

  updateMode() {
    final mode = _ref.read(patchClashConfigProvider).mode;
    changeMode(Mode.values[(mode.index + 1) % Mode.values.length]);
  }

  handleAddOrUpdate(WidgetRef ref, [Rule? rule]) async {
    final res = await globalState.showCommonDialog<Rule>(
      child: AddRuleDialog(
        rule: rule,
        snippet: ref.read(
          profileOverrideStateProvider.select(
            (state) => state.snippet!,
          ),
        ),
      ),
    );
    if (res == null) {
      return;
    }
    ref.read(profileOverrideStateProvider.notifier).updateState(
      (state) {
        final model = state.copyWith.overrideData!(
          rule: state.overrideData!.rule.updateRules(
            (rules) {
              final index = rules.indexWhere((item) => item.id == res.id);
              if (index == -1) {
                return List.from([res, ...rules]);
              }
              return List.from(rules)..[index] = res;
            },
          ),
        );
        return model;
      },
    );
  }

  Future<bool> exportLogs() async {
    final logsRaw = _ref.read(logsProvider).list.map(
          (item) => item.toString(),
        );
    final data = await Isolate.run<List<int>>(() async {
      final logsRawString = logsRaw.join("\n");
      return utf8.encode(logsRawString);
    });
    return await picker.saveFile(
          utils.logFile,
          Uint8List.fromList(data),
        ) !=
        null;
  }

  Future<List<int>> backupData() async {
    final homeDirPath = await appPath.homeDirPath;
    final profilesPath = await appPath.profilesPath;
    final configJson = globalState.config.toJson();
    return Isolate.run<List<int>>(() async {
      final archive = Archive();
      archive.add("config.json", configJson);
      await archive.addDirectoryToArchive(profilesPath, homeDirPath);
      final zipEncoder = ZipEncoder();
      return zipEncoder.encode(archive) ?? [];
    });
  }

  updateTray([bool focus = false]) async {
    tray.update(
      trayState: _ref.read(trayStateProvider),
    );
  }

  recoveryData(
    List<int> data,
    RecoveryOption recoveryOption,
  ) async {
    final archive = await Isolate.run<Archive>(() {
      final zipDecoder = ZipDecoder();
      return zipDecoder.decodeBytes(data);
    });
    final homeDirPath = await appPath.homeDirPath;
    final configs =
        archive.files.where((item) => item.name.endsWith(".json")).toList();
    final profiles =
        archive.files.where((item) => !item.name.endsWith(".json"));
    final configIndex =
        configs.indexWhere((config) => config.name == "config.json");
    if (configIndex == -1) throw "invalid backup file";
    final configFile = configs[configIndex];
    var tempConfig = Config.compatibleFromJson(
      json.decode(
        utf8.decode(configFile.content),
      ),
    );
    for (final profile in profiles) {
      final filePath = join(homeDirPath, profile.name);
      final file = File(filePath);
      await file.create(recursive: true);
      await file.writeAsBytes(profile.content);
    }
    final clashConfigIndex =
        configs.indexWhere((config) => config.name == "clashConfig.json");
    if (clashConfigIndex != -1) {
      final clashConfigFile = configs[clashConfigIndex];
      tempConfig = tempConfig.copyWith(
        patchClashConfig: ClashConfig.fromJson(
          json.decode(
            utf8.decode(
              clashConfigFile.content,
            ),
          ),
        ),
      );
    }
    _recovery(
      tempConfig,
      recoveryOption,
    );
  }

  _recovery(Config config, RecoveryOption recoveryOption) {
    final recoveryStrategy = _ref.read(appSettingProvider.select(
      (state) => state.recoveryStrategy,
    ));
    final profiles = config.profiles;
    if (recoveryStrategy == RecoveryStrategy.override) {
      _ref.read(profilesProvider.notifier).value = profiles;
    } else {
      for (final profile in profiles) {
        _ref.read(profilesProvider.notifier).setProfile(
              profile,
            );
      }
    }
    final onlyProfiles = recoveryOption == RecoveryOption.onlyProfiles;
    if (!onlyProfiles) {
      _ref.read(patchClashConfigProvider.notifier).value =
          config.patchClashConfig;
      _ref.read(appSettingProvider.notifier).value = config.appSetting;
      _ref.read(currentProfileIdProvider.notifier).value =
          config.currentProfileId;
      _ref.read(appDAVSettingProvider.notifier).value = config.dav;
      _ref.read(themeSettingProvider.notifier).value = config.themeProps;
      _ref.read(windowSettingProvider.notifier).value = config.windowProps;
      _ref.read(vpnSettingProvider.notifier).value = config.vpnProps;
      _ref.read(proxiesStyleSettingProvider.notifier).value =
          config.proxiesStyle;
      _ref.read(overrideDnsProvider.notifier).value = config.overrideDns;
      _ref.read(networkSettingProvider.notifier).value = config.networkProps;
      _ref.read(hotKeyActionsProvider.notifier).value = config.hotKeyActions;
      _ref.read(scriptStateProvider.notifier).value = config.scriptProps;
    }
    final currentProfile = _ref.read(currentProfileProvider);
    if (currentProfile == null) {
      _ref.read(currentProfileIdProvider.notifier).value = profiles.first.id;
    }
  }
}
