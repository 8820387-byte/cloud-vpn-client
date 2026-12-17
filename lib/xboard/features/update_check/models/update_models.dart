import 'dart:convert';

import 'package:crypto/crypto.dart';

enum UpdateChannel {
  stable('stable'),
  beta('beta'),
  test('test');

  final String value;
  const UpdateChannel(this.value);

  static UpdateChannel? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final channel in values) {
      if (channel.value == normalized) return channel;
    }
    return null;
  }
}

enum UpdateInstallType {
  windowsInstaller('installer'),
  windowsPortable('portable'),
  androidApk('apk'),
  macosDmg('dmg'),
  unknown('unknown');

  final String value;
  const UpdateInstallType(this.value);

  static UpdateInstallType? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final type in values) {
      if (type.value == normalized) return type;
    }
    return null;
  }
}

enum UpdateDownloadPhase {
  idle,
  downloading,
  verifying,
  readyToInstall,
  installing,
  cancelled,
  error,
}

class AppRuntimeIdentity {
  final String versionName;
  final int buildNumber;
  final String platform;
  final String arch;
  final UpdateChannel channel;
  final UpdateInstallType installType;
  final String? signingCertSha256;

  const AppRuntimeIdentity({
    required this.versionName,
    required this.buildNumber,
    required this.platform,
    required this.arch,
    required this.channel,
    required this.installType,
    this.signingCertSha256,
  });

  Map<String, String> toQueryParameters() => {
        'version': versionName,
        'build': buildNumber.toString(),
        'platform': platform,
        'arch': arch,
        'channel': channel.value,
        'install_type': installType.value,
      };
}

class UpdateArtifact {
  final String platform;
  final String arch;
  final UpdateInstallType installType;
  final UpdateChannel channel;
  final String downloadUrl;
  final int size;
  final String sha256;
  final String? signingCertSha256;
  final String? fileName;

  const UpdateArtifact({
    required this.platform,
    required this.arch,
    required this.installType,
    required this.channel,
    required this.downloadUrl,
    required this.size,
    required this.sha256,
    this.signingCertSha256,
    this.fileName,
  });

  static UpdateArtifact? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final platform = raw['platform']?.toString().trim().toLowerCase() ?? '';
    final arch = raw['arch']?.toString().trim().toLowerCase() ?? '';
    final installType =
        UpdateInstallType.tryParse(raw['install_type']?.toString());
    final channel = UpdateChannel.tryParse(raw['channel']?.toString());
    final downloadUrl = raw['download_url']?.toString().trim() ?? '';
    final size = raw['size'] is int
        ? raw['size'] as int
        : int.tryParse(raw['size']?.toString() ?? '');
    final sha256 = raw['sha256']?.toString().trim().toLowerCase() ?? '';
    final cert = raw['signing_cert_sha256']?.toString().trim().toLowerCase();
    final fileName = raw['file_name']?.toString().trim();

    if (platform.isEmpty ||
        arch.isEmpty ||
        installType == null ||
        channel == null ||
        downloadUrl.isEmpty ||
        size == null ||
        size <= 0 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      return null;
    }

    if (cert != null &&
        cert.isNotEmpty &&
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(cert)) {
      return null;
    }

    return UpdateArtifact(
      platform: platform,
      arch: arch,
      installType: installType,
      channel: channel,
      downloadUrl: downloadUrl,
      size: size,
      sha256: sha256,
      signingCertSha256: (cert != null && cert.isNotEmpty) ? cert : null,
      fileName: (fileName != null && fileName.isNotEmpty) ? fileName : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'arch': arch,
        'install_type': installType.value,
        'channel': channel.value,
        'download_url': downloadUrl,
        'size': size,
        'sha256': sha256,
        if (signingCertSha256 != null) 'signing_cert_sha256': signingCertSha256,
        if (fileName != null) 'file_name': fileName,
      };
}

class SignedUpdateManifest {
  final int manifestVersion;
  final UpdateChannel channel;
  final String latestVersion;
  final int buildNumber;
  final int? minSupportedBuild;
  final bool forceUpdate;
  final String releaseNotes;
  final List<UpdateArtifact> artifacts;

  const SignedUpdateManifest({
    required this.manifestVersion,
    required this.channel,
    required this.latestVersion,
    required this.buildNumber,
    this.minSupportedBuild,
    required this.forceUpdate,
    required this.releaseNotes,
    required this.artifacts,
  });

  static SignedUpdateManifest? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final version = raw['manifest_version'];
    final channel = UpdateChannel.tryParse(raw['channel']?.toString());
    final latestVersion = raw['latest_version']?.toString().trim() ?? '';
    final buildNumber = raw['build_number'] is int
        ? raw['build_number'] as int
        : int.tryParse(raw['build_number']?.toString() ?? '');
    final minSupported = raw['min_supported_build'] is int
        ? raw['min_supported_build'] as int
        : int.tryParse(raw['min_supported_build']?.toString() ?? '');
    final forceUpdate = raw['force_update'];
    final releaseNotes = raw['release_notes']?.toString() ?? '';
    final rawArtifacts = raw['artifacts'];

    if (version != 2 ||
        channel == null ||
        latestVersion.isEmpty ||
        buildNumber == null ||
        buildNumber <= 0 ||
        forceUpdate is! bool ||
        rawArtifacts is! List) {
      return null;
    }

    final artifacts = <UpdateArtifact>[];
    for (final item in rawArtifacts) {
      final parsed = UpdateArtifact.tryParse(item);
      if (parsed == null) return null;
      artifacts.add(parsed);
    }

    return SignedUpdateManifest(
      manifestVersion: 2,
      channel: channel,
      latestVersion: latestVersion,
      buildNumber: buildNumber,
      minSupportedBuild: minSupported,
      forceUpdate: forceUpdate,
      releaseNotes: releaseNotes,
      artifacts: List.unmodifiable(artifacts),
    );
  }

  Map<String, dynamic> toJson() => {
        'manifest_version': manifestVersion,
        'channel': channel.value,
        'latest_version': latestVersion,
        'build_number': buildNumber,
        if (minSupportedBuild != null) 'min_supported_build': minSupportedBuild,
        'force_update': forceUpdate,
        'release_notes': releaseNotes,
        'artifacts': artifacts.map((a) => a.toJson()).toList(),
      };
}

class UpdateCheckResult {
  final String currentVersion;
  final int currentBuildNumber;
  final bool hasUpdate;
  final String latestVersion;
  final int? latestBuildNumber;
  final String updateUrl;
  final String releaseNotes;
  final bool forceUpdate;
  final bool isLegacyGuidance;
  final UpdateChannel? channel;
  final UpdateArtifact? artifact;
  final String? sourceUrl;

  const UpdateCheckResult({
    required this.currentVersion,
    required this.currentBuildNumber,
    required this.hasUpdate,
    required this.latestVersion,
    this.latestBuildNumber,
    required this.updateUrl,
    required this.releaseNotes,
    required this.forceUpdate,
    required this.isLegacyGuidance,
    this.channel,
    this.artifact,
    this.sourceUrl,
  });
}

class PendingUpgradeSnapshot {
  static const String storageKey = 'cloud_pending_upgrade_review_v1';

  final String fromVersion;
  final int fromBuildNumber;
  final String targetVersion;
  final int targetBuildNumber;
  final String? accountEmail;
  final String? subscriptionUrl;
  final String? _accountDigest;
  final String? _subscriptionDigest;
  final String? proxyMode;
  final String? selectedProxyName;
  final String? s5OrderId;
  final String? s5ExpectedExitIp;
  final String? s5GroupName;
  final DateTime createdAt;

  const PendingUpgradeSnapshot({
    required this.fromVersion,
    required this.fromBuildNumber,
    required this.targetVersion,
    required this.targetBuildNumber,
    this.accountEmail,
    this.subscriptionUrl,
    this.proxyMode,
    this.selectedProxyName,
    this.s5OrderId,
    this.s5ExpectedExitIp,
    this.s5GroupName,
    required this.createdAt,
    String? savedAccountDigest,
    String? savedSubscriptionDigest,
  })  : _accountDigest = savedAccountDigest,
        _subscriptionDigest = savedSubscriptionDigest;

  static String? _digest(String? value) => value == null || value.isEmpty
      ? null
      : sha256.convert(utf8.encode(value)).toString();

  String? get _account => _accountDigest ?? _digest(accountEmail);
  String? get _subscription => _subscriptionDigest ?? _digest(subscriptionUrl);
  bool matchesAccount(String? email) =>
      _account == null || _account == _digest(email);
  bool matchesSubscription(String? url) =>
      _subscription == null || _subscription == _digest(url);

  bool get hadDedicatedS5 =>
      s5OrderId != null &&
      s5OrderId!.isNotEmpty &&
      s5ExpectedExitIp != null &&
      s5ExpectedExitIp!.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'from_version': fromVersion,
        'from_build_number': fromBuildNumber,
        'target_version': targetVersion,
        'target_build_number': targetBuildNumber,
        'account_sha256': _account,
        'subscription_sha256': _subscription,
        'proxy_mode': proxyMode,
        'selected_proxy_name': selectedProxyName,
        's5_order_id': s5OrderId,
        's5_expected_exit_ip': s5ExpectedExitIp,
        's5_group_name': s5GroupName,
        'created_at': createdAt.toUtc().toIso8601String(),
      };

  static PendingUpgradeSnapshot? tryParse(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return null;
    try {
      final map = json.decode(rawJson);
      if (map is! Map<String, dynamic>) return null;
      final fromVersion = map['from_version']?.toString() ?? '';
      final fromBuild = map['from_build_number'] is int
          ? map['from_build_number'] as int
          : int.tryParse(map['from_build_number']?.toString() ?? '');
      final targetVersion = map['target_version']?.toString() ?? '';
      final targetBuild = map['target_build_number'] is int
          ? map['target_build_number'] as int
          : int.tryParse(map['target_build_number']?.toString() ?? '');
      final createdAt = DateTime.tryParse(map['created_at']?.toString() ?? '');
      final digest = RegExp(r'^[0-9a-f]{64}$');
      for (final field in ['account_sha256', 'subscription_sha256']) {
        if (!map.containsKey(field)) return null;
        final hash = map[field];
        if (hash != null && (hash is! String || !digest.hasMatch(hash))) {
          return null;
        }
      }
      final order = map['s5_order_id'];
      final exitIp = map['s5_expected_exit_ip'];
      final group = map['s5_group_name'];
      if (order != null || exitIp != null || group != null) {
        if (order is! String ||
            order.trim().isEmpty ||
            exitIp is! String ||
            exitIp.trim().isEmpty ||
            group is! String ||
            group.trim().isEmpty ||
            map['selected_proxy_name'] != group ||
            map['account_sha256'] == null ||
            map['subscription_sha256'] == null) {
          return null;
        }
      }
      if (map['from_version'] is! String ||
          map['target_version'] is! String ||
          fromVersion.trim().isEmpty ||
          fromBuild == null ||
          fromBuild < 0 ||
          targetVersion.trim().isEmpty ||
          targetBuild == null ||
          targetBuild < fromBuild ||
          createdAt == null) {
        return null;
      }
      return PendingUpgradeSnapshot(
        fromVersion: fromVersion,
        fromBuildNumber: fromBuild,
        targetVersion: targetVersion,
        targetBuildNumber: targetBuild,
        savedAccountDigest: map['account_sha256'] as String?,
        savedSubscriptionDigest: map['subscription_sha256'] as String?,
        proxyMode: map['proxy_mode']?.toString(),
        selectedProxyName: map['selected_proxy_name']?.toString(),
        s5OrderId: map['s5_order_id']?.toString(),
        s5ExpectedExitIp: map['s5_expected_exit_ip']?.toString(),
        s5GroupName: map['s5_group_name']?.toString(),
        createdAt: createdAt,
      );
    } catch (_) {
      return null;
    }
  }
}

enum PostUpgradeStatus {
  none,
  verified,
  stateIncomplete,
  s5VerificationFailed,
}

class PostUpgradeReviewResult {
  final PostUpgradeStatus status;
  final String message;
  final bool mustBlockAutoFallbackToNormalNodes;
  final String? matchedS5GroupName;

  const PostUpgradeReviewResult({
    required this.status,
    required this.message,
    this.mustBlockAutoFallbackToNormalNodes = false,
    this.matchedS5GroupName,
  });
}
