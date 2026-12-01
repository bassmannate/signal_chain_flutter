import 'dart:typed_data';

import '../storage/custom_effect_repository.dart';
import 'import_file_system.dart';
import 'simple_zip_reader.dart';

/// Result of locating a companion `.ZIC` icon payload for a `.ZD2` stem.
class ZicCompanionMatch {
  /// Original filename (or ZIP entry basename) of the matched `.ZIC` file.
  final String sourceFilename;

  /// Filesystem path of the `.ZIC` or `.ZIP` file where the icon was found.
  final String sourcePath;

  /// Non-empty raw `.ZIC` binary bytes.
  final Uint8List bytes;

  /// Whether the icon was extracted from a `.ZIP` archive.
  final bool fromZip;

  const ZicCompanionMatch({
    required this.sourceFilename,
    required this.sourcePath,
    required this.bytes,
    required this.fromZip,
  });
}

/// Summary of a bulk directory scan matching `.ZIC` icons to `NO ZIC` library entries.
class ZicFolderMatchResult {
  /// Directory that was scanned.
  final String directoryPath;

  /// Short display name of the scanned folder (e.g., `'zic'`).
  final String folderDisplayName;

  /// Total `NO ZIC` entries that were eligible for pairing.
  final int unmatchedEntryCount;

  /// Entries that already had a `.ZIC` attached and were left untouched.
  final int skippedAlreadyPairedCount;

  /// Newly matched `(entry, pairedZicFilename, match)` pairs ready to persist.
  final List<
      ({
        CustomEffectEntry entry,
        String pairedZicFilename,
        ZicCompanionMatch match,
      })> matchedPairs;

  const ZicFolderMatchResult({
    required this.directoryPath,
    required this.folderDisplayName,
    required this.unmatchedEntryCount,
    required this.skippedAlreadyPairedCount,
    required this.matchedPairs,
  });

  int get pairedCount => matchedPairs.length;

  /// Concise user-facing summary such as `"Paired 4 icons from zic/"`.
  String formatSummary() {
    final folderLabel =
        folderDisplayName.isEmpty ? directoryPath : '$folderDisplayName/';
    if (pairedCount == 0) {
      return 'No matching .ZIC icons found in $folderLabel.';
    }
    final iconWord = pairedCount == 1 ? 'icon' : 'icons';
    return 'Paired $pairedCount $iconWord from $folderLabel';
  }
}

/// Pure-Dart offline helper for locating companion `.ZIC` icons in adjacent
/// filesystem directories and batch-matching a `.ZIC` folder against existing
/// `CustomEffectEntry` records.
///
/// Degrades gracefully on platforms or paths where parent/sibling directory
/// access is unavailable (e.g., Android scoped storage or cache paths) — never
/// throws on unreadable directories or malformed `.ZIP` files.
class ZicCompanionFinder {
  ZicCompanionFinder._();

  static const Set<String> _zicAndZipExtensions = {'.zic', '.zip'};

  /// Searches adjacent filesystem folders relative to [zd2SourcePath] for a
  /// companion `.ZIC` icon matching [zd2Filename]'s stem (case-insensitively).
  ///
  /// Search priority order:
  /// 1. Same directory as [zd2SourcePath] (`./`).
  /// 2. Immediate `zic` / `ZIC` child folder (`./zic`, `./ZIC`).
  /// 3. Sibling `zic` / `ZIC` folders (`../zic`, `../ZIC`).
  /// 4. Handy Guitar Lab sibling layout (`../EffectIcon/ZIC`, `../../EffectIcon/ZIC`).
  ///
  /// Within each directory, direct `<STEM>.ZIC` files are checked before
  /// `<STEM>.ZIP` archives containing `<STEM>.ZIC`.
  static Future<ZicCompanionMatch?> findCompanionForZd2({
    required ImportFileSystem fileSystem,
    required String zd2SourcePath,
    required String zd2Filename,
  }) async {
    final targetStem = CustomEffectEntry.extractStem(zd2Filename).toLowerCase();
    if (targetStem.isEmpty) return null;

    final sameDir = await _safeParentDirectory(fileSystem, zd2SourcePath);
    if (sameDir == null || sameDir.isEmpty) return null;

    final parentDir = await _safeParentDirectory(fileSystem, sameDir);
    final grandParentDir = parentDir != null
        ? await _safeParentDirectory(fileSystem, parentDir)
        : null;

    final sep = fileSystem.pathSeparator;
    final candidateDirs = <String>[
      // 1. Same directory as the picked .ZD2 file.
      sameDir,
      // 2. Immediate zic / ZIC child folder.
      _joinPath(sameDir, ['zic'], sep),
      _joinPath(sameDir, ['ZIC'], sep),
      // 3. Sibling zic / ZIC folders.
      if (parentDir != null) _joinPath(parentDir, ['zic'], sep),
      if (parentDir != null) _joinPath(parentDir, ['ZIC'], sep),
      // 4. Handy Guitar Lab sibling layout.
      if (parentDir != null) _joinPath(parentDir, ['EffectIcon', 'ZIC'], sep),
      if (grandParentDir != null)
        _joinPath(grandParentDir, ['EffectIcon', 'ZIC'], sep),
    ];

    final visited = <String>{};
    for (final dir in candidateDirs) {
      if (!visited.add(dir)) continue;
      final match = await _findStemInDirectory(
        fileSystem: fileSystem,
        directoryPath: dir,
        targetLowerStem: targetStem,
        excludeSourcePath: zd2SourcePath,
      );
      if (match != null) return match;
    }

    return null;
  }

  /// Scans [directoryPath] for `.ZIC` files and `.ZIP` archives containing `.ZIC`
  /// files, returning a map keyed by lowercase stem.
  ///
  /// Direct `.ZIC` files take precedence over `.ZIP` entries with the same stem.
  /// Corrupt archives or unreadable files are skipped gracefully.
  static Future<Map<String, ZicCompanionMatch>> scanDirectoryForZics({
    required ImportFileSystem fileSystem,
    required String directoryPath,
  }) async {
    final entries = await _safeListDirectory(
      fileSystem,
      directoryPath,
      allowedExtensions: _zicAndZipExtensions,
    );
    if (entries == null || entries.isEmpty) {
      return const {};
    }

    final found = <String, ZicCompanionMatch>{};

    // Pass 1: Direct .ZIC files (preferred over .ZIP archives).
    for (final item in entries) {
      if (item.isDirectory) continue;
      if (!item.name.toLowerCase().endsWith('.zic')) continue;
      final stem = CustomEffectEntry.extractStem(item.name).toLowerCase();
      if (stem.isEmpty || found.containsKey(stem)) continue;

      final bytes = await _safeReadFileBytes(fileSystem, item.path);
      if (bytes == null || bytes.isEmpty) continue;
      found[stem] = ZicCompanionMatch(
        sourceFilename: item.name,
        sourcePath: item.path,
        bytes: bytes,
        fromZip: false,
      );
    }

    // Pass 2: .ZIP archives containing one or more .ZIC files.
    for (final item in entries) {
      if (item.isDirectory) continue;
      if (!item.name.toLowerCase().endsWith('.zip')) continue;

      final bytes = await _safeReadFileBytes(fileSystem, item.path);
      if (bytes == null || !SimpleZipReader.isZipBytes(bytes)) continue;

      List<ZipExtractedFile> extracted;
      try {
        extracted = SimpleZipReader.extractFiles(bytes);
      } catch (_) {
        continue;
      }

      for (final file in extracted) {
        if (!file.baseName.toLowerCase().endsWith('.zic') ||
            file.bytes.isEmpty) {
          continue;
        }
        final stem = CustomEffectEntry.extractStem(file.baseName).toLowerCase();
        if (stem.isEmpty || found.containsKey(stem)) continue;
        found[stem] = ZicCompanionMatch(
          sourceFilename: file.baseName,
          sourcePath: item.path,
          bytes: file.bytes,
          fromZip: true,
        );
      }
    }

    return found;
  }

  /// Matches `.ZIC` / `.ZIP` icons in [directoryPath] against [entries] that
  /// currently lack a `.ZIC` icon (`!hasZic(entry)`).
  ///
  /// Entries that already have a `.ZIC` attached are never overwritten.
  /// Preserves each entry's exact `.ZD2` base stem via
  /// [CustomEffectEntry.deriveZicFilename].
  static Future<ZicFolderMatchResult> matchDirectoryToEntries({
    required ImportFileSystem fileSystem,
    required String directoryPath,
    required Iterable<CustomEffectEntry> entries,
    bool Function(CustomEffectEntry entry)? isAlreadyPaired,
  }) async {
    final checkPaired = isAlreadyPaired ?? (e) => e.hasZic;
    final unmatched = <CustomEffectEntry>[];
    int skippedAlreadyPaired = 0;

    for (final entry in entries) {
      if (checkPaired(entry)) {
        skippedAlreadyPaired++;
      } else {
        unmatched.add(entry);
      }
    }

    final folderName = ImportFileSystem.baseName(directoryPath);
    if (unmatched.isEmpty) {
      return ZicFolderMatchResult(
        directoryPath: directoryPath,
        folderDisplayName: folderName,
        unmatchedEntryCount: 0,
        skippedAlreadyPairedCount: skippedAlreadyPaired,
        matchedPairs: const [],
      );
    }

    final zicMap = await scanDirectoryForZics(
      fileSystem: fileSystem,
      directoryPath: directoryPath,
    );

    final matchedPairs = <({
      CustomEffectEntry entry,
      String pairedZicFilename,
      ZicCompanionMatch match,
    })>[];

    for (final entry in unmatched) {
      final sourceName = entry.sourceFilename?.trim();
      if (sourceName == null || sourceName.isEmpty) continue;
      final lowerStem = CustomEffectEntry.extractStem(sourceName).toLowerCase();
      if (lowerStem.isEmpty) continue;

      final match = zicMap[lowerStem];
      if (match == null) continue;

      final pairedZicFilename = CustomEffectEntry.deriveZicFilename(sourceName);
      if (pairedZicFilename.isEmpty) continue;

      matchedPairs.add((
        entry: entry,
        pairedZicFilename: pairedZicFilename,
        match: match,
      ));
    }

    return ZicFolderMatchResult(
      directoryPath: directoryPath,
      folderDisplayName: folderName,
      unmatchedEntryCount: unmatched.length,
      skippedAlreadyPairedCount: skippedAlreadyPaired,
      matchedPairs: matchedPairs,
    );
  }

  static Future<ZicCompanionMatch?> _findStemInDirectory({
    required ImportFileSystem fileSystem,
    required String directoryPath,
    required String targetLowerStem,
    required String excludeSourcePath,
  }) async {
    final exists = await _safeDirectoryExists(fileSystem, directoryPath);
    if (!exists) return null;

    final entries = await _safeListDirectory(
      fileSystem,
      directoryPath,
      allowedExtensions: _zicAndZipExtensions,
    );
    if (entries == null || entries.isEmpty) return null;

    // Prefer direct <STEM>.ZIC match before <STEM>.ZIP archive match.
    for (final item in entries) {
      if (item.isDirectory || item.path == excludeSourcePath) continue;
      if (!item.name.toLowerCase().endsWith('.zic')) continue;
      if (CustomEffectEntry.extractStem(item.name).toLowerCase() !=
          targetLowerStem) {
        continue;
      }
      final bytes = await _safeReadFileBytes(fileSystem, item.path);
      if (bytes != null && bytes.isNotEmpty) {
        return ZicCompanionMatch(
          sourceFilename: item.name,
          sourcePath: item.path,
          bytes: bytes,
          fromZip: false,
        );
      }
    }

    for (final item in entries) {
      if (item.isDirectory || item.path == excludeSourcePath) continue;
      if (!item.name.toLowerCase().endsWith('.zip')) continue;
      if (CustomEffectEntry.extractStem(item.name).toLowerCase() !=
          targetLowerStem) {
        continue;
      }
      final bytes = await _safeReadFileBytes(fileSystem, item.path);
      if (bytes == null || !SimpleZipReader.isZipBytes(bytes)) continue;

      List<ZipExtractedFile> extracted;
      try {
        extracted = SimpleZipReader.extractFiles(bytes);
      } catch (_) {
        continue;
      }

      for (final file in extracted) {
        if (!file.baseName.toLowerCase().endsWith('.zic') ||
            file.bytes.isEmpty) {
          continue;
        }
        if (CustomEffectEntry.extractStem(file.baseName).toLowerCase() ==
            targetLowerStem) {
          return ZicCompanionMatch(
            sourceFilename: file.baseName,
            sourcePath: item.path,
            bytes: file.bytes,
            fromZip: true,
          );
        }
      }
    }

    return null;
  }

  static String _joinPath(
    String base,
    List<String> segments,
    String separator,
  ) {
    final trimmedBase = (base.length > 1 &&
            (base.endsWith('/') || base.endsWith('\\')))
        ? base.substring(0, base.length - 1)
        : base;
    if (trimmedBase == '/' || trimmedBase == '\\') {
      return '$trimmedBase${segments.join(separator)}';
    }
    return '$trimmedBase$separator${segments.join(separator)}';
  }

  static Future<String?> _safeParentDirectory(
    ImportFileSystem fileSystem,
    String path,
  ) async {
    try {
      return await fileSystem.parentDirectory(path);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _safeDirectoryExists(
    ImportFileSystem fileSystem,
    String path,
  ) async {
    try {
      return await fileSystem.directoryExists(path);
    } catch (_) {
      return false;
    }
  }

  static Future<List<ImportFsEntry>?> _safeListDirectory(
    ImportFileSystem fileSystem,
    String path, {
    Set<String>? allowedExtensions,
  }) async {
    try {
      return await fileSystem.listDirectory(
        path,
        allowedExtensions: allowedExtensions,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> _safeReadFileBytes(
    ImportFileSystem fileSystem,
    String path,
  ) async {
    try {
      return await fileSystem.readFileBytes(path);
    } catch (_) {
      return null;
    }
  }
}

