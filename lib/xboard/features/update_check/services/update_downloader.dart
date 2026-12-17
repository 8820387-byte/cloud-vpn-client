import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import '../models/update_models.dart';
import 'update_security.dart';

typedef UpdateDownloadProgressCallback = void Function(
  int receivedBytes,
  int totalBytes,
);

class UpdateDownloadCancelledException implements Exception {
  const UpdateDownloadCancelledException();
  @override
  String toString() => '更新下载已取消';
}

class UpdateDownloader {
  final Dio _dio;
  final bool allowLoopbackHttp;

  UpdateDownloader({
    Dio? dio,
    this.allowLoopbackHttp = false,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 60),
                followRedirects: false,
              ),
            );

  /// 下载更新包到临时 .part 文件，支持取消与重试；校验通过后才原子重命名为最终文件
  Future<File> downloadAndVerify({
    required UpdateArtifact artifact,
    required Directory updatesDir,
    CancelToken? cancelToken,
    UpdateDownloadProgressCallback? onProgress,
    void Function()? onVerifying,
  }) async {
    final uri = UpdateSecurity.validateDownloadUri(
      artifact.downloadUrl,
      allowLoopbackHttp: allowLoopbackHttp,
    );

    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    final safeName = _resolveSafeFileName(artifact);
    final partFile = File(p.join(updatesDir.path, '$safeName.part'));
    final finalFile = File(p.join(updatesDir.path, safeName));

    // 若本地已存在完整且通过校验的同一包，直接复用
    if (await finalFile.exists()) {
      try {
        await UpdateSecurity.verifyFileIntegrity(
          file: finalFile,
          expectedSize: artifact.size,
          expectedSha256: artifact.sha256,
        );
        onProgress?.call(artifact.size, artifact.size);
        return finalFile;
      } catch (_) {
        await _safeDelete(finalFile);
      }
    }

    await _safeDelete(partFile);

    try {
      final response = await _dio.getUri<ResponseBody>(
        uri,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          receiveDataWhenStatusError: false,
          validateStatus: (status) => status == 200,
        ),
      );
      final stream = response.data!.stream;
      final output = await partFile.open(mode: FileMode.write);
      try {
        var received = 0;
        await for (final chunk in stream) {
          if (cancelToken?.isCancelled == true) {
            throw const UpdateDownloadCancelledException();
          }
          received += chunk.length;
          if (received > artifact.size) {
            throw const UpdateSecurityException(
                'SIZE_MISMATCH', '下载包超过签名清单中的大小');
          }
          await output.writeFrom(chunk);
          onProgress?.call(received, artifact.size);
        }
      } finally {
        await output.close();
      }

      if (cancelToken?.isCancelled == true) {
        await _safeDelete(partFile);
        throw const UpdateDownloadCancelledException();
      }

      onVerifying?.call();
      await UpdateSecurity.verifyFileIntegrity(
        file: partFile,
        expectedSize: artifact.size,
        expectedSha256: artifact.sha256,
      );
      if (cancelToken?.isCancelled == true) {
        throw const UpdateDownloadCancelledException();
      }

      await _safeDelete(finalFile);
      return await partFile.rename(finalFile.path);
    } on DioException catch (e) {
      await _safeDelete(partFile);
      if (CancelToken.isCancel(e) || cancelToken?.isCancelled == true) {
        throw const UpdateDownloadCancelledException();
      }
      rethrow;
    } catch (_) {
      await _safeDelete(partFile);
      rethrow;
    }
  }

  String _resolveSafeFileName(UpdateArtifact artifact) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(artifact.sha256) ||
        artifact.size <= 0) {
      throw const UpdateSecurityException('INVALID_ARTIFACT', '无效的更新包摘要或大小');
    }
    final extension = switch (artifact.installType) {
      UpdateInstallType.windowsInstaller => 'exe',
      UpdateInstallType.windowsPortable => 'zip',
      UpdateInstallType.androidApk => 'apk',
      _ => throw const UpdateSecurityException(
          'UNSUPPORTED_INSTALL_TYPE', '不支持该安装包格式'),
    };
    return 'cloud-${artifact.sha256}.$extension';
  }

  Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // 忽略清理异常
    }
  }
}
