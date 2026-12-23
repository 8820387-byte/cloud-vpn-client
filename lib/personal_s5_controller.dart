part of 'controller.dart';

extension PersonalS5Controller on AppController {
  void _checkPersonal(PersonalS5 session) {
    final profile = _ref.read(currentProfileProvider);
    if (profile == null ||
        !session.belongs(profile.id, profile.url) ||
        profile.overrideData.enable ||
        _ref.read(scriptStateProvider).currentScript != null) {
      throw const S5Issue('请使用未启用覆写和脚本的跃连 VPN 官方订阅。');
    }
    final quota = profile.subscriptionInfo;
    PersonalS5.checkQuota(
      total: quota?.total ?? 0,
      used: (quota?.upload ?? 0) + (quota?.download ?? 0),
      expires: quota?.expire ?? 0,
      nowSeconds: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    if (LanShare.instance.address.value != null ||
        WindowsHotspot.instance.session.value != null ||
        _ref.read(patchClashConfigProvider).allowLan) {
      throw const S5Issue('请先关闭 Wi-Fi / 局域网共享，仅限本机使用。');
    }
    if (_ref.read(patchClashConfigProvider).mode == Mode.direct) {
      throw const S5Issue('请先退出直连模式。');
    }
    final groups = _ref.read(groupsProvider);
    for (final key in PersonalS5.selectors) {
      final chosen =
          groups.getGroup(key)?.now ?? profile.selectedMap[key] ?? '';
      if (RegExp('独享|🔒|住宅').hasMatch(chosen)) {
        throw const S5Issue('当前已锁定独享出口，请先切回普通套餐线路。');
      }
    }
  }

  SetupParams _personalParams(PersonalS5 session, SetupParams original) {
    _checkPersonal(session);
    return SetupParams(
      config: session.build(original.config),
      selectedMap: {for (final g in PersonalS5.selectors) g: PersonalS5.pool},
      testUrl: session.testUrl,
    );
  }

  Future<void> startPersonalS5(
    PersonalS5 session,
    Future<bool> Function() approvePlain,
  ) async {
    if (_personal != null ||
        _stoppingS5 != null ||
        globalState.isStart ||
        connectionTransition.value != null) {
      throw const S5Issue('请先断开当前连接，再检测自带 S5。');
    }
    if (macUpdates.preparing || upgradeGate.blocked) {
      throw const S5Issue('请等待安装任务结束。');
    }
    _checkPersonal(session);
    connectionTransition.value = ConnectionPhase.starting;
    _personal = session;
    PersonalS5.active.value = true;
    vpnPause.cancel();
    void current() {
      if (_personal != session || _stoppingS5 != null) {
        throw const S5Issue('已取消加速。');
      }
      _checkPersonal(session);
    }

    Future<List<String>> loadPaths() async {
      current();
      await _applyProfile();
      current();
      if (_appliedProfileId != _ref.read(currentProfileIdProvider) ||
          _appliedProfileId == null) {
        throw const S5Issue('订阅未就绪，请刷新后重试。');
      }
      final groups = await clashCore.getProxiesGroups();
      final paths = groups.getGroup(PersonalS5.pool)?.all;
      if (paths == null ||
          paths.isEmpty ||
          paths.length > 4 ||
          PersonalS5.selectors.any((k) {
            final g = groups.getGroup(k);
            return g == null || g.all.length != 1 || g.now != PersonalS5.pool;
          })) {
        throw const S5Issue('加速路径校验未通过。');
      }
      return paths.map((path) => path.name).toList();
    }

    Future<String?> check(String name) =>
        clashCore.probeS5(session.testUrl, name, PersonalS5.probeTimeout);
    try {
      await session.resolveEndpoint();
      if (session.detecting) {
        final paths = await loadPaths();
        current();
        final results = await Future.wait(paths.map(check));
        current();
        await session.finishDetection(results, approvePlain);
      }
      for (final url in [PersonalS5.probe, PersonalS5.alternateProbe]) {
        session.testUrl = url;
        final paths = await loadPaths();
        current();
        var results = await Future.wait(paths.map(check));
        current();
        if (results.contains(null)) {
          final groupError = await check(PersonalS5.pool);
          if (groupError == null) break;
          results = [groupError];
        }
        if (url == PersonalS5.probe &&
            results.every(
              (e) => e == 'target' || e == 'timeout' || e == 'unknown',
            )) {
          continue;
        }
        throw PersonalS5.failure(results, tls: session.tls);
      }
      current();
      await updateStatus(true, personal: session);
      current();
      if (!globalState.isStart) throw const S5Issue('连接未启动，请检查 VPN 权限。');
    } catch (error) {
      if (_personal == session) await stopPersonalS5();
      if (error is S5Issue) rethrow;
      throw const S5Issue('暂时无法开启加速，请刷新套餐和订阅后重试。');
    } finally {
      connectionTransition.value = null;
    }
  }

  Future<void> stopPersonalS5() {
    if (_stoppingS5 != null) return _stoppingS5!;
    if (_personal == null) return Future.value();
    return _stoppingS5 = _clearPersonal().whenComplete(() {
      _stoppingS5 = null;
      PersonalS5.active.value = false;
    });
  }

  Future<void> _clearPersonal() async {
    _personal = null;
    _appliedProfileId = null;
    lastProfileModified = null;
    vpnPause.cancel();
    try {
      await globalState.handleStop();
      await clashCore.closeConnections();
    } finally {
      await _setups;
      _ref.read(groupsProvider.notifier).value = [];
      _ref.read(runTimeProvider.notifier).value = null;
      _ref.read(trafficsProvider.notifier).clear();
      _ref.read(totalTrafficProvider.notifier).value = Traffic();
      hostTraffic = HostTraffic();
      // Drop the core's only copy before reading any potentially stale profile.
      await clashCore.setupConfig(
        const SetupParams(
          config: {
            'mode': 'rule',
            'allow-lan': false,
            'rule': ['MATCH,REJECT'],
          },
          selectedMap: {},
          testUrl: PersonalS5.probe,
        ),
      );
      await clashCore.resetTraffic();
      await applyProfile(silence: true);
    }
  }
}
