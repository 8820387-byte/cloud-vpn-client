import 'update_models.dart';

class UpdateCheckState {
  final bool isChecking;
  final bool hasUpdate;
  final String? currentVersion;
  final int? currentBuildNumber;
  final String? latestVersion;
  final int? latestBuildNumber;
  final String? updateUrl;
  final String? releaseNotes;
  final bool forceUpdate;
  final bool isLegacyGuidance;
  final UpdateChannel? channel;
  final UpdateArtifact? artifact;
  final String? sourceUrl;
  final String? error;

  // 应用内下载与安装交接状态
  final UpdateDownloadPhase downloadPhase;
  final double downloadProgress;
  final int downloadedBytes;
  final int totalBytes;
  final String? downloadedFilePath;
  final String? statusMessage;

  const UpdateCheckState({
    this.isChecking = false,
    this.hasUpdate = false,
    this.currentVersion,
    this.currentBuildNumber,
    this.latestVersion,
    this.latestBuildNumber,
    this.updateUrl,
    this.releaseNotes,
    this.forceUpdate = false,
    this.isLegacyGuidance = false,
    this.channel,
    this.artifact,
    this.sourceUrl,
    this.error,
    this.downloadPhase = UpdateDownloadPhase.idle,
    this.downloadProgress = 0,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.downloadedFilePath,
    this.statusMessage,
  });

  UpdateCheckState copyWith({
    bool? isChecking,
    bool? hasUpdate,
    String? currentVersion,
    int? currentBuildNumber,
    String? latestVersion,
    int? latestBuildNumber,
    String? updateUrl,
    String? releaseNotes,
    bool? forceUpdate,
    bool? isLegacyGuidance,
    UpdateChannel? channel,
    UpdateArtifact? artifact,
    String? sourceUrl,
    String? error,
    UpdateDownloadPhase? downloadPhase,
    double? downloadProgress,
    int? downloadedBytes,
    int? totalBytes,
    String? downloadedFilePath,
    String? statusMessage,
    bool clearUpdateInfo = false,
    bool clearDownloadInfo = false,
  }) {
    return UpdateCheckState(
      isChecking: isChecking ?? this.isChecking,
      hasUpdate: clearUpdateInfo ? false : (hasUpdate ?? this.hasUpdate),
      currentVersion: currentVersion ?? this.currentVersion,
      currentBuildNumber: currentBuildNumber ?? this.currentBuildNumber,
      latestVersion: clearUpdateInfo ? null : (latestVersion ?? this.latestVersion),
      latestBuildNumber: clearUpdateInfo ? null : (latestBuildNumber ?? this.latestBuildNumber),
      updateUrl: clearUpdateInfo ? null : (updateUrl ?? this.updateUrl),
      releaseNotes: clearUpdateInfo ? null : (releaseNotes ?? this.releaseNotes),
      forceUpdate: clearUpdateInfo ? false : (forceUpdate ?? this.forceUpdate),
      isLegacyGuidance: clearUpdateInfo ? false : (isLegacyGuidance ?? this.isLegacyGuidance),
      channel: clearUpdateInfo ? null : (channel ?? this.channel),
      artifact: clearUpdateInfo ? null : (artifact ?? this.artifact),
      sourceUrl: clearUpdateInfo ? null : (sourceUrl ?? this.sourceUrl),
      error: error,
      downloadPhase: clearDownloadInfo
          ? UpdateDownloadPhase.idle
          : (downloadPhase ?? this.downloadPhase),
      downloadProgress: clearDownloadInfo
          ? 0
          : (downloadProgress ?? this.downloadProgress),
      downloadedBytes: clearDownloadInfo
          ? 0
          : (downloadedBytes ?? this.downloadedBytes),
      totalBytes: clearDownloadInfo
          ? 0
          : (totalBytes ?? this.totalBytes),
      downloadedFilePath: clearDownloadInfo
          ? null
          : (downloadedFilePath ?? this.downloadedFilePath),
      statusMessage: clearDownloadInfo
          ? null
          : (statusMessage ?? this.statusMessage),
    );
  }
}
