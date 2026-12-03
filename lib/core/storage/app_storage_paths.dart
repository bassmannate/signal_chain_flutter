import 'dart:io';

/// Derives all persisted storage directories and files from a single root
/// directory (for example, Android `context.filesDir`).
class AppStoragePaths {
  final Directory storageRoot;
  final Directory presetsDir;
  final Directory setlistsDir;
  final Directory customEffectsDir;
  final Directory flstBackupsDir;
  final Directory zd2BackupsDir;
  final Directory zicBackupsDir;
  final File preferencesFile;
  final File hglMetadataCacheFile;

  const AppStoragePaths._({
    required this.storageRoot,
    required this.presetsDir,
    required this.setlistsDir,
    required this.customEffectsDir,
    required this.flstBackupsDir,
    required this.zd2BackupsDir,
    required this.zicBackupsDir,
    required this.preferencesFile,
    required this.hglMetadataCacheFile,
  });

  /// Constructs [AppStoragePaths] with `presets/`, `setlists/`,
  /// `custom_effects/`, `backups/flst_seq/`, `backups/zd2/`, `backups/zic/`,
  /// `preferences.json`, and `hgl_metadata_cache.json` located under [root].
  factory AppStoragePaths.fromRoot(Directory root) {
    final normalizedPath = _stripTrailingSeparators(root.path);
    final normalizedRoot = Directory(normalizedPath);
    final sep = Platform.pathSeparator;
    return AppStoragePaths._(
      storageRoot: normalizedRoot,
      presetsDir: Directory('$normalizedPath${sep}presets'),
      setlistsDir: Directory('$normalizedPath${sep}setlists'),
      customEffectsDir: Directory('$normalizedPath${sep}custom_effects'),
      flstBackupsDir: Directory(
        '$normalizedPath${sep}backups${sep}flst_seq',
      ),
      zd2BackupsDir: Directory(
        '$normalizedPath${sep}backups${sep}zd2',
      ),
      zicBackupsDir: Directory(
        '$normalizedPath${sep}backups${sep}zic',
      ),
      preferencesFile: File('$normalizedPath${sep}preferences.json'),
      hglMetadataCacheFile: File(
        '$normalizedPath${sep}hgl_metadata_cache.json',
      ),
    );
  }

  /// Resolves the platform-specific persistent data root directory matching
  /// `SignalChainApp`'s storage conventions on Linux (XDG), Windows (`APPDATA`),
  /// macOS (`Application Support`), and Android (`context.filesDir` via
  /// [androidStorageRoot]).
  static Directory resolveDataRoot({
    Directory? androidStorageRoot,
    Map<String, String>? environment,
    String? operatingSystem,
    Directory? systemTemp,
  }) {
    final env = environment ?? Platform.environment;
    final os = operatingSystem ?? Platform.operatingSystem;
    final temp = systemTemp ?? Directory.systemTemp;

    if (os == 'linux') {
      final xdgData = env['XDG_DATA_HOME'];
      if (xdgData != null && xdgData.isNotEmpty) {
        return Directory(
          '${_stripTrailingSeparators(xdgData)}/signal_chain_flutter',
        );
      }
      final home = _stripTrailingSeparators(env['HOME'] ?? '');
      return Directory('$home/.local/share/signal_chain_flutter');
    } else if (os == 'windows') {
      final appData = _stripTrailingSeparators(
        env['APPDATA'] ?? env['USERPROFILE'] ?? '',
      );
      return Directory('$appData/signal_chain_flutter');
    } else if (os == 'macos') {
      final home = _stripTrailingSeparators(env['HOME'] ?? '');
      return Directory(
        '$home/Library/Application Support/signal_chain_flutter',
      );
    } else if (os == 'android' && androidStorageRoot != null) {
      return Directory(_stripTrailingSeparators(androidStorageRoot.path));
    } else {
      return Directory(
        '${_stripTrailingSeparators(temp.path)}/signal_chain_flutter',
      );
    }
  }

  /// Derives all [AppStoragePaths] for the active (or specified) platform,
  /// using [androidStorageRoot] (`context.filesDir`) when running on Android.
  factory AppStoragePaths.forPlatform({
    Directory? androidStorageRoot,
    Map<String, String>? environment,
    String? operatingSystem,
    Directory? systemTemp,
  }) {
    return AppStoragePaths.fromRoot(
      resolveDataRoot(
        androidStorageRoot: androidStorageRoot,
        environment: environment,
        operatingSystem: operatingSystem,
        systemTemp: systemTemp,
      ),
    );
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

