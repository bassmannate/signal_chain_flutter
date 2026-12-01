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

  const AppStoragePaths._({
    required this.storageRoot,
    required this.presetsDir,
    required this.setlistsDir,
    required this.customEffectsDir,
    required this.flstBackupsDir,
    required this.zd2BackupsDir,
    required this.zicBackupsDir,
    required this.preferencesFile,
  });

  /// Constructs [AppStoragePaths] with `presets/`, `setlists/`,
  /// `custom_effects/`, `backups/flst_seq/`, `backups/zd2/`, `backups/zic/`,
  /// and `preferences.json` located under [root].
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

