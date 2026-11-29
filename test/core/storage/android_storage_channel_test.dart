import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/diagnostics/app_diagnostics_log.dart';
import 'package:signal_chain_flutter/core/storage/android_storage_channel.dart';
import 'package:signal_chain_flutter/core/storage/app_storage_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(AndroidStorageChannel.channelName);

  late Directory fakeTempRoot;
  late AppDiagnosticsLog log;

  setUp(() {
    fakeTempRoot = Directory.systemTemp.createTempSync('sc_android_chan_test_');
    log = AppDiagnosticsLog(mirrorToDebugPrint: false);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (fakeTempRoot.existsSync()) {
      fakeTempRoot.deleteSync(recursive: true);
    }
  });

  group('AndroidStorageChannel', () {
    test('returns resolved filesDir and logs info when channel succeeds', () async {
      final expectedPath = '/data/user/0/com.bassmannate.signal_chain_flutter/files';
      String? invokedMethod;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            invokedMethod = call.method;
            return expectedPath;
          });

      final storageChannel = AndroidStorageChannel(
        diagnosticsLog: log,
        tempDirectoryProvider: () => fakeTempRoot,
      );
      final resolution = await storageChannel.resolveStorageRoot();

      expect(invokedMethod, equals(AndroidStorageChannel.getFilesDirMethod));
      expect(resolution.usedFallback, isFalse);
      expect(resolution.fallbackReason, isNull);
      expect(resolution.storageRoot.path, equals(expectedPath));
      expect(log.entries, hasLength(1));
      expect(log.entries.single.level, equals(DiagnosticLogLevel.info));
      expect(log.entries.single.category, equals('Storage'));
      expect(log.entries.single.message, contains(expectedPath));
    });

    test('falls back to temp path and logs warning on MissingPluginException', () async {
      // No mock handler registered -> TestDefaultBinaryMessenger throws MissingPluginException.
      final storageChannel = AndroidStorageChannel(
        diagnosticsLog: log,
        tempDirectoryProvider: () => fakeTempRoot,
      );
      final resolution = await storageChannel.resolveStorageRoot();

      expect(resolution.usedFallback, isTrue);
      expect(resolution.fallbackReason, contains('MissingPluginException'));
      expect(
        resolution.storageRoot.path,
        equals('${fakeTempRoot.path}${Platform.pathSeparator}signal_chain_flutter'),
      );
      expect(log.entries, hasLength(1));
      expect(log.entries.single.level, equals(DiagnosticLogLevel.warn));
      expect(log.entries.single.category, equals('Storage'));
    });

    test('falls back to temp path and logs warning on PlatformException', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(
              code: 'UNAVAILABLE',
              message: 'filesDir unavailable',
            );
          });

      final storageChannel = AndroidStorageChannel(
        diagnosticsLog: log,
        tempDirectoryProvider: () => fakeTempRoot,
      );
      final resolution = await storageChannel.resolveStorageRoot();

      expect(resolution.usedFallback, isTrue);
      expect(resolution.fallbackReason, contains('PlatformException'));
      expect(resolution.storageRoot.path, equals(storageChannel.legacyTempRoot().path));
      expect(log.entries.single.level, equals(DiagnosticLogLevel.warn));
      expect(log.entries.single.category, equals('Storage'));
    });

    test('falls back to temp path on null or empty string responses', () async {
      for (final response in <String?>[null, '', '   ']) {
        log.clear();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async => response);

        final storageChannel = AndroidStorageChannel(
          diagnosticsLog: log,
          tempDirectoryProvider: () => fakeTempRoot,
        );
        final resolution = await storageChannel.resolveStorageRoot();

        expect(resolution.usedFallback, isTrue);
        expect(resolution.storageRoot.path, equals(storageChannel.legacyTempRoot().path));
        expect(log.entries.single.level, equals(DiagnosticLogLevel.warn));
      }
    });
  });

  group('AppStoragePaths', () {
    test('derives presets, setlists, custom_effects, and preferences.json from a single root', () {
      final root = Directory('${fakeTempRoot.path}${Platform.pathSeparator}files${Platform.pathSeparator}');
      final paths = AppStoragePaths.fromRoot(root);
      final sep = Platform.pathSeparator;

      expect(paths.storageRoot.path, equals('${fakeTempRoot.path}${sep}files'));
      expect(paths.presetsDir.path, equals('${fakeTempRoot.path}${sep}files${sep}presets'));
      expect(paths.setlistsDir.path, equals('${fakeTempRoot.path}${sep}files${sep}setlists'));
      expect(
        paths.customEffectsDir.path,
        equals('${fakeTempRoot.path}${sep}files${sep}custom_effects'),
      );
      expect(
        paths.preferencesFile.path,
        equals('${fakeTempRoot.path}${sep}files${sep}preferences.json'),
      );
    });
  });

  group('MainActivity Kotlin storage channel contract', () {
    test('registers storage MethodChannel while preserving existing MIDI channels', () {
      final mainActivity = File(
        '${Directory.current.path}/android/app/src/main/kotlin/com/bassmannate/signal_chain_flutter/MainActivity.kt',
      );
      expect(mainActivity.existsSync(), isTrue);
      final source = mainActivity.readAsStringSync();

      expect(source, contains('"com.bassmannate.signal_chain_flutter/storage"'));
      expect(source, contains('"getFilesDir"'));
      expect(source, contains('applicationContext.filesDir.absolutePath'));
      expect(source, contains('result.notImplemented()'));
      expect(source, contains('"signal_chain/midi_command"'));
      expect(source, contains('"signal_chain/midi_rx"'));
    });
  });
}

