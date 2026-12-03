import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../diagnostics/app_diagnostics_log.dart';
import '../import/simple_zip_reader.dart';
import '../storage/app_storage_paths.dart';
import '../storage/custom_effect_repository.dart';
import '../storage/file_system_custom_effect_repository.dart';
import '../zd2/zd2_parser.dart';
import 'hgl_catalog.dart';

export 'hgl_catalog.dart' show HglArchiveErrorKind, HglArchiveException;

/// Immutable HTTP response returned by [HglHttpTransport.get].
class HglHttpResponse {
  final int statusCode;
  final Uint8List bodyBytes;
  final Map<String, String> headers;
  final String? reasonPhrase;

  const HglHttpResponse({
    required this.statusCode,
    required this.bodyBytes,
    this.headers = const {},
    this.reasonPhrase,
  });
}

/// Injectable HTTP GET transport contract for [HglArchiveClient].
abstract class HglHttpTransport {
  const HglHttpTransport();

  /// Executes an HTTP GET request for [uri] and returns the raw response.
  ///
  /// Transport-level failures (DNS, socket, TLS, timeout) should throw
  /// [HglArchiveException] with [HglArchiveErrorKind.networkUnreachable].
  Future<HglHttpResponse> get(
    Uri uri, {
    Duration? connectionTimeout,
    Duration? requestTimeout,
  });

  /// Releases underlying sockets/resources when the client is closed.
  void close({bool force = false}) {}
}

/// Zero-dependency `dart:io` [HttpClient] implementation of [HglHttpTransport].
class DartIoHglHttpTransport extends HglHttpTransport {
  static const Duration defaultConnectionTimeout = Duration(seconds: 10);
  static const Duration defaultRequestTimeout = Duration(seconds: 30);
  static const int defaultMaxResponseBytes = 16 * 1024 * 1024;
  static const String defaultUserAgent =
      'SignalChain/1.5 (Pure-Dart HGL Archive Client)';

  final Duration defaultConnTimeout;
  final Duration defaultReqTimeout;
  final int maxResponseBytes;
  final String userAgent;
  final HttpClient? _injectedClient;
  HttpClient? _ownedClient;

  DartIoHglHttpTransport({
    HttpClient? httpClient,
    Duration defaultConnectionTimeout = defaultConnectionTimeout,
    Duration defaultRequestTimeout = defaultRequestTimeout,
    this.maxResponseBytes = defaultMaxResponseBytes,
    this.userAgent = defaultUserAgent,
  }) : _injectedClient = httpClient,
       defaultConnTimeout = defaultConnectionTimeout,
       defaultReqTimeout = defaultRequestTimeout;

  HttpClient _getClient(Duration connTimeout) {
    final client = _injectedClient ?? (_ownedClient ??= HttpClient());
    client.connectionTimeout = connTimeout;
    return client;
  }

  @override
  Future<HglHttpResponse> get(
    Uri uri, {
    Duration? connectionTimeout,
    Duration? requestTimeout,
  }) async {
    final connTimeout = connectionTimeout ?? defaultConnTimeout;
    final reqTimeout = requestTimeout ?? defaultReqTimeout;
    final client = _getClient(connTimeout);

    try {
      final request = await client.getUrl(uri).timeout(reqTimeout);
      request.followRedirects = true;
      request.maxRedirects = 5;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, '*/*');

      final response = await request.close().timeout(reqTimeout);
      final bytes = await _readResponseBytes(response, uri, reqTimeout);

      final responseHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        if (values.isNotEmpty) {
          responseHeaders[name.toLowerCase()] = values.join(', ');
        }
      });

      return HglHttpResponse(
        statusCode: response.statusCode,
        bodyBytes: bytes,
        headers: Map<String, String>.unmodifiable(responseHeaders),
        reasonPhrase: response.reasonPhrase,
      );
    } on HglArchiveException {
      rethrow;
    } on TimeoutException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'Request timed out after ${reqTimeout.inSeconds}s.',
        uri: uri,
        cause: e,
      );
    } on SocketException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'Network unreachable: ${e.message}',
        uri: uri,
        cause: e,
      );
    } on HandshakeException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'TLS handshake failed: ${e.message}',
        uri: uri,
        cause: e,
      );
    } on TlsException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'TLS connection error: ${e.message}',
        uri: uri,
        cause: e,
      );
    } on HttpException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'HTTP transport error: ${e.message}',
        uri: uri,
        cause: e,
      );
    }
  }

  Future<Uint8List> _readResponseBytes(
    HttpClientResponse response,
    Uri uri,
    Duration reqTimeout,
  ) async {
    final builder = BytesBuilder(copy: false);
    int total = 0;

    final completer = Completer<Uint8List>();
    late final StreamSubscription<List<int>> sub;

    sub = response.listen(
      (chunk) {
        total += chunk.length;
        if (total > maxResponseBytes) {
          sub.cancel();
          if (!completer.isCompleted) {
            completer.completeError(
              HglArchiveException(
                kind: HglArchiveErrorKind.httpError,
                message:
                    'Response exceeded maximum allowed size ($maxResponseBytes bytes).',
                uri: uri,
                statusCode: response.statusCode,
              ),
            );
          }
          return;
        }
        builder.add(chunk);
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
      cancelOnError: true,
    );

    try {
      return await completer.future.timeout(
        reqTimeout,
        onTimeout: () {
          sub.cancel();
          throw TimeoutException('Timed out while reading HTTP response body.');
        },
      );
    } finally {
      // Subscription already finished or cancelled.
    }
  }

  @override
  void close({bool force = false}) {
    _ownedClient?.close(force: force);
    _ownedClient = null;
  }
}

/// Outcome of probing `<MODEL_DIR>/EffectIcon/ZIC/<STEM>.zip` (with `.ZIP`
/// fallback on HTTP 404).
enum HglIconDownloadStatus {
  /// Downloaded companion icon from `<STEM>.zip`.
  downloadedLowercaseZip,

  /// Downloaded companion icon from `<STEM>.ZIP` after `<STEM>.zip` returned 404.
  downloadedUppercaseZipFallback,

  /// Companion icon was not present (HTTP 404 on both paths or empty icon archive).
  notFound,
}

/// Result of downloading, validating, and saving a Zoom Handy Guitar Lab effect.
class HglEffectDownloadResult {
  final HglArchiveTarget target;
  final HglCatalogEntry catalogEntry;
  final ParsedZd2Effect parsedEffect;
  final CustomEffectEntry savedEntry;
  final String zd2FileName;
  final String? zicFileName;
  final Uint8List zd2Bytes;
  final Uint8List? zicBytes;
  final HglIconDownloadStatus iconStatus;
  final Uri zd2ArchiveUri;
  final Uri? zicArchiveUri;

  const HglEffectDownloadResult({
    required this.target,
    required this.catalogEntry,
    required this.parsedEffect,
    required this.savedEntry,
    required this.zd2FileName,
    this.zicFileName,
    required this.zd2Bytes,
    this.zicBytes,
    required this.iconStatus,
    required this.zd2ArchiveUri,
    this.zicArchiveUri,
  });

  /// True when a companion `.ZIC` icon was downloaded and paired with this effect.
  bool get hasZic => zicBytes != null && zicBytes!.isNotEmpty;
}

/// Local cache status for a single effect stem in [CustomEffectRepository].
class HglLocalCacheStatus {
  /// Normalized uppercase stem (e.g., `'SHMR_PLT'`).
  final String stem;

  /// Persisted custom-effect metadata record.
  final CustomEffectEntry entry;

  /// True when the raw `.ZD2` binary is present on disk/in repository.
  final bool hasZd2Binary;

  /// True when the paired companion `.ZIC` binary is present on disk/in repository.
  final bool hasZicIcon;

  const HglLocalCacheStatus({
    required this.stem,
    required this.entry,
    required this.hasZd2Binary,
    required this.hasZicIcon,
  });
}

/// Pure-Dart client for Zoom's public Handy Guitar Lab archive
/// (`https://www.zoom.co.jp/archive/GUITAR_LAB/`).
///
/// Queries `HGL_AllZDL.lst` catalog indexes, downloads and extracts `.ZD2` and
/// optional companion `.ZIC` archives using [SimpleZipReader], validates `.ZD2`
/// binaries via [Zd2Parser] prior to writing, and persists auto-paired files
/// into Signal Chain's local [CustomEffectRepository].
class HglArchiveClient {
  static const String logCategory = 'HglArchive';

  final Uri baseUri;
  final HglHttpTransport _transport;
  final bool _ownsTransport;
  final CustomEffectRepository customEffectRepository;
  final Duration connectionTimeout;
  final Duration requestTimeout;
  final AppDiagnosticsLog? diagnosticsLog;
  final DateTime Function() _clock;

  HglArchiveClient({
    Uri? baseUri,
    HglHttpTransport? transport,
    required this.customEffectRepository,
    this.connectionTimeout = DartIoHglHttpTransport.defaultConnectionTimeout,
    this.requestTimeout = DartIoHglHttpTransport.defaultRequestTimeout,
    this.diagnosticsLog,
    DateTime Function()? clock,
  }) : baseUri = HglArchiveTarget.normalizeBaseUri(
         baseUri ?? HglArchiveTarget.defaultBaseUri,
       ),
       _transport =
           transport ??
           DartIoHglHttpTransport(
             defaultConnectionTimeout: connectionTimeout,
             defaultRequestTimeout: requestTimeout,
           ),
       _ownsTransport = transport == null,
       _clock = clock ?? DateTime.now;

  /// Creates an [HglArchiveClient] writing directly into [customEffectsDirectory]
  /// via [FileSystemCustomEffectRepository] (matching manual `.ZD2`/`.ZIP` import).
  factory HglArchiveClient.forDirectory({
    required Directory customEffectsDirectory,
    Uri? baseUri,
    HglHttpTransport? transport,
    Duration connectionTimeout =
        DartIoHglHttpTransport.defaultConnectionTimeout,
    Duration requestTimeout = DartIoHglHttpTransport.defaultRequestTimeout,
    AppDiagnosticsLog? diagnosticsLog,
    DateTime Function()? clock,
  }) {
    return HglArchiveClient(
      baseUri: baseUri,
      transport: transport,
      customEffectRepository: FileSystemCustomEffectRepository.inDirectory(
        customEffectsDirectory,
      ),
      connectionTimeout: connectionTimeout,
      requestTimeout: requestTimeout,
      diagnosticsLog: diagnosticsLog,
      clock: clock,
    );
  }

  /// Creates an [HglArchiveClient] targeting the platform's default
  /// custom-effects library directory (Linux XDG, Windows APPDATA, macOS
  /// Application Support, or Android `context.filesDir` via [androidStorageRoot]).
  factory HglArchiveClient.forPlatformStorage({
    Directory? androidStorageRoot,
    Map<String, String>? environment,
    String? operatingSystem,
    Directory? systemTemp,
    Uri? baseUri,
    HglHttpTransport? transport,
    Duration connectionTimeout =
        DartIoHglHttpTransport.defaultConnectionTimeout,
    Duration requestTimeout = DartIoHglHttpTransport.defaultRequestTimeout,
    AppDiagnosticsLog? diagnosticsLog,
    DateTime Function()? clock,
  }) {
    final paths = AppStoragePaths.forPlatform(
      androidStorageRoot: androidStorageRoot,
      environment: environment,
      operatingSystem: operatingSystem,
      systemTemp: systemTemp,
    );
    return HglArchiveClient.forDirectory(
      customEffectsDirectory: paths.customEffectsDir,
      baseUri: baseUri,
      transport: transport,
      connectionTimeout: connectionTimeout,
      requestTimeout: requestTimeout,
      diagnosticsLog: diagnosticsLog,
      clock: clock,
    );
  }

  /// Fetches and parses `<MODEL_DIR>/HGL_AllZDL.lst` for [target].
  Future<HglCatalog> fetchCatalog(HglArchiveTarget target) async {
    final uri = target.catalogIndexUri(baseUri: baseUri);
    diagnosticsLog?.info(
      logCategory,
      'Fetching HGL catalog for ${target.displayName}: $uri',
    );

    final response = await _getRequired(uri);
    final rawText = utf8.decode(response.bodyBytes, allowMalformed: true);
    final entries = HglCatalogParser.parseLines(rawText, sourceUri: uri);

    diagnosticsLog?.info(
      logCategory,
      'Parsed ${entries.length} catalog entries for ${target.displayName}.',
    );

    return HglCatalog(
      target: target,
      entries: entries,
      sourceUri: uri,
      fetchedAt: _clock().toUtc(),
    );
  }

  /// Convenience wrapper around [downloadEffect] accepting a bare effect [stem].
  Future<HglEffectDownloadResult> downloadEffectByStem({
    required HglArchiveTarget target,
    required String stem,
  }) {
    final trimmed = stem.trim();
    return downloadEffect(
      target: target,
      entry: HglCatalogEntry(
        stem: trimmed,
        zipFileName: '$trimmed.ZIP',
      ),
    );
  }

  /// Downloads `<MODEL_DIR>/ZDLF/<zipFileName>` (preferring `entry.sourceUrl`
  /// when it points to the same archive host/path, otherwise `entry.zipFileName`,
  /// and automatically retrying the opposite `.zip` <-> `.ZIP` extension case on
  /// HTTP 404), extracts and validates `<STEM>.ZD2` via [SimpleZipReader] and
  /// [Zd2Parser] before touching disk, probes
  /// `<MODEL_DIR>/EffectIcon/ZIC/<STEM>.zip` (falling back to `.ZIP` on HTTP 404,
  /// treating 404 on both as non-fatal), and saves auto-paired files into
  /// [customEffectRepository].
  Future<HglEffectDownloadResult> downloadEffect({
    required HglArchiveTarget target,
    required HglCatalogEntry entry,
  }) async {
    final stem = entry.stem.trim();
    final primaryZd2ArchiveUri = _resolvePreferredZd2Uri(target, entry);

    diagnosticsLog?.info(
      logCategory,
      'Downloading ${target.displayName} effect "$stem" from $primaryZd2ArchiveUri',
    );

    // 1. Download <MODEL_DIR>/ZDLF/<zipFileName> (retrying opposite .zip/.ZIP
    //    casing on HTTP 404) and extract <STEM>.ZD2.
    final zd2Fetch = await _getZd2ArchiveWithCaseFallback(primaryZd2ArchiveUri);
    final zd2ArchiveUri = zd2Fetch.resolvedUri;
    final zd2ZipResponse = zd2Fetch.response;
    final extractedZd2Files = _extractZipOrThrow(
      zd2ZipResponse.bodyBytes,
      zd2ArchiveUri,
      label: entry.zipFileName,
    );

    final zd2Item = _selectMatchingFile(
      extractedZd2Files,
      expectedStem: stem,
      extension: '.zd2',
    );
    if (zd2Item == null || zd2Item.bytes.isEmpty) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.corruptZip,
        message:
            'Archive "${entry.zipFileName}" did not contain a valid .ZD2 effect file.',
        uri: zd2ArchiveUri,
      );
    }

    final extractedStem = CustomEffectEntry.extractStem(zd2Item.baseName);
    final zd2FileName = extractedStem.toUpperCase() == stem.toUpperCase()
        ? '$stem.ZD2'
        : zd2Item.baseName;
    final zd2Bytes = Uint8List.fromList(zd2Item.bytes);

    // 2. Validate extracted .ZD2 bytes with Zd2Parser BEFORE writing anything to disk.
    final ParsedZd2Effect parsed;
    try {
      parsed = Zd2Parser.parse(zd2Bytes, sourceFilename: zd2FileName);
    } on Zd2ParseException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.invalidZd2,
        message: 'Extracted "$zd2FileName" failed .ZD2 validation: ${e.message}',
        uri: zd2ArchiveUri,
        cause: e,
      );
    }

    if (!parsed.checksumValid && parsed.checksumWarning != null) {
      diagnosticsLog?.warn(
        logCategory,
        'Checksum warning for downloaded "$zd2FileName" (${parsed.effectId}): '
        '${parsed.checksumWarning}',
      );
    }

    // 3. Probe EffectIcon/ZIC/<STEM>.zip first; retry <STEM>.ZIP on HTTP 404;
    //    treat HTTP 404 on both as a non-fatal missing icon.
    final iconProbe = await _probeCompanionZic(target: target, stem: stem);

    // 4. Save auto-paired .ZD2 (and .ZIC when retrieved) into customEffectRepository.
    var customEntry = CustomEffectEntry.fromParsedZd2(
      parsed,
      importedAt: _clock().toUtc(),
    );

    String? savedZicFileName;
    if (iconProbe.zicBytes != null && iconProbe.zicBytes!.isNotEmpty) {
      savedZicFileName = CustomEffectEntry.deriveZicFilename(zd2FileName);
      customEntry = customEntry.copyWith(
        zicFilename: savedZicFileName,
        zicPath: 'binaries/${customEntry.sanitizedBinaryKey}.ZIC',
      );
    } else {
      // Preserve any previously attached local .ZIC metadata when the remote
      // icon path returned 404.
      try {
        final existingEntries = await customEffectRepository.loadAll();
        for (final existing in existingEntries) {
          if (existing.storageKey == customEntry.storageKey &&
              existing.hasZic) {
            customEntry = customEntry.copyWith(
              zicFilename: existing.zicFilename,
              zicPath: existing.zicPath,
            );
            break;
          }
        }
      } catch (_) {
        // Non-fatal: proceed with fresh entry persistence.
      }
    }

    try {
      await customEffectRepository.upsert(
        customEntry,
        rawBytes: zd2Bytes,
        zicBytes: iconProbe.zicBytes,
      );
    } catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.storageError,
        message: 'Failed to save "$zd2FileName" to local custom-effects library: $e',
        uri: zd2ArchiveUri,
        cause: e,
      );
    }

    diagnosticsLog?.info(
      logCategory,
      'Saved "$zd2FileName" (${parsed.effectId}, "${parsed.name}")'
      '${savedZicFileName != null ? ' + $savedZicFileName' : ' (no .ZIC icon)'}.',
    );

    return HglEffectDownloadResult(
      target: target,
      catalogEntry: entry,
      parsedEffect: parsed,
      savedEntry: customEntry,
      zd2FileName: zd2FileName,
      zicFileName: savedZicFileName,
      zd2Bytes: zd2Bytes,
      zicBytes: iconProbe.zicBytes,
      iconStatus: iconProbe.status,
      zd2ArchiveUri: zd2ArchiveUri,
      zicArchiveUri: iconProbe.archiveUri,
    );
  }

  /// Returns the set of normalized uppercase effect stems (e.g., `{'SHMR_PLT'}`)
  /// already cached in [customEffectRepository].
  ///
  /// When [requireBinary] is `true` (default), only stems whose `.ZD2` binary
  /// exists in local storage are included.
  Future<Set<String>> getCachedStems({bool requireBinary = true}) async {
    final statuses = await getCachedEffectStatus();
    final stems = <String>{};
    for (final entry in statuses.entries) {
      if (!requireBinary || entry.value.hasZd2Binary) {
        stems.add(entry.key);
      }
    }
    return Set<String>.unmodifiable(stems);
  }

  /// Returns true if [stem] (case-insensitive) is already cached locally.
  Future<bool> isStemCached(String stem, {bool requireBinary = true}) async {
    final normalized = stem.trim().toUpperCase();
    if (normalized.isEmpty) return false;
    final cached = await getCachedStems(requireBinary: requireBinary);
    return cached.contains(normalized);
  }

  /// Inspects [customEffectRepository] and returns per-uppercase-stem local
  /// cache status including `.ZD2` and companion `.ZIC` availability.
  Future<Map<String, HglLocalCacheStatus>> getCachedEffectStatus() async {
    final entries = await customEffectRepository.loadAll();
    final map = <String, HglLocalCacheStatus>{};

    for (final entry in entries) {
      final src = entry.sourceFilename?.trim();
      if (src == null || src.isEmpty) continue;
      final stem = CustomEffectEntry.extractStem(src).trim().toUpperCase();
      if (stem.isEmpty) continue;

      final hasZd2 = await customEffectRepository.hasBinary(
        entry.effectId,
        generationTag: entry.generationTag,
      );
      final hasZic = await customEffectRepository.hasZic(
        entry.effectId,
        generationTag: entry.generationTag,
      );

      final existing = map[stem];
      if (existing == null ||
          (!existing.hasZd2Binary && hasZd2) ||
          (existing.hasZd2Binary == hasZd2 && !existing.hasZicIcon && hasZic)) {
        map[stem] = HglLocalCacheStatus(
          stem: stem,
          entry: entry,
          hasZd2Binary: hasZd2,
          hasZicIcon: hasZic,
        );
      }
    }

    return Map<String, HglLocalCacheStatus>.unmodifiable(map);
  }

  /// Releases underlying HTTP resources if owned by this client.
  void close({bool force = false}) {
    if (_ownsTransport) {
      _transport.close(force: force);
    }
  }

  Future<HglHttpResponse> _getRequired(Uri uri) async {
    final response = await _getRaw(uri);
    if (response.statusCode != HttpStatus.ok) {
      throw _buildHttpErrorException(uri, response);
    }
    return response;
  }

  /// Resolves the preferred `ZDLF/` archive URI for [entry], preferring
  /// `entry.sourceUrl` when it targets the same archive host and base path,
  /// otherwise preserving `entry.zipFileName` under `<MODEL_DIR>/ZDLF/`.
  Uri _resolvePreferredZd2Uri(HglArchiveTarget target, HglCatalogEntry entry) {
    final sourceUrl = entry.sourceUrl;
    if (sourceUrl != null && _isSameArchiveHostAndPath(sourceUrl, baseUri)) {
      final lowerPath = sourceUrl.path.toLowerCase();
      if (lowerPath.endsWith('.zip') &&
          !sourceUrl.pathSegments.any((s) => s == '..') &&
          !lowerPath.contains('%2e%2e')) {
        final useBaseScheme = !sourceUrl.hasPort && !baseUri.hasPort;
        return sourceUrl.replace(
          scheme: useBaseScheme ? baseUri.scheme : sourceUrl.scheme,
        );
      }
    }

    final trimmedZipName = entry.zipFileName.trim();
    if (trimmedZipName.isNotEmpty &&
        trimmedZipName.toLowerCase().endsWith('.zip') &&
        !trimmedZipName.contains('/') &&
        !trimmedZipName.contains('\\') &&
        !trimmedZipName.contains('..')) {
      return target.zd2ZipUriForFileName(trimmedZipName, baseUri: baseUri);
    }

    return target.zd2ZipUri(entry.stem.trim(), baseUri: baseUri);
  }

  static bool _isSameArchiveHostAndPath(Uri candidate, Uri rootBase) {
    final scheme = candidate.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    if (candidate.host.isEmpty || rootBase.host.isEmpty) return false;
    if (candidate.host.toLowerCase() != rootBase.host.toLowerCase()) {
      return false;
    }
    final portsCompatible =
        candidate.port == rootBase.port ||
        (!candidate.hasPort && !rootBase.hasPort);
    if (!portsCompatible) return false;

    final normalizedBasePath = rootBase.path.endsWith('/')
        ? rootBase.path
        : '${rootBase.path}/';
    return candidate.path.startsWith(normalizedBasePath);
  }

  static Uri? _oppositeZipExtensionCaseUri(Uri uri) {
    final path = uri.path;
    if (path.length < 4) return null;
    final ext = path.substring(path.length - 4);
    if (ext.toLowerCase() != '.zip') return null;
    final toggledExt = ext == '.ZIP' ? '.zip' : '.ZIP';
    return uri.replace(path: '${path.substring(0, path.length - 4)}$toggledExt');
  }

  Future<({HglHttpResponse response, Uri resolvedUri})>
  _getZd2ArchiveWithCaseFallback(Uri primaryUri) async {
    final primaryResp = await _getRaw(primaryUri);
    if (primaryResp.statusCode == HttpStatus.ok) {
      return (response: primaryResp, resolvedUri: primaryUri);
    }

    if (primaryResp.statusCode == HttpStatus.notFound) {
      final fallbackUri = _oppositeZipExtensionCaseUri(primaryUri);
      if (fallbackUri != null && fallbackUri != primaryUri) {
        diagnosticsLog?.info(
          logCategory,
          'Effect archive "$primaryUri" returned 404; retrying "$fallbackUri".',
        );
        final fallbackResp = await _getRaw(fallbackUri);
        if (fallbackResp.statusCode == HttpStatus.ok) {
          return (response: fallbackResp, resolvedUri: fallbackUri);
        }
        throw _buildHttpErrorException(fallbackUri, fallbackResp);
      }
    }

    throw _buildHttpErrorException(primaryUri, primaryResp);
  }

  static HglArchiveException _buildHttpErrorException(
    Uri uri,
    HglHttpResponse response,
  ) {
    final reason = (response.reasonPhrase != null &&
            response.reasonPhrase!.trim().isNotEmpty)
        ? ' ${response.reasonPhrase!.trim()}'
        : '';
    return HglArchiveException(
      kind: HglArchiveErrorKind.httpError,
      message: 'Server returned HTTP ${response.statusCode}$reason.',
      uri: uri,
      statusCode: response.statusCode,
    );
  }

  Future<HglHttpResponse> _getRaw(Uri uri) async {
    try {
      return await _transport.get(
        uri,
        connectionTimeout: connectionTimeout,
        requestTimeout: requestTimeout,
      );
    } on HglArchiveException {
      rethrow;
    } on TimeoutException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'Request timed out: ${e.message ?? e}',
        uri: uri,
        cause: e,
      );
    } on SocketException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'Network unreachable: ${e.message}',
        uri: uri,
        cause: e,
      );
    } on HandshakeException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'TLS handshake failed: ${e.message}',
        uri: uri,
        cause: e,
      );
    } on TlsException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'TLS connection error: ${e.message}',
        uri: uri,
        cause: e,
      );
    } on HttpException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.networkUnreachable,
        message: 'HTTP transport error: ${e.message}',
        uri: uri,
        cause: e,
      );
    }
  }

  Future<({Uint8List? zicBytes, HglIconDownloadStatus status, Uri? archiveUri})>
  _probeCompanionZic({
    required HglArchiveTarget target,
    required String stem,
  }) async {
    final lowerUri = target.zicZipLowerUri(stem, baseUri: baseUri);
    final lowerResp = await _getRaw(lowerUri);

    if (lowerResp.statusCode == HttpStatus.ok) {
      final zicBytes = _extractZicFromZip(
        lowerResp.bodyBytes,
        lowerUri,
        expectedStem: stem,
      );
      if (zicBytes != null) {
        return (
          zicBytes: zicBytes,
          status: HglIconDownloadStatus.downloadedLowercaseZip,
          archiveUri: lowerUri,
        );
      }
      return (
        zicBytes: null,
        status: HglIconDownloadStatus.notFound,
        archiveUri: null,
      );
    }

    if (lowerResp.statusCode != HttpStatus.notFound) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.httpError,
        message:
            'Icon probe returned unexpected HTTP ${lowerResp.statusCode}.',
        uri: lowerUri,
        statusCode: lowerResp.statusCode,
      );
    }

    // HTTP 404 on lowercase .zip -> retry uppercase .ZIP.
    final upperUri = target.zicZipUpperUri(stem, baseUri: baseUri);
    diagnosticsLog?.info(
      logCategory,
      'Icon "$stem.zip" returned 404; retrying uppercase "$stem.ZIP".',
    );
    final upperResp = await _getRaw(upperUri);

    if (upperResp.statusCode == HttpStatus.ok) {
      final zicBytes = _extractZicFromZip(
        upperResp.bodyBytes,
        upperUri,
        expectedStem: stem,
      );
      if (zicBytes != null) {
        return (
          zicBytes: zicBytes,
          status: HglIconDownloadStatus.downloadedUppercaseZipFallback,
          archiveUri: upperUri,
        );
      }
      return (
        zicBytes: null,
        status: HglIconDownloadStatus.notFound,
        archiveUri: null,
      );
    }

    if (upperResp.statusCode == HttpStatus.notFound) {
      diagnosticsLog?.info(
        logCategory,
        'No companion .ZIC archive found for "$stem" (404 on both .zip and .ZIP); continuing without icon.',
      );
      return (
        zicBytes: null,
        status: HglIconDownloadStatus.notFound,
        archiveUri: null,
      );
    }

    throw HglArchiveException(
      kind: HglArchiveErrorKind.httpError,
      message:
          'Icon fallback probe returned unexpected HTTP ${upperResp.statusCode}.',
      uri: upperUri,
      statusCode: upperResp.statusCode,
    );
  }

  List<ZipExtractedFile> _extractZipOrThrow(
    Uint8List zipBytes,
    Uri uri, {
    required String label,
  }) {
    if (!SimpleZipReader.isZipBytes(zipBytes)) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.corruptZip,
        message: 'Downloaded "$label" is not a valid .ZIP archive.',
        uri: uri,
      );
    }
    try {
      return SimpleZipReader.extractFiles(zipBytes);
    } on SimpleZipException catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.corruptZip,
        message: 'Corrupt .ZIP archive "$label": ${e.message}',
        uri: uri,
        cause: e,
      );
    }
  }

  Uint8List? _extractZicFromZip(
    Uint8List zipBytes,
    Uri uri, {
    required String expectedStem,
  }) {
    final extracted = _extractZipOrThrow(
      zipBytes,
      uri,
      label: '$expectedStem icon archive',
    );
    final match = _selectMatchingFile(
      extracted,
      expectedStem: expectedStem,
      extension: '.zic',
    );
    if (match == null || match.bytes.isEmpty) {
      return null;
    }
    return Uint8List.fromList(match.bytes);
  }

  static ZipExtractedFile? _selectMatchingFile(
    List<ZipExtractedFile> files, {
    required String expectedStem,
    required String extension,
  }) {
    final lowerExt = extension.toLowerCase();
    final upperStem = expectedStem.toUpperCase();
    ZipExtractedFile? firstWithExtension;

    for (final file in files) {
      if (!file.baseName.toLowerCase().endsWith(lowerExt)) {
        continue;
      }
      firstWithExtension ??= file;
      final fileStem = CustomEffectEntry.extractStem(file.baseName).toUpperCase();
      if (fileStem == upperStem) {
        return file;
      }
    }
    return firstWithExtension;
  }
}
