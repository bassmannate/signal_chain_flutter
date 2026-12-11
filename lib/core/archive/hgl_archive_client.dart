import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../models/device_family.dart';
import '../../protocols/catalogs/effect_catalog.dart';
import '../../protocols/catalogs/zoom_ms_plus_catalog.dart';
import '../diagnostics/app_diagnostics_log.dart';
import '../import/simple_zip_reader.dart';
import '../storage/app_storage_paths.dart';
import '../storage/custom_effect_repository.dart';
import '../storage/file_system_custom_effect_repository.dart';
import '../zd2/zd2_parser.dart';
import '../zd2/zem_effect_database.dart';
import 'hgl_catalog.dart';
import 'hgl_metadata_cache.dart';

export 'hgl_catalog.dart' show HglArchiveErrorKind, HglArchiveException;
export 'hgl_metadata_cache.dart' show HglEffectMetadata, HglMetadataCache;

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
  final HglMetadataCache metadataCache;
  final ZemEffectDatabase? zemDatabase;
  final Duration connectionTimeout;
  final Duration requestTimeout;
  final AppDiagnosticsLog? diagnosticsLog;
  final DateTime Function() _clock;

  HglArchiveClient({
    Uri? baseUri,
    HglHttpTransport? transport,
    required this.customEffectRepository,
    HglMetadataCache? metadataCache,
    this.zemDatabase,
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
       metadataCache =
           metadataCache ?? _defaultMetadataCacheFor(customEffectRepository),
       _clock = clock ?? DateTime.now;

  static HglMetadataCache _defaultMetadataCacheFor(
    CustomEffectRepository repository,
  ) {
    if (repository is FileSystemCustomEffectRepository) {
      final parentDir = repository.storageFile.parent;
      final normalized = parentDir.path.replaceAll('\\', '/');
      final lastSlash = normalized.lastIndexOf('/');
      final baseName = lastSlash == -1
          ? normalized
          : normalized.substring(lastSlash + 1);
      final targetDir = baseName.toLowerCase() == 'custom_effects'
          ? parentDir.parent
          : parentDir;
      return HglMetadataCache.inDirectory(targetDir);
    }
    return HglMetadataCache.inMemory();
  }

  /// Creates an [HglArchiveClient] writing directly into [customEffectsDirectory]
  /// via [FileSystemCustomEffectRepository] (matching manual `.ZD2`/`.ZIP` import).
  factory HglArchiveClient.forDirectory({
    required Directory customEffectsDirectory,
    File? metadataCacheFile,
    HglMetadataCache? metadataCache,
    ZemEffectDatabase? zemDatabase,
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
      metadataCache:
          metadataCache ??
          (metadataCacheFile != null
              ? HglMetadataCache(file: metadataCacheFile)
              : null),
      zemDatabase: zemDatabase,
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
    HglMetadataCache? metadataCache,
    ZemEffectDatabase? zemDatabase,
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
      metadataCache:
          metadataCache ?? HglMetadataCache(file: paths.hglMetadataCacheFile),
      zemDatabase: zemDatabase,
      baseUri: baseUri,
      transport: transport,
      connectionTimeout: connectionTimeout,
      requestTimeout: requestTimeout,
      diagnosticsLog: diagnosticsLog,
      clock: clock,
    );
  }

  /// Applies [metadata] to [entry], filling missing `displayName` (or replacing
  /// a raw stem-only / placeholder label) and `description`.
  ///
  /// Never overwrites a human-readable `displayName` with a stem-identical
  /// string (`displayName.toUpperCase() == stem.toUpperCase()`).
  ///
  /// When [overwrite] is `true` (used by `forceRefresh`), replaces existing
  /// `displayName` (when [metadata] supplies a non-stem-identical name) and
  /// `description` fields with the freshly resolved values.
  static HglCatalogEntry applyMetadataToEntry(
    HglCatalogEntry entry,
    HglEffectMetadata? metadata, {
    bool overwrite = false,
  }) {
    if (metadata == null || metadata.isEmpty) return entry;

    String? nextDisplayName = entry.displayName;
    if (metadata.hasDisplayName &&
        !HglMetadataCache.isStemIdenticalDisplayName(
          metadata.displayName,
          entry.normalizedStem,
        )) {
      final current = entry.displayName?.trim();
      if (overwrite ||
          current == null ||
          current.isEmpty ||
          current.toUpperCase() == entry.normalizedStem ||
          HglMetadataCache.isInvalidDisplayName(current)) {
        nextDisplayName = metadata.displayName!.trim();
      }
    }

    String? nextDescription = entry.description;
    if (overwrite) {
      nextDescription = metadata.hasDescription
          ? metadata.description!.trim()
          : null;
    } else if (metadata.hasDescription && !entry.hasDescription) {
      nextDescription = metadata.description!.trim();
    }

    if (nextDisplayName == entry.displayName &&
        nextDescription == entry.description) {
      return entry;
    }

    return HglCatalogEntry(
      stem: entry.stem,
      zipFileName: entry.zipFileName,
      effectId: entry.effectId,
      category: entry.category,
      version: entry.version,
      displayName: nextDisplayName,
      description: nextDescription,
      sourceUrl: entry.sourceUrl,
      extraColumns: entry.extraColumns,
    );
  }

  /// Resolves the best-matching offline [ZemEffectVariant] for [entry] under
  /// archive [target] using [ZemEffectDatabase.resolvePreDownload] (zero HTTP
  /// requests).
  static ZemEffectVariant? resolveZemVariantForEntry(
    ZemEffectDatabase? zemDatabase,
    HglArchiveTarget target,
    HglCatalogEntry entry, {
    ZemPedalTarget? preferredPedal,
  }) {
    if (zemDatabase == null) return null;
    final pedal = preferredPedal ?? ZemPedalTarget.fromHglTarget(target);
    return zemDatabase.resolvePreDownload(
      stemOrFile: entry.zd2FileName,
      effectId: entry.effectId,
      version: entry.version,
      preferredPedal: pedal,
    );
  }

  /// Enriches [entry] offline from a resolved ZEM [variant] without overwriting
  /// existing human-readable names, categories, or cached `TXE1` descriptions.
  static HglCatalogEntry applyZemMetadataToEntry(
    HglCatalogEntry entry,
    ZemEffectVariant? variant, {
    ZemEffectDatabase? zemDatabase,
  }) {
    if (variant == null) return entry;

    String? nextDisplayName = entry.displayName;
    if (!entry.hasDisplayName) {
      final candidateName = _sanitizeDisplayNameForStem(
        variant.name,
        entry.normalizedStem,
      );
      if (candidateName != null) {
        nextDisplayName = candidateName;
      }
    }

    String? nextCategory = entry.category;
    if (nextCategory == null || nextCategory.trim().isEmpty) {
      final typeMapping = zemDatabase?.byTypeInDevice[variant.typeInDevice];
      final candidateCategory =
          (typeMapping != null && typeMapping.typeInProgram.trim().isNotEmpty)
          ? typeMapping.typeInProgram.trim()
          : (variant.type.trim().isNotEmpty
                ? variant.type.trim()
                : variant.typeInDevice.trim());
      if (candidateCategory.isNotEmpty) {
        nextCategory = candidateCategory;
      }
    }

    String? nextDescription = entry.description;
    if (!entry.hasDescription && variant.description.trim().isNotEmpty) {
      nextDescription = variant.description.trim();
    }

    if (nextDisplayName == entry.displayName &&
        nextCategory == entry.category &&
        nextDescription == entry.description) {
      return entry;
    }

    return entry.copyWith(
      displayName: nextDisplayName,
      category: nextCategory,
      description: nextDescription,
    );
  }

  /// Offline-enriches all entries in [catalog] using [zemDatabase] (filling
  /// missing canonical ZEM effect names, `Types ZD2` categories, and
  /// descriptions while preserving existing names and cached `TXE1`
  /// descriptions) with zero network requests.
  static HglCatalog enrichCatalogWithZem(
    HglCatalog catalog,
    ZemEffectDatabase? zemDatabase,
  ) {
    if (zemDatabase == null || catalog.entries.isEmpty) return catalog;
    bool changed = false;
    final enriched = <HglCatalogEntry>[];
    for (final entry in catalog.entries) {
      final variant = resolveZemVariantForEntry(
        zemDatabase,
        catalog.target,
        entry,
      );
      final updated = applyZemMetadataToEntry(
        entry,
        variant,
        zemDatabase: zemDatabase,
      );
      if (!identical(updated, entry) && updated != entry) {
        changed = true;
      }
      enriched.add(updated);
    }
    if (!changed) return catalog;
    return HglCatalog(
      target: catalog.target,
      entries: enriched,
      sourceUri: catalog.sourceUri,
      fetchedAt: catalog.fetchedAt,
    );
  }

  /// Fetches and parses `<MODEL_DIR>/HGL_AllZDL.lst` for [target], enriching
  /// entries via instant local-first metadata resolution (cache, local custom
  /// `.ZD2` library, built-in [EffectCatalogRegistry], and offline
  /// [ZemEffectDatabase]) with zero extra HTTP calls.
  Future<HglCatalog> fetchCatalog(
    HglArchiveTarget target, {
    ZemEffectDatabase? zemDatabase,
  }) async {
    final uri = target.catalogIndexUri(baseUri: baseUri);
    final effectiveZemDb =
        zemDatabase ?? this.zemDatabase ?? EffectCatalogRegistry.zemDatabase;
    diagnosticsLog?.info(
      logCategory,
      'Fetching HGL catalog for ${target.displayName}: $uri',
    );

    final response = await _getRequired(uri);
    final rawText = utf8.decode(response.bodyBytes, allowMalformed: true);
    final rawEntries = HglCatalogParser.parseLines(rawText, sourceUri: uri);
    final localMetadata = await resolveLocalMetadata(
      target,
      rawEntries,
      zemDatabase: effectiveZemDb,
    );
    final enrichedEntries = [
      for (final entry in rawEntries)
        applyZemMetadataToEntry(
          applyMetadataToEntry(entry, localMetadata[entry.normalizedStem]),
          resolveZemVariantForEntry(effectiveZemDb, target, entry),
          zemDatabase: effectiveZemDb,
        ),
    ];

    diagnosticsLog?.info(
      logCategory,
      'Parsed ${enrichedEntries.length} catalog entries for ${target.displayName} '
      '(${localMetadata.length} locally resolved).',
    );

    return HglCatalog(
      target: target,
      entries: enrichedEntries,
      sourceUri: uri,
      fetchedAt: _clock().toUtc(),
    );
  }

  /// Resolves per-stem display names and descriptions for [entries] under
  /// [target] without making any network calls:
  /// 1. Existing entries in [metadataCache] (`hgl_metadata_cache.json`).
  /// 2. Local custom-effects library ([customEffectRepository] via
  ///    [Zd2Parser.parse] on stored `.ZD2` binaries, falling back to stored
  ///    entry metadata).
  /// 3. Signal Chain's built-in [EffectCatalogRegistry].
  /// 4. Offline [ZemEffectDatabase.resolvePreDownload] (filling missing names
  ///    and descriptions without overwriting cached `TXE1` descriptions or
  ///    polluting `hgl_metadata_cache.json`).
  ///
  /// Any newly discovered non-ZEM metadata is persisted into [metadataCache].
  Future<Map<String, HglEffectMetadata>> resolveLocalMetadata(
    HglArchiveTarget target,
    List<HglCatalogEntry> entries, {
    ZemEffectDatabase? zemDatabase,
  }) async {
    await metadataCache.load();
    if (entries.isEmpty) {
      return const {};
    }

    final effectiveZemDb =
        zemDatabase ?? this.zemDatabase ?? EffectCatalogRegistry.zemDatabase;
    final localByStem = await _indexLocalCustomEffectsByStem();
    final builtInLookup = _buildBuiltInCatalogLookup(target);

    final resolved = <String, HglEffectMetadata>{};
    bool cacheDirty = false;
    final now = _clock().toUtc();

    for (final entry in entries) {
      final stem = entry.normalizedStem;
      if (stem.isEmpty || resolved.containsKey(stem)) continue;

      HglEffectMetadata? meta = metadataCache.get(target.directoryName, stem);

      // 1. Direct 32-bit effectId match against built-in MS+ catalogs.
      //    Prefer same-family match first; only fall back to cross-family
      //    effectId lookup when ZEM does not have an exact filename match
      //    (avoiding cross-model Effect ID collisions like 0x07000060
      //    BitCrush vs MS-70CDR+ MonoSynth).
      if (entry.effectId != null) {
        final exactZemVariant = effectiveZemDb != null
            ? resolveZemVariantForEntry(effectiveZemDb, target, entry)
            : null;
        final hasExactZemFileMatch =
            exactZemVariant != null &&
            exactZemVariant.fileInDevice ==
                ZemEffectDatabase.normalizeFileName(entry.zd2FileName);
        final idDef =
            builtInLookup.lookupByEffectId(
              entry.effectId,
              preferredFamily: target.deviceFamily,
              allowCrossFamilyFallback: !hasExactZemFileMatch,
            );
        if (idDef != null) {
          final catName = _sanitizeDisplayNameForStem(idDef.name, stem);
          final catDesc = idDef.description?.trim();
          final idMeta = HglEffectMetadata(
            displayName: catName,
            description: (catDesc != null && catDesc.isNotEmpty)
                ? catDesc
                : null,
            updatedAt: now,
          );
          if (!idMeta.isEmpty) {
            // Prefer built-in effectId human name while keeping any cached
            // TXE1 description.
            final next = meta != null
                ? HglEffectMetadata(
                    displayName: idMeta.hasDisplayName
                        ? idMeta.displayName
                        : meta.displayName,
                    description: meta.hasDescription
                        ? meta.description
                        : idMeta.description,
                    updatedAt: now,
                  )
                : idMeta;
            if (metadataCache.put(target.directoryName, stem, next)) {
              cacheDirty = true;
            }
            meta = metadataCache.get(target.directoryName, stem) ?? next;
          }
        }
      }

      // 2. Local custom-effects library (.ZD2 binary parsed via Zd2Parser.parse
      //    with 32-bit effectId catalog lookup, falling back to stored entry metadata).
      if (meta == null || !meta.hasDisplayName || !meta.hasDescription) {
        final localEntry = localByStem[stem];
        if (localEntry != null) {
          final localMeta = await _extractLocalCustomEffectMetadata(
            localEntry,
            target: target,
            stem: stem,
            builtInLookup: builtInLookup,
            catalogEffectId: entry.effectId,
            updatedAt: now,
          );
          if (localMeta != null && !localMeta.isEmpty) {
            final next = meta != null ? meta.mergeWith(localMeta) : localMeta;
            if (metadataCache.put(target.directoryName, stem, next)) {
              cacheDirty = true;
            }
            meta = metadataCache.get(target.directoryName, stem) ?? next;
          }
        }
      }

      // 3. Built-in Signal Chain EffectCatalogRegistry stem/name fallback.
      if (meta == null || !meta.hasDisplayName || !meta.hasDescription) {
        final catalogDef = builtInLookup.lookupByStem(stem);
        if (catalogDef != null) {
          final catName = _sanitizeDisplayNameForStem(catalogDef.name, stem);
          final catDesc = catalogDef.description?.trim();
          final catMeta = HglEffectMetadata(
            displayName: catName,
            description: (catDesc != null && catDesc.isNotEmpty)
                ? catDesc
                : null,
            updatedAt: now,
          );
          if (!catMeta.isEmpty) {
            // Preserve existing cache/local .ZD2 fields; only fill missing ones
            // from the built-in catalog fallback.
            final next = meta != null ? catMeta.mergeWith(meta) : catMeta;
            if (metadataCache.put(target.directoryName, stem, next)) {
              cacheDirty = true;
            }
            meta = metadataCache.get(target.directoryName, stem) ?? next;
          }
        }
      }

      // 4. Offline ZEM database fallback (fills missing name/description in
      //    memory without overwriting cached TXE1 descriptions or polluting
      //    hgl_metadata_cache.json).
      if (effectiveZemDb != null &&
          (meta == null || !meta.hasDisplayName || !meta.hasDescription)) {
        final variant = resolveZemVariantForEntry(
          effectiveZemDb,
          target,
          entry,
        );
        if (variant != null) {
          final zemName = _sanitizeDisplayNameForStem(variant.name, stem);
          final zemDesc = variant.description.trim();
          final zemMeta = HglEffectMetadata(
            displayName: zemName,
            description: zemDesc.isNotEmpty ? zemDesc : null,
            updatedAt: now,
          );
          if (!zemMeta.isEmpty) {
            meta = meta != null ? zemMeta.mergeWith(meta) : zemMeta;
          }
        }
      }

      if (meta != null && !meta.isEmpty) {
        resolved[stem] = meta;
      }
    }

    if (cacheDirty) {
      try {
        await metadataCache.save();
      } catch (e) {
        diagnosticsLog?.warn(
          logCategory,
          'Failed to persist local HGL metadata cache: $e',
        );
      }
    }

    return Map<String, HglEffectMetadata>.unmodifiable(resolved);
  }

  /// Fetches `ZDLF/<STEM>.ZIP` (with `.zip`/`.ZIP` HTTP `404` fallback) for
  /// stems in [entries] missing cached metadata (or ALL deduplicated catalog
  /// items when [forceRefresh] is `true`, overwriting cached `displayName` and
  /// `description` entries), extracts `.ZD2` in memory via [SimpleZipReader] +
  /// [Zd2Parser.parse] WITHOUT saving `.ZD2` files into
  /// [customEffectRepository], updates and persists `hgl_metadata_cache.json`,
  /// and reports incremental progress via [onProgress].
  Future<Map<String, HglEffectMetadata>> fetchMissingMetadata(
    HglArchiveTarget target,
    List<HglCatalogEntry> entries, {
    int concurrency = 4,
    bool forceRefresh = false,
    void Function(int completed, int total)? onProgress,
  }) async {
    final effectiveConcurrency = concurrency < 1 ? 1 : concurrency;
    final resolved = Map<String, HglEffectMetadata>.from(
      await resolveLocalMetadata(target, entries),
    );

    final targetEntries = <HglCatalogEntry>[];
    final seenStems = <String>{};
    for (final entry in entries) {
      final stem = entry.normalizedStem;
      if (stem.isEmpty || !seenStems.add(stem)) continue;
      if (forceRefresh || _needsMetadataFetch(entry, resolved[stem])) {
        targetEntries.add(entry);
      }
    }

    final total = targetEntries.length;
    if (total == 0) {
      onProgress?.call(0, 0);
      return Map<String, HglEffectMetadata>.unmodifiable(resolved);
    }

    diagnosticsLog?.info(
      logCategory,
      '${forceRefresh ? 'Force-refreshing' : 'Fetching missing'} metadata for '
      '$total/${seenStems.length} ${target.displayName} entries '
      '(concurrency=$effectiveConcurrency).',
    );
    onProgress?.call(0, total);

    final builtInLookup = _buildBuiltInCatalogLookup(target);
    int nextIndex = 0;
    int completed = 0;
    bool cacheDirty = false;

    Future<void> worker() async {
      while (true) {
        final idx = nextIndex;
        if (idx >= total) return;
        nextIndex = idx + 1;

        final entry = targetEntries[idx];
        final stem = entry.normalizedStem;
        try {
          final fetchedMeta = await _fetchSingleEntryMetadata(
            target,
            entry,
            builtInLookup: builtInLookup,
          );
          if (fetchedMeta != null && !fetchedMeta.isEmpty) {
            if (forceRefresh) {
              final existing = resolved[stem];
              final nextMeta =
                  (!fetchedMeta.hasDisplayName &&
                      existing != null &&
                      existing.hasDisplayName)
                  ? HglEffectMetadata(
                      displayName: existing.displayName!.trim(),
                      description: fetchedMeta.hasDescription
                          ? fetchedMeta.description!.trim()
                          : null,
                      updatedAt: fetchedMeta.updatedAt ?? existing.updatedAt,
                    )
                  : fetchedMeta;
              resolved[stem] = nextMeta;
              if (metadataCache.put(
                target.directoryName,
                stem,
                nextMeta,
                overwrite: true,
              )) {
                cacheDirty = true;
              }
            } else {
              final existing = resolved[stem];
              final merged = existing != null
                  ? existing.mergeWith(fetchedMeta)
                  : fetchedMeta;
              resolved[stem] = merged;
              if (metadataCache.put(target.directoryName, stem, merged)) {
                cacheDirty = true;
              }
            }
          }
        } catch (e) {
          diagnosticsLog?.warn(
            logCategory,
            'Skipping metadata for ${target.displayName}/$stem: $e',
          );
        } finally {
          completed++;
          onProgress?.call(completed, total);
        }
      }
    }

    final workerCount = effectiveConcurrency < total
        ? effectiveConcurrency
        : total;
    await Future.wait(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );

    if (cacheDirty) {
      try {
        await metadataCache.save();
      } catch (e) {
        diagnosticsLog?.warn(
          logCategory,
          'Failed to persist HGL metadata cache: $e',
        );
      }
    }

    return Map<String, HglEffectMetadata>.unmodifiable(resolved);
  }

  static bool _needsMetadataFetch(
    HglCatalogEntry entry,
    HglEffectMetadata? cached,
  ) {
    final normStem = entry.normalizedStem;
    if (cached != null &&
        cached.hasDisplayName &&
        !HglMetadataCache.isStemIdenticalDisplayName(
          cached.displayName,
          normStem,
        )) {
      return false;
    }
    if (entry.hasDisplayName &&
        !HglMetadataCache.isInvalidDisplayName(entry.displayName) &&
        !HglMetadataCache.isStemIdenticalDisplayName(
          entry.displayName,
          normStem,
        )) {
      return false;
    }
    return true;
  }

  Future<HglEffectMetadata?> _fetchSingleEntryMetadata(
    HglArchiveTarget target,
    HglCatalogEntry entry, {
    required _BuiltInCatalogLookup builtInLookup,
  }) async {
    final stem = entry.stem.trim();
    final primaryUri = _resolvePreferredZd2Uri(target, entry);
    final zd2Fetch = await _getZd2ArchiveWithCaseFallback(primaryUri);
    final extractedFiles = _extractZipOrThrow(
      zd2Fetch.response.bodyBytes,
      zd2Fetch.resolvedUri,
      label: entry.zipFileName,
    );

    final zd2Item = _selectMatchingFile(
      extractedFiles,
      expectedStem: stem,
      extension: '.zd2',
    );
    if (zd2Item == null || zd2Item.bytes.isEmpty) {
      return null;
    }

    final extractedStem = CustomEffectEntry.extractStem(zd2Item.baseName);
    final zd2FileName = extractedStem.toUpperCase() == stem.toUpperCase()
        ? '$stem.ZD2'
        : zd2Item.baseName;
    final parsed = Zd2Parser.parse(
      Uint8List.fromList(zd2Item.bytes),
      sourceFilename: zd2FileName,
    );
    return _metadataFromParsedZd2(
      parsed,
      target: target,
      stem: entry.normalizedStem,
      builtInLookup: builtInLookup,
      catalogEffectId: entry.effectId,
      updatedAt: _clock().toUtc(),
    );
  }

  HglEffectMetadata _metadataFromParsedZd2(
    ParsedZd2Effect parsed, {
    required HglArchiveTarget target,
    required String stem,
    _BuiltInCatalogLookup? builtInLookup,
    int? catalogEffectId,
    DateTime? updatedAt,
  }) {
    final lookup = builtInLookup ?? _buildBuiltInCatalogLookup(target);
    final catalogDef =
        lookup.lookupByEffectId(
          parsed.intEffectId,
          preferredFamily: target.deviceFamily,
        ) ??
        lookup.lookupByEffectId(
          catalogEffectId,
          preferredFamily: target.deviceFamily,
        );

    final catalogName = _sanitizeDisplayNameForStem(catalogDef?.name, stem);
    final chunkName = _sanitizeDisplayNameForStem(parsed.fullName, stem);
    final headerName = parsed.hasResolvedName
        ? _sanitizeDisplayNameForStem(parsed.name, stem)
        : null;
    final bestName = catalogName ?? chunkName ?? headerName;

    final rawDesc = parsed.description?.trim();
    return HglEffectMetadata(
      displayName: bestName,
      description: (rawDesc != null && rawDesc.isNotEmpty) ? rawDesc : null,
      updatedAt: updatedAt ?? _clock().toUtc(),
    );
  }

  Future<Map<String, CustomEffectEntry>> _indexLocalCustomEffectsByStem() async {
    try {
      final entries = await customEffectRepository.loadAll();
      final byStem = <String, CustomEffectEntry>{};
      for (final entry in entries) {
        final src = entry.sourceFilename?.trim();
        if (src == null || src.isEmpty) continue;
        final stem = CustomEffectEntry.extractStem(src).trim().toUpperCase();
        if (stem.isEmpty) continue;
        final existing = byStem[stem];
        if (existing == null ||
            (existing.generationTag != 'zoomMsPlus' &&
                entry.generationTag == 'zoomMsPlus')) {
          byStem[stem] = entry;
        }
      }
      return byStem;
    } catch (_) {
      return const {};
    }
  }

  Future<HglEffectMetadata?> _extractLocalCustomEffectMetadata(
    CustomEffectEntry localEntry, {
    required HglArchiveTarget target,
    required String stem,
    required _BuiltInCatalogLookup builtInLookup,
    int? catalogEffectId,
    required DateTime updatedAt,
  }) async {
    HglEffectMetadata? parsedMeta;
    try {
      final rawBytes = await customEffectRepository.loadBinary(
        localEntry.effectId,
        generationTag: localEntry.generationTag,
      );
      if (rawBytes != null && rawBytes.isNotEmpty) {
        final parsed = Zd2Parser.parse(
          rawBytes,
          sourceFilename: localEntry.sourceFilename,
        );
        parsedMeta = _metadataFromParsedZd2(
          parsed,
          target: target,
          stem: stem,
          builtInLookup: builtInLookup,
          catalogEffectId: catalogEffectId,
          updatedAt: updatedAt,
        );
      }
    } catch (_) {
      // Fall back to stored CustomEffectEntry fields below.
    }

    final catalogByLocalId = builtInLookup.lookupByEffectIdString(
      localEntry.effectId,
      preferredFamily: target.deviceFamily,
    );
    final fallbackName =
        _sanitizeDisplayNameForStem(catalogByLocalId?.name, stem) ??
        _sanitizeDisplayNameForStem(localEntry.name, stem);
    final fallbackDesc = localEntry.description?.trim();
    final fallbackMeta = HglEffectMetadata(
      displayName: fallbackName,
      description:
          (fallbackDesc != null && fallbackDesc.isNotEmpty) ? fallbackDesc : null,
      updatedAt: updatedAt,
    );

    if (parsedMeta != null && !parsedMeta.isEmpty) {
      return fallbackMeta.mergeWith(parsedMeta);
    }
    return fallbackMeta.isEmpty ? null : fallbackMeta;
  }

  static String? _sanitizeDisplayNameForStem(String? raw, String stem) {
    final cleaned = _sanitizeCatalogName(raw);
    if (cleaned == null) return null;
    if (HglMetadataCache.isStemIdenticalDisplayName(cleaned, stem)) {
      return null;
    }
    return cleaned;
  }

  static String? _sanitizeCatalogName(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (Zd2Parser.isPlaceholderEffectName(trimmed)) return null;
    if (trimmed.startsWith('Custom (0x') ||
        trimmed.startsWith('Unknown Effect (') ||
        trimmed.startsWith('Unknown (0x') ||
        trimmed == 'Custom Effect') {
      return null;
    }
    return trimmed;
  }

  static _BuiltInCatalogLookup _buildBuiltInCatalogLookup(
    HglArchiveTarget target,
  ) {
    EffectCatalogRegistry.ensureInitialized();
    const msPlusFamilies = [
      DeviceFamily.zoomMs60bPlus,
      DeviceFamily.zoomMs50gPlus,
      DeviceFamily.zoomMs70cdrPlus,
      DeviceFamily.zoomMs200dPlus,
    ];
    final families = <DeviceFamily>[
      if (target.deviceFamily != null &&
          msPlusFamilies.contains(target.deviceFamily))
        target.deviceFamily!,
      for (final f in msPlusFamilies)
        if (f != target.deviceFamily) f,
    ];

    final byFamilyAndEffectId = <(DeviceFamily, int), EffectDefinition>{};
    final byEffectIdFallback = <int, EffectDefinition>{};
    final bySourceStem = <String, EffectDefinition>{};
    final byAlphaNumName = <String, EffectDefinition>{};

    void indexDefinition(
      EffectDefinition def, {
      DeviceFamily? indexFamily,
      bool includeInEffectIdIndex = true,
    }) {
      if (def.origin == EffectOrigin.unknown) return;
      final intId = def.intEffectId & 0xFFFFFFFF;
      if (intId == 0) return;
      final cleanName = _sanitizeCatalogName(def.name);
      if (cleanName == null) return;

      if (includeInEffectIdIndex) {
        final effectiveFamily = indexFamily ?? def.deviceFamily;
        byFamilyAndEffectId.putIfAbsent((effectiveFamily, intId), () => def);
        byEffectIdFallback.putIfAbsent(intId, () => def);
      }

      final src = def.sourceFilename?.trim();
      if (src != null && src.isNotEmpty) {
        final srcStem = CustomEffectEntry.extractStem(src).trim().toUpperCase();
        if (srcStem.isNotEmpty) {
          bySourceStem.putIfAbsent(srcStem, () => def);
        }
      }

      final token = _normalizeAlphaNum(cleanName);
      if (token.isNotEmpty) {
        byAlphaNumName.putIfAbsent(token, () => def);
      }
    }

    for (final family in families) {
      for (final def in ZoomMsPlusCatalog.effectsForFamily(family)) {
        indexDefinition(def, indexFamily: family);
      }
      for (final def in EffectCatalogRegistry.getEffectsForFamily(family)) {
        indexDefinition(def, indexFamily: family);
      }
    }

    for (final registered in EffectCatalogRegistry.getRegisteredCustomEffects()) {
      indexDefinition(
        registered.definition,
        includeInEffectIdIndex: false,
      );
    }

    return _BuiltInCatalogLookup(
      byFamilyAndEffectId: byFamilyAndEffectId,
      byEffectIdFallback: byEffectIdFallback,
      bySourceStem: bySourceStem,
      byAlphaNumName: byAlphaNumName,
    );
  }

  static String _normalizeAlphaNum(String raw) {
    final buf = StringBuffer();
    for (int i = 0; i < raw.length; i++) {
      final c = raw.codeUnitAt(i);
      if (c >= 0x30 && c <= 0x39) {
        buf.writeCharCode(c);
      } else if (c >= 0x41 && c <= 0x5A) {
        buf.writeCharCode(c);
      } else if (c >= 0x61 && c <= 0x7A) {
        buf.writeCharCode(c - 0x20);
      }
    }
    return buf.toString();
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

    // 4. Resolve human-readable display metadata via built-in 32-bit effectId
    //    lookup + parsed .ZD2, then save auto-paired .ZD2 (and .ZIC when retrieved)
    //    into customEffectRepository.
    final builtInLookup = _buildBuiltInCatalogLookup(target);
    final now = _clock().toUtc();
    final downloadedMeta = _metadataFromParsedZd2(
      parsed,
      target: target,
      stem: entry.normalizedStem,
      builtInLookup: builtInLookup,
      catalogEffectId: entry.effectId,
      updatedAt: now,
    );

    var customEntry = CustomEffectEntry.fromParsedZd2(
      parsed,
      importedAt: now,
    );
    if (!parsed.hasResolvedName && downloadedMeta.hasDisplayName) {
      customEntry = customEntry.copyWith(
        name: downloadedMeta.displayName!.trim(),
      );
    }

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

    // 5. Update and persist resolved .ZD2 metadata in hgl_metadata_cache.json.
    if (!downloadedMeta.isEmpty) {
      try {
        await metadataCache.load();
        if (metadataCache.put(
          target.directoryName,
          entry.normalizedStem,
          downloadedMeta,
        )) {
          await metadataCache.save();
        }
      } catch (e) {
        diagnosticsLog?.warn(
          logCategory,
          'Failed to persist HGL metadata cache after downloading "$stem": $e',
        );
      }
    }

    final enrichedCatalogEntry = applyMetadataToEntry(entry, downloadedMeta);

    diagnosticsLog?.info(
      logCategory,
      'Saved "$zd2FileName" (${parsed.effectId}, "${parsed.name}")'
      '${savedZicFileName != null ? ' + $savedZicFileName' : ' (no .ZIC icon)'}.',
    );

    return HglEffectDownloadResult(
      target: target,
      catalogEntry: enrichedCatalogEntry,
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

class _BuiltInCatalogLookup {
  static const Map<String, String> _suffixExpansions = {
    'BST': 'BOOST',
    'DRV': 'DRIVE',
    'OD': 'OVERDRIVE',
    'DST': 'DIST',
    'FZ': 'FUZZ',
    'FUZ': 'FUZZ',
    'CMP': 'COMP',
    'LIM': 'LIMITER',
    'NG': 'NOISEGATE',
  };

  final Map<(DeviceFamily, int), EffectDefinition> byFamilyAndEffectId;
  final Map<int, EffectDefinition> byEffectIdFallback;
  final Map<String, EffectDefinition> bySourceStem;
  final Map<String, EffectDefinition> byAlphaNumName;

  const _BuiltInCatalogLookup({
    required this.byFamilyAndEffectId,
    required this.byEffectIdFallback,
    required this.bySourceStem,
    required this.byAlphaNumName,
  });

  /// Looks up a built-in MS+ catalog entry by 32-bit [effectId], checking
  /// [preferredFamily] first before falling back across all MS+ catalogs
  /// (when [allowCrossFamilyFallback] is `true`).
  EffectDefinition? lookupByEffectId(
    int? effectId, {
    DeviceFamily? preferredFamily,
    bool allowCrossFamilyFallback = true,
  }) {
    if (effectId == null || effectId <= 0) return null;
    final id = effectId & 0xFFFFFFFF;
    if (preferredFamily != null) {
      final familyMatch = byFamilyAndEffectId[(preferredFamily, id)];
      if (familyMatch != null) return familyMatch;
    }
    return allowCrossFamilyFallback ? byEffectIdFallback[id] : null;
  }

  /// Looks up a built-in MS+ catalog entry by hex or decimal [rawEffectId].
  EffectDefinition? lookupByEffectIdString(
    String? rawEffectId, {
    DeviceFamily? preferredFamily,
  }) {
    final parsed = HglCatalogParser.parseEffectId(rawEffectId);
    if (parsed == null) return null;
    return lookupByEffectId(parsed, preferredFamily: preferredFamily);
  }

  EffectDefinition? lookupByStem(String normalizedStem) {
    final direct = bySourceStem[normalizedStem];
    if (direct != null) return direct;

    final token = HglArchiveClient._normalizeAlphaNum(normalizedStem);
    if (token.isEmpty) return null;

    final exact = byAlphaNumName[token];
    if (exact != null) return exact;

    // Try expanding common 8.3 Zoom stem suffixes (e.g. FAT_BST -> FATBOOST,
    // GOLD_DRV -> GOLDDRIVE, BLUE_OD -> BLUEOVERDRIVE, LEAD_DST -> LEADDIST).
    final parts = normalizedStem
        .split(RegExp(r'[_\-\s]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length >= 2) {
      final lastExpansion = _suffixExpansions[parts.last];
      if (lastExpansion != null) {
        final expanded = [
          ...parts.sublist(0, parts.length - 1),
          lastExpansion,
        ].join();
        final match = byAlphaNumName[HglArchiveClient._normalizeAlphaNum(expanded)];
        if (match != null) return match;
      }
    }

    for (final entry in _suffixExpansions.entries) {
      if (token.length > entry.key.length && token.endsWith(entry.key)) {
        final expandedToken =
            '${token.substring(0, token.length - entry.key.length)}${entry.value}';
        final match = byAlphaNumName[expandedToken];
        if (match != null) return match;
      }
    }

    return null;
  }
}
