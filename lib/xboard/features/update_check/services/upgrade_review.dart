import 'dart:async';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart' show Group;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../s5/s5_models.dart';
import '../models/update_models.dart';
import 'update_installer.dart';
import 'update_security.dart';

typedef UpgradeRoute = ({
  String? account,
  String? subscription,
  String? profileId,
  Mode mode,
  String? selection,
  bool validSubscription,
});

typedef ExitProbe = Future<bool> Function(S5Order order, String group);

class ReviewFailure implements Exception {
  final String message;
  const ReviewFailure(this.message);
}

bool isDedicatedRoute(String? name) =>
    name != null && (name.startsWith('🔒 我的独享') || name.startsWith('🔒 独享'));

String? activeSelector(Mode mode) => switch (mode) {
      Mode.global => 'GLOBAL',
      Mode.rule => 'Cloud',
      Mode.direct => null,
    };

String? _live(Mode mode, List<Group> groups) {
  final roots = groups.where((g) => g.name == activeSelector(mode));
  if (roots.length > 1) throw const ReviewFailure('代理分组重复，请先刷新订阅。');
  return roots.firstOrNull?.now;
}

/// Captures exactly the selected, authenticated order. A single dedicated
/// leaf or a rule selector cannot guarantee a fixed exit for all traffic.
class UpgradeReview {
  UpgradeReview({
    required this.route,
    required this.groups,
    required this.orders,
    required this.probe,
  });
  final UpgradeRoute Function() route;
  final Future<List<Group>> Function() groups;
  final Future<List<S5Order>> Function() orders;
  final ExitProbe probe;

  static const _changed = ReviewFailure('代理或订阅已变化，请重新选择原来的独享住宅 IP 并重试。');
  static const _unready = ReviewFailure('请检查登录和订阅，切到「安全模式」（全局），重新选择原独享线路后点「复核」。');

  void _requireS5(UpgradeRoute r, String? group, List<Group> live) {
    if (r.mode != Mode.global ||
        !r.validSubscription ||
        (r.account ?? '').isEmpty ||
        (r.subscription ?? '').isEmpty ||
        r.profileId == null ||
        group == null ||
        !group.startsWith('🔒 我的独享') ||
        r.selection != group ||
        _live(r.mode, live) != group) {
      throw _unready;
    }
  }

  Future<PendingUpgradeSnapshot> capture({
    required String fromVersion,
    required int fromBuild,
    required String targetVersion,
    required int targetBuild,
  }) async {
    final before = route();
    final live = before.profileId == null ? <Group>[] : await groups();
    final selected = before.selection;
    final current = _live(before.mode, live);
    S5Order? order;
    if (isDedicatedRoute(selected) || isDedicatedRoute(current)) {
      _requireS5(before, selected, live);
      final rows = await orders();
      final fresh = await groups();
      _requireS5(before, selected, fresh);
      final matches = rows.where((o) =>
          o.canAccelerate &&
          o.guard!.match(fresh, DateTime.now())?.name == selected);
      if (matches.length != 1 ||
          rows.where((o) => o.id == matches.single.id).length != 1) {
        throw const ReviewFailure('无法唯一确认有效独享订单和已验证入口，请刷新订单与订阅。');
      }
      order = matches.single;
    }
    if (route() != before) throw _changed;
    return PendingUpgradeSnapshot(
      fromVersion: fromVersion,
      fromBuildNumber: fromBuild,
      targetVersion: targetVersion,
      targetBuildNumber: targetBuild,
      accountEmail: before.account,
      subscriptionUrl: before.subscription,
      proxyMode: before.mode.name,
      selectedProxyName: selected ?? current,
      s5OrderId: order?.id?.toString(),
      s5ExpectedExitIp: order?.exitIp,
      s5GroupName: order == null ? null : selected,
      createdAt: DateTime.now(),
    );
  }

  Future<void> verify(PendingUpgradeSnapshot snapshot) async {
    final before = route();
    if (!snapshot.matchesAccount(before.account) ||
        !snapshot.matchesSubscription(before.subscription) ||
        snapshot.proxyMode != before.mode.name) {
      throw const ReviewFailure('请用原账号登录，恢复原订阅和代理模式后再复核。');
    }
    if (!snapshot.hadDedicatedS5) {
      if (isDedicatedRoute(snapshot.selectedProxyName) ||
          isDedicatedRoute(before.selection) ||
          snapshot.s5GroupName != null) {
        throw _changed;
      }
      return;
    }
    final group = snapshot.s5GroupName;
    if (snapshot.selectedProxyName != group) throw _changed;
    _requireS5(before, group, await groups());
    final rows = await orders();
    final matches = rows.where((o) => o.id?.toString() == snapshot.s5OrderId);
    if (matches.length != 1) {
      throw const ReviewFailure('找不到原独享订单，请确认订单有效后重试。');
    }
    final order = matches.single;
    Future<void> validate() async {
      final fresh = await groups();
      if (route() != before) throw _changed;
      _requireS5(before, group, fresh);
      final result = PostUpgradeVerifier.evaluate(
        snapshot: snapshot,
        currentAccountEmail: before.account,
        currentSubscriptionUrl: before.subscription,
        currentProxyMode: before.mode.name,
        hasActiveS5Order: order.canAccelerate,
        activeS5OrderId: order.id?.toString(),
        activeS5ExpectedExitIp: order.exitIp,
        parsedGuard: order.guard,
        s5GuardPayload: null,
        currentGroups: fresh,
        now: DateTime.now(),
      );
      if (result.status != PostUpgradeStatus.verified ||
          result.matchedS5GroupName != group) {
        throw const ReviewFailure('订单、固定 IP 或可用入口与升级前不符，请刷新后重试。');
      }
    }

    await validate();
    if (!await probe(order, group!)) {
      throw const ReviewFailure('未能实测确认原 S5 固定出口。请检查网络和独享订单后重试。');
    }
    // The active user, subscription, selector or guard may change in flight.
    await validate();
  }
}

/// Initialized before controller auto-run, including the Android tile isolate.
/// Never consume a failed review. A later retry uses fresh orders and groups.
class UpgradeGate {
  static const _reviewedBuildKey = 'cloud_reviewed_client_build_v1';
  static const _manualReviewKey = 'cloud_pending_manual_s5_v1';
  final notice = ValueNotifier<String?>(null);
  PendingUpgradeSnapshot? _pending;
  bool _bootstrap = false;
  bool _unreadable = false;
  String _version = '';
  int _build = 0;
  Future<bool>? _checking;
  bool handingOff = false;
  bool get needsReview => _pending != null || _bootstrap || _unreadable;
  bool get blocked => needsReview || handingOff;
  bool get checking => _checking != null;
  String get _identity => '$_version+$_build';

  Future<void> initialize(String version, int build, String? selection,
      {bool service = false}) async {
    _version = version;
    _build = build;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (service) await prefs.reload();
      final saved = await PostUpgradeVerifier.loadPendingSnapshot();
      if (saved != null) {
        // Android's system installer can be cancelled after handover. Keep
        // the record on disk in case the OS actually installs it later.
        if (version != saved.fromVersion || build != saved.fromBuildNumber) {
          _pending = saved;
        }
        return;
      }
      // First manual installation over an old client has no pre-update
      // snapshot. Revalidate the selected dedicated order before first use.
      if (prefs.getBool(_manualReviewKey) == true) {
        _bootstrap = true;
      } else if (prefs.getString(_reviewedBuildKey) != _identity) {
        _bootstrap = isDedicatedRoute(selection);
        if (_bootstrap &&
            !service &&
            !await prefs.setBool(_manualReviewKey, true)) {
          throw StateError('Manual review not saved');
        }
        if (!_bootstrap && !service) {
          await prefs.setString(_reviewedBuildKey, _identity);
        }
      }
    } catch (_) {
      _unreadable = true;
    }
  }

  Future<bool> check(UpgradeReview review, Future<void> Function() prepare) {
    if (handingOff) return Future.value(false);
    if (!needsReview) return Future.value(true);
    return _checking ??=
        _run(review, prepare).whenComplete(() => _checking = null);
  }

  Future<bool> _run(
      UpgradeReview review, Future<void> Function() prepare) async {
    try {
      if (_unreadable) throw const ReviewFailure('升级记录无法读取。请检查本地数据或重新选择线路。');
      notice.value = '正在复核升级前的代理设置…';
      if (_pending?.hadDedicatedS5 == true || _bootstrap) await prepare();
      if (_bootstrap && _pending == null) {
        final initial = await review.capture(
            fromVersion: '0.0.0',
            fromBuild: 0,
            targetVersion: _version,
            targetBuild: _build);
        if (!initial.hadDedicatedS5) throw UpgradeReview._changed;
        await PostUpgradeVerifier.savePendingSnapshot(initial);
        _pending = initial;
      }
      final saved = _pending!;
      if (!_bootstrap &&
          (_build < saved.targetBuildNumber ||
              _build <= saved.fromBuildNumber ||
              UpdateSecurity.compareVersionNames(
                      _version, saved.targetVersion) <
                  0)) {
        throw const ReviewFailure('当前版本与升级目标不符，已暂停自动连接。');
      }
      await review.verify(saved);
      await _clear();
      return true;
    } on ReviewFailure catch (error) {
      notice.value = error.message;
    } catch (_) {
      notice.value = '升级复核暂时无法完成，请检查网络和订阅后重试。';
    }
    return false;
  }

  Future<void> _clear() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_reviewedBuildKey, _identity)) {
      throw StateError('review state not saved');
    }
    if (prefs.containsKey(_manualReviewKey) &&
        !await prefs.remove(_manualReviewKey)) {
      throw StateError('manual review not cleared');
    }
    await PostUpgradeVerifier.clearPendingSnapshot();
    _bootstrap = _unreadable = false;
    _pending = null;
    notice.value = null;
  }

  /// Only the explicit, confirmed UI action can abandon a failed review.
  Future<void> abandon() async {
    if (!checking && !handingOff && needsReview) await _clear();
  }
}

/// New sessions only block during the actual installer hand-off. Stale
/// migration flags cannot prevent a normal launch, sign-in or update.
class InstallHandoff {
  bool handingOff = false;
  bool get blocked => handingOff;
  Future<void> clearLegacyReview() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in [UpgradeGate._manualReviewKey, UpgradeGate._reviewedBuildKey,
        PendingUpgradeSnapshot.storageKey]) {
        if (prefs.containsKey(key)) await prefs.remove(key);
      }
    } catch (_) {
      // Obsolete flags are never consulted by the active installer.
    }
  }
}
final upgradeGate = InstallHandoff();
