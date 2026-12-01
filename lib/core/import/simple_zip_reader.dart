import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../protocols/sysex_codec.dart';
import 'import_file_system.dart';

/// Exception thrown when a `.ZIP` archive is malformed, encrypted, uses an
/// unsupported compression method, or fails integrity/size checks.
class SimpleZipException implements Exception {
  final String message;

  const SimpleZipException(this.message);

  @override
  String toString() => 'SimpleZipException: $message';
}

/// Single file extracted from a `.ZIP` archive by [SimpleZipReader].
class ZipExtractedFile {
  /// Archive-relative entry path (with forward slashes).
  final String entryPath;

  /// Plain basename of [entryPath] (e.g., `'SHMR_PLT.ZIC'`).
  final String baseName;

  /// Decompressed file bytes.
  final Uint8List bytes;

  const ZipExtractedFile({
    required this.entryPath,
    required this.baseName,
    required this.bytes,
  });
}

/// Zero-dependency pure-Dart `.ZIP` reader using `dart:io`'s built-in
/// `ZLibDecoder(raw: true)` (STORE method 0 and DEFLATE method 8).
///
/// Designed for extracting Zoom Handy Guitar Lab archives such as
/// `EffectIcon/ZIC/<STEM>.ZIP` and `ZDLF/<STEM>.ZIP` without third-party
/// packages.
class SimpleZipReader {
  SimpleZipReader._();

  static const int _eocdSignature = 0x06054B50;
  static const int _centralDirSignature = 0x02014B50;
  static const int _localHeaderSignature = 0x04034B50;
  static const int _methodStore = 0;
  static const int _methodDeflate = 8;

  static const int maxEntryCount = 256;
  static const int maxSingleFileBytes = 8 * 1024 * 1024;
  static const int maxTotalExtractedBytes = 16 * 1024 * 1024;

  /// Returns true when [bytes] starts with a ZIP local header (`PK\x03\x04`)
  /// or empty archive EOCD (`PK\x05\x06`) magic signature.
  static bool isZipBytes(Uint8List bytes) {
    if (bytes.length < 4) return false;
    return bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
            (bytes[2] == 0x05 && bytes[3] == 0x06));
  }

  /// Extracts all regular files from a standard `.ZIP` archive [zipBytes].
  ///
  /// Directories and macOS resource fork (`__MACOSX/`) entries are skipped.
  /// Throws [SimpleZipException] on corrupt archives, unsupported compression
  /// methods, encryption, CRC32 mismatches, or size limit violations.
  static List<ZipExtractedFile> extractFiles(Uint8List zipBytes) {
    if (zipBytes.length < 22) {
      throw const SimpleZipException('Archive is too small to be a valid .ZIP file.');
    }

    final bd = ByteData.sublistView(zipBytes);
    final eocdOffset = _findEocdOffset(zipBytes, bd);
    if (eocdOffset == -1) {
      throw const SimpleZipException('Invalid .ZIP file: missing End of Central Directory.');
    }

    final totalEntries = bd.getUint16(eocdOffset + 10, Endian.little);
    final centralDirSize = bd.getUint32(eocdOffset + 12, Endian.little);
    final centralDirOffset = bd.getUint32(eocdOffset + 16, Endian.little);

    if (totalEntries > maxEntryCount) {
      throw SimpleZipException(
        'Archive contains too many entries ($totalEntries; limit $maxEntryCount).',
      );
    }
    if (centralDirOffset > zipBytes.length ||
        centralDirOffset + centralDirSize > zipBytes.length) {
      throw const SimpleZipException(
        'Invalid .ZIP file: Central Directory extends past end of archive.',
      );
    }

    final results = <ZipExtractedFile>[];
    int cursor = centralDirOffset;
    int totalExtracted = 0;

    for (int i = 0; i < totalEntries; i++) {
      if (cursor + 46 > zipBytes.length) {
        throw const SimpleZipException(
          'Truncated .ZIP Central Directory entry.',
        );
      }
      final sig = bd.getUint32(cursor, Endian.little);
      if (sig != _centralDirSignature) {
        throw const SimpleZipException(
          'Corrupt .ZIP Central Directory entry signature.',
        );
      }

      final flags = bd.getUint16(cursor + 8, Endian.little);
      final method = bd.getUint16(cursor + 10, Endian.little);
      final expectedCrc = bd.getUint32(cursor + 16, Endian.little);
      final compressedSize = bd.getUint32(cursor + 20, Endian.little);
      final uncompressedSize = bd.getUint32(cursor + 24, Endian.little);
      final nameLen = bd.getUint16(cursor + 28, Endian.little);
      final extraLen = bd.getUint16(cursor + 30, Endian.little);
      final commentLen = bd.getUint16(cursor + 32, Endian.little);
      final localHeaderOffset = bd.getUint32(cursor + 42, Endian.little);

      final nameStart = cursor + 46;
      final nameEnd = nameStart + nameLen;
      final nextCursor = nameEnd + extraLen + commentLen;
      if (nextCursor > zipBytes.length) {
        throw const SimpleZipException(
          'Truncated .ZIP Central Directory filename or metadata.',
        );
      }

      final rawName = utf8.decode(
        Uint8List.sublistView(zipBytes, nameStart, nameEnd),
        allowMalformed: true,
      );
      cursor = nextCursor;

      final normalizedPath = rawName.replaceAll('\\', '/').trim();
      if (normalizedPath.isEmpty ||
          normalizedPath.endsWith('/') ||
          normalizedPath.startsWith('__MACOSX/') ||
          normalizedPath.contains('/__MACOSX/')) {
        continue;
      }

      final segments = normalizedPath.split('/');
      if (segments.any((s) => s == '..')) {
        throw SimpleZipException(
          'Refused unsafe archive entry path "$normalizedPath".',
        );
      }

      final baseName = ImportFileSystem.baseName(normalizedPath);
      if (baseName.isEmpty || baseName.startsWith('._')) {
        continue;
      }

      if ((flags & 0x0001) != 0) {
        throw SimpleZipException(
          'Encrypted .ZIP entry "$baseName" is not supported.',
        );
      }

      if (uncompressedSize > maxSingleFileBytes) {
        throw SimpleZipException(
          'Archive entry "$baseName" exceeds maximum allowed size ($uncompressedSize bytes).',
        );
      }
      if (totalExtracted + uncompressedSize > maxTotalExtractedBytes) {
        throw const SimpleZipException(
          'Archive exceeds maximum total extracted size limit.',
        );
      }

      if (localHeaderOffset + 30 > zipBytes.length) {
        throw SimpleZipException(
          'Corrupt .ZIP local header offset for "$baseName".',
        );
      }
      if (bd.getUint32(localHeaderOffset, Endian.little) !=
          _localHeaderSignature) {
        throw SimpleZipException(
          'Corrupt .ZIP local header signature for "$baseName".',
        );
      }

      final localNameLen = bd.getUint16(localHeaderOffset + 26, Endian.little);
      final localExtraLen = bd.getUint16(localHeaderOffset + 28, Endian.little);
      final dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
      final dataEnd = dataStart + compressedSize;
      if (dataEnd > zipBytes.length) {
        throw SimpleZipException(
          'Truncated .ZIP compressed payload for "$baseName".',
        );
      }

      final compressedSlice = Uint8List.sublistView(
        zipBytes,
        dataStart,
        dataEnd,
      );

      final Uint8List extracted;
      if (method == _methodStore) {
        extracted = Uint8List.fromList(compressedSlice);
      } else if (method == _methodDeflate) {
        try {
          extracted = Uint8List.fromList(
            ZLibDecoder(raw: true).convert(compressedSlice),
          );
        } catch (e) {
          throw SimpleZipException(
            'Failed to decompress "$baseName": $e',
          );
        }
      } else {
        throw SimpleZipException(
          'Unsupported .ZIP compression method ($method) for "$baseName".',
        );
      }

      if (extracted.length > maxSingleFileBytes ||
          totalExtracted + extracted.length > maxTotalExtractedBytes) {
        throw SimpleZipException(
          'Decompressed entry "$baseName" exceeds size limit.',
        );
      }
      if (uncompressedSize > 0 && extracted.length != uncompressedSize) {
        throw SimpleZipException(
          'Size mismatch for "$baseName": expected $uncompressedSize bytes, got ${extracted.length}.',
        );
      }
      if (expectedCrc != 0) {
        final actualCrc = SysexCodec.calculateCrc32(extracted);
        if (actualCrc != expectedCrc) {
          throw SimpleZipException(
            'CRC32 mismatch for "$baseName" inside .ZIP archive.',
          );
        }
      }

      totalExtracted += extracted.length;
      results.add(
        ZipExtractedFile(
          entryPath: normalizedPath,
          baseName: baseName,
          bytes: extracted,
        ),
      );
    }

    return List<ZipExtractedFile>.unmodifiable(results);
  }

  /// Creates a valid `.ZIP` archive containing [files] (using STORE or raw
  /// DEFLATE via `dart:io` `ZLibEncoder(raw: true)`), useful for tests.
  static Uint8List buildZip(
    Map<String, Uint8List> files, {
    bool deflate = true,
  }) {
    final localParts = BytesBuilder(copy: false);
    final centralDir = BytesBuilder(copy: false);
    int entryCount = 0;

    for (final entry in files.entries) {
      final nameBytes = utf8.encode(entry.key);
      final raw = entry.value;
      final crc = SysexCodec.calculateCrc32(raw);
      final method = deflate ? _methodDeflate : _methodStore;
      final payload = deflate
          ? Uint8List.fromList(ZLibEncoder(raw: true).convert(raw))
          : raw;
      final localOffset = localParts.length;

      final localHeader = ByteData(30);
      localHeader.setUint32(0, _localHeaderSignature, Endian.little);
      localHeader.setUint16(4, 20, Endian.little);
      localHeader.setUint16(6, 0, Endian.little);
      localHeader.setUint16(8, method, Endian.little);
      localHeader.setUint16(10, 0, Endian.little);
      localHeader.setUint16(12, 0, Endian.little);
      localHeader.setUint32(14, crc, Endian.little);
      localHeader.setUint32(18, payload.length, Endian.little);
      localHeader.setUint32(22, raw.length, Endian.little);
      localHeader.setUint16(26, nameBytes.length, Endian.little);
      localHeader.setUint16(28, 0, Endian.little);

      localParts.add(localHeader.buffer.asUint8List());
      localParts.add(nameBytes);
      localParts.add(payload);

      final cdHeader = ByteData(46);
      cdHeader.setUint32(0, _centralDirSignature, Endian.little);
      cdHeader.setUint16(4, 20, Endian.little);
      cdHeader.setUint16(6, 20, Endian.little);
      cdHeader.setUint16(8, 0, Endian.little);
      cdHeader.setUint16(10, method, Endian.little);
      cdHeader.setUint16(12, 0, Endian.little);
      cdHeader.setUint16(14, 0, Endian.little);
      cdHeader.setUint32(16, crc, Endian.little);
      cdHeader.setUint32(20, payload.length, Endian.little);
      cdHeader.setUint32(24, raw.length, Endian.little);
      cdHeader.setUint16(28, nameBytes.length, Endian.little);
      cdHeader.setUint16(30, 0, Endian.little);
      cdHeader.setUint16(32, 0, Endian.little);
      cdHeader.setUint16(34, 0, Endian.little);
      cdHeader.setUint16(36, 0, Endian.little);
      cdHeader.setUint32(38, 0, Endian.little);
      cdHeader.setUint32(42, localOffset, Endian.little);

      centralDir.add(cdHeader.buffer.asUint8List());
      centralDir.add(nameBytes);
      entryCount++;
    }

    final cdOffset = localParts.length;
    final cdBytes = centralDir.toBytes();

    final eocd = ByteData(22);
    eocd.setUint32(0, _eocdSignature, Endian.little);
    eocd.setUint16(4, 0, Endian.little);
    eocd.setUint16(6, 0, Endian.little);
    eocd.setUint16(8, entryCount, Endian.little);
    eocd.setUint16(10, entryCount, Endian.little);
    eocd.setUint32(12, cdBytes.length, Endian.little);
    eocd.setUint32(16, cdOffset, Endian.little);
    eocd.setUint16(20, 0, Endian.little);

    final out = BytesBuilder(copy: false)
      ..add(localParts.toBytes())
      ..add(cdBytes)
      ..add(eocd.buffer.asUint8List());
    return out.toBytes();
  }

  static int _findEocdOffset(Uint8List bytes, ByteData bd) {
    final minPos = bytes.length > 65557 ? bytes.length - 65557 : 0;
    for (int pos = bytes.length - 22; pos >= minPos; pos--) {
      if (bd.getUint32(pos, Endian.little) == _eocdSignature) {
        final commentLen = bd.getUint16(pos + 20, Endian.little);
        if (pos + 22 + commentLen == bytes.length) {
          return pos;
        }
      }
    }
    return -1;
  }
}

