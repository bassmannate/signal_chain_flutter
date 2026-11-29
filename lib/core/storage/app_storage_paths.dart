import 'dart:io';

/// Derives all persisted storage directories and files from a single root
/// directory (for example, Android `context.filesDir`).
class AppStoragePaths {
  final Directory storageRoot;
  final Directory presetsDir;
  final Directory setlistsDir;
  final Directory customEffectsDir;
  final File preferencesFile;

  const AppStoragePaths._({
    required this.storageRoot,
    required this.presetsDir,
    required this.setlistsDir,
    required this.customEffectsDir,
    required this.preferencesFile,
  });

  /// Constructs [AppStoragePaths] with `presets/`, `setlists/`,
  /// `custom_effects/`, and `preferences.json` located under [root].
  factory AppStoragePaths.fromRoot(Directory root) {
    final normalizedPath = _stripTrailingSeparators(root.path);
    final normalizedRoot = Directory(normalizedPath);
    return AppStoragePaths._(
      storageRoot: normalizedRoot,
      presetsDir: Directory('$normalizedPath${Platform.pathSeparator}presets'),
      setlistsDir: Directory('$normalizedPath${Platform.pathSeparator}setlists'),
      customEffectsDir: Directory(
        '$normalizedPath${Platform.pathSeparator}custom_effects',
      ),
      preferencesFile: File(
        '$normalizedPath${Platform.pathSeparator}preferences.json',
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

