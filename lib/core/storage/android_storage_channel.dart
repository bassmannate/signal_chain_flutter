import 'dart:io';

import 'package:flutter/services.dart';

import '../diagnostics/app_diagnostics_log.dart';

/// Result of resolving the Android persistent storage root.
class AndroidStorageResolution {
  final Directory storageRoot;
  final bool usedFallback;
  final String? fallbackReason;

  const AndroidStorageResolution({
    required this.storageRoot,
    required this.usedFallback,
    this.fallbackReason,
  });
}

/// Zero-dependency MethodChannel bridge to query Android `context.filesDir`
/// with graceful fallback to [Directory.systemTemp].
class AndroidStorageChannel {
  static const String channelName =
      'com.bassmannate.signal_chain_flutter/storage';
  static const String getFilesDirMethod = 'getFilesDir';
  static const String legacySubdirName = 'signal_chain_flutter';
  static const String logCategory = 'Storage';

  final MethodChannel _channel;
  final AppDiagnosticsLog _diagnosticsLog;
  final Directory Function() _tempDirectoryProvider;

  AndroidStorageChannel({
    MethodChannel? channel,
    AppDiagnosticsLog? diagnosticsLog,
    Directory Function()? tempDirectoryProvider,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _diagnosticsLog = diagnosticsLog ?? AppDiagnosticsLog.instance,
       _tempDirectoryProvider =
           tempDirectoryProvider ?? (() => Directory.systemTemp);

  /// Legacy Android temporary storage root used before `context.filesDir`
  /// persistence was introduced.
  Directory legacyTempRoot() {
    final tempPath = _stripTrailingSeparators(_tempDirectoryProvider().path);
    return Directory('$tempPath${Platform.pathSeparator}$legacySubdirName');
  }

  /// Queries Android `applicationContext.filesDir.absolutePath` over the
  /// platform channel, falling back to [legacyTempRoot] on plugin or platform
  /// failures.
  Future<AndroidStorageResolution> resolveStorageRoot() async {
    try {
      final rawPath = await _channel.invokeMethod<String>(getFilesDirMethod);
      final trimmed = rawPath?.trim();
      if (trimmed != null && trimmed.isNotEmpty) {
        _diagnosticsLog.info(
          logCategory,
          'Resolved Android persistent storage root: $trimmed',
        );
        return AndroidStorageResolution(
          storageRoot: Directory(trimmed),
          usedFallback: false,
        );
      }

      final fallback = legacyTempRoot();
      const reason = 'Android storage channel returned null or empty path';
      _diagnosticsLog.warn(
        logCategory,
        '$reason; falling back to ${fallback.path}',
      );
      return AndroidStorageResolution(
        storageRoot: fallback,
        usedFallback: true,
        fallbackReason: reason,
      );
    } on MissingPluginException catch (e) {
      final fallback = legacyTempRoot();
      final reason = 'MissingPluginException on $channelName: ${e.message ?? e}';
      _diagnosticsLog.warn(
        logCategory,
        '$reason; falling back to ${fallback.path}',
      );
      return AndroidStorageResolution(
        storageRoot: fallback,
        usedFallback: true,
        fallbackReason: reason,
      );
    } on PlatformException catch (e) {
      final fallback = legacyTempRoot();
      final reason =
          'PlatformException (${e.code}) on $channelName: ${e.message ?? e}';
      _diagnosticsLog.warn(
        logCategory,
        '$reason; falling back to ${fallback.path}',
      );
      return AndroidStorageResolution(
        storageRoot: fallback,
        usedFallback: true,
        fallbackReason: reason,
      );
    } catch (e) {
      final fallback = legacyTempRoot();
      final reason = 'Unexpected error resolving Android storage: $e';
      _diagnosticsLog.warn(
        logCategory,
        '$reason; falling back to ${fallback.path}',
      );
      return AndroidStorageResolution(
        storageRoot: fallback,
        usedFallback: true,
        fallbackReason: reason,
      );
    }
  }

  static String _stripTrailingSeparators(String path) {
    if (path.length <= 1) return path;
    var end = path.length;
    while (end > 1 && (path[end - 1] == '/' || path[end - 1] == '\\')) {
      end--;
    }
    return path.substring(0, end);
  }
}

