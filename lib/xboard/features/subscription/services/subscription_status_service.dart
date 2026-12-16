import 'package:flutter/material.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';
import 'package:fl_clash/models/models.dart' as fl_models;
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/xboard/features/auth/auth.dart';

enum SubscriptionStatusType {
  valid,
  noSubscription,
  expired,
  exhausted,
  notLoggedIn,
}

class SubscriptionStatusResult {
  final SubscriptionStatusType type;
  final String Function(BuildContext) messageBuilder;
  final String? Function(BuildContext)? detailMessageBuilder;
  final DateTime? expiredAt;
  final int? remainingDays;
  final bool needsDialog;
  const SubscriptionStatusResult({
    required this.type,
    required this.messageBuilder,
    this.detailMessageBuilder,
    this.expiredAt,
    this.remainingDays,
    this.needsDialog = false,
  });
  String getMessage(BuildContext context) => messageBuilder(context);
  String? getDetailMessage(BuildContext context) =>
      detailMessageBuilder?.call(context);
  bool get shouldShowDialog => needsDialog;
}

class SubscriptionStatusService {
  static const SubscriptionStatusService _instance =
      SubscriptionStatusService._internal();
  factory SubscriptionStatusService() => _instance;
  const SubscriptionStatusService._internal();
  SubscriptionStatusResult checkSubscriptionStatus({
    required UserAuthState userState,
    fl_models.SubscriptionInfo? profileSubscriptionInfo,
  }) {
    if (!userState.isAuthenticated) {
      return SubscriptionStatusResult(
        type: SubscriptionStatusType.notLoggedIn,
        messageBuilder: (context) =>
            AppLocalizations.of(context).subscriptionNotLoggedIn,
        detailMessageBuilder: (context) =>
            AppLocalizations.of(context).subscriptionNotLoggedInDetail,
        needsDialog: false,
      );
    }
    final subscriptionInfo = userState.subscriptionInfo;
    if (subscriptionInfo == null) {
      return SubscriptionStatusResult(
        type: SubscriptionStatusType.noSubscription,
        messageBuilder: (context) =>
            AppLocalizations.of(context).subscriptionNoSubscription,
        detailMessageBuilder: (context) =>
            AppLocalizations.of(context).subscriptionNoSubscriptionDetail,
        needsDialog: true,
      );
    }
    final expiredAt =
        _getEffectiveExpiredAt(subscriptionInfo, profileSubscriptionInfo);
    final now = DateTime.now();
    final remainingDays = expiredAt?.difference(now).inDays;
    // 不足 24 小时只影响提示文字，实际到期以时间戳为准。
    if (expiredAt != null && !expiredAt.isAfter(now)) {
      return SubscriptionStatusResult(
        type: SubscriptionStatusType.expired,
        messageBuilder: (context) =>
            AppLocalizations.of(context).subscriptionExpired,
        detailMessageBuilder: (context) => AppLocalizations.of(context)
            .subscriptionExpiredDetail(_formatDate(expiredAt)),
        expiredAt: expiredAt,
        remainingDays: remainingDays,
        needsDialog: true,
      );
    }

    // 即将到期的提醒不能掩盖已耗尽的流量。
    final trafficStatus =
        _checkTrafficStatus(subscriptionInfo, profileSubscriptionInfo);
    if (trafficStatus != null) return trafficStatus;

    if (expiredAt != null && remainingDays != null && remainingDays <= 3) {
      final today = DateUtils.isSameDay(expiredAt, now);
      final days = remainingDays == 0 ? 1 : remainingDays;
      return SubscriptionStatusResult(
        type: SubscriptionStatusType.valid,
        messageBuilder: (context) => today
            ? AppLocalizations.of(context).subscriptionExpiresToday
            : AppLocalizations.of(context).subscriptionExpiringInDays,
        detailMessageBuilder: (context) => today
            ? AppLocalizations.of(context).subscriptionExpiresTodayDetail
            : AppLocalizations.of(context)
                .subscriptionExpiringInDaysDetail(days),
        expiredAt: expiredAt,
        remainingDays: remainingDays,
      );
    }
    return SubscriptionStatusResult(
      type: SubscriptionStatusType.valid,
      messageBuilder: (context) =>
          AppLocalizations.of(context).subscriptionValid,
      detailMessageBuilder: remainingDays != null
          ? (context) => AppLocalizations.of(context)
              .subscriptionValidDetail(remainingDays)
          : null,
      expiredAt: expiredAt,
      remainingDays: remainingDays,
      needsDialog: false,
    );
  }

  DateTime? _getEffectiveExpiredAt(
    SubscriptionData subscriptionInfo,
    fl_models.SubscriptionInfo? profileSubscriptionInfo,
  ) {
    // 续费或流量重置后，已下载配置中的上次快照可能仍显示过期或耗尽。
    if (subscriptionInfo.expiredAt != null) return subscriptionInfo.expiredAt;
    final expire = profileSubscriptionInfo?.expire ?? 0;
    return expire > 0
        ? DateTime.fromMillisecondsSinceEpoch(expire * 1000)
        : null;
  }

  SubscriptionStatusResult? _checkTrafficStatus(
    SubscriptionData subscriptionInfo,
    fl_models.SubscriptionInfo? profileSubscriptionInfo,
  ) {
    final hasPanelCounters = subscriptionInfo.transferEnable != null &&
        (subscriptionInfo.u != null || subscriptionInfo.d != null);
    final total = hasPanelCounters
        ? subscriptionInfo.transferEnable!
        : profileSubscriptionInfo?.total ?? 0;
    if (total <= 0) return null;
    final upload = hasPanelCounters
        ? subscriptionInfo.u ?? 0
        : profileSubscriptionInfo!.upload;
    final download = hasPanelCounters
        ? subscriptionInfo.d ?? 0
        : profileSubscriptionInfo!.download;
    // 用整数字节比较，不将余量告警当作停用条件。
    if (upload >= total - download) {
      return SubscriptionStatusResult(
        type: SubscriptionStatusType.exhausted,
        messageBuilder: (context) =>
            AppLocalizations.of(context).subscriptionTrafficExhausted,
        detailMessageBuilder: (context) =>
            AppLocalizations.of(context).subscriptionTrafficExhaustedDetail,
        needsDialog: true,
      );
    }
    return null;
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  bool shouldShowStartupDialog(SubscriptionStatusResult result) {
    return result.shouldShowDialog &&
        (result.type == SubscriptionStatusType.noSubscription ||
            result.type == SubscriptionStatusType.expired ||
            result.type == SubscriptionStatusType.exhausted);
  }
}

final subscriptionStatusService = SubscriptionStatusService();
