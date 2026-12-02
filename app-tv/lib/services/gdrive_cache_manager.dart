import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:path_provider/path_provider.dart';
import '../models/gdrive_model.dart';

GDriveFolderContentResult? _decodeGDriveCacheIsolate(String content) {
  final jsonMap = json.decode(content);
  if (jsonMap is Map) {
    return GDriveFolderContentResult.fromJson(Map<String, dynamic>.from(jsonMap));
  }
  return null;
}

class _GDriveMemEntry {
  final GDriveFolderContentResult result;
  final DateTime cachedAt;
  final bool isPrivate;
  const _GDriveMemEntry(this.result, this.cachedAt, {this.isPrivate = false});
}

class GDriveCacheManager {
  static final GDriveCacheManager _instance = GDriveCacheManager._internal();
  factory GDriveCacheManager() => _instance;
  GDriveCacheManager._internal();

  static final int _maxMemoryEntries = (!kIsWeb && Platform.isAndroid) ? 8 : 20;
  static const Duration _memoryTtl = Duration(minutes: 15);

  // LRU in-memory cache capped for low-RAM Android TV
  final LinkedHashMap<String, _GDriveMemEntry> _memoryCache = LinkedHashMap<String, _GDriveMemEntry>();
  Future<void> _diskWriteQueue = Future.value();
  String? _cachedTempDir;

  static String _safeKey(String folderId) {
    return folderId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  Future<String> _getTempDirPath() async {
    if (_cachedTempDir != null) return _cachedTempDir!;
    final dir = await getTemporaryDirectory();
    _cachedTempDir = dir.path;
    return _cachedTempDir!;
  }

  void _putMemory(String folderId, GDriveFolderContentResult result, {bool isPrivate = false}) {
    _memoryCache.remove(folderId);
    _memoryCache[folderId] = _GDriveMemEntry(result, DateTime.now(), isPrivate: isPrivate);
    while (_memoryCache.length > _maxMemoryEntries) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
  }

  /// Synchronously retrieve cached folder content from memory (0ms, LRU-promoted)
  GDriveFolderContentResult? get(String folderId) {
    final entry = _memoryCache.remove(folderId);
    if (entry == null) return null;
    if (DateTime.now().difference(entry.cachedAt) > _memoryTtl) {
      return null;
    }
    _memoryCache[folderId] = entry;
    return entry.result;
  }

  /// Store in LRU memory immediately; persist to disk ONLY for public folders (zero trace for private folders)
  Future<void> set(
    String folderId,
    GDriveFolderContentResult result, {
    bool isPrivate = false,
  }) async {
    _putMemory(folderId, result, isPrivate: isPrivate);
    if (isPrivate) return;
    _diskWriteQueue = _diskWriteQueue.then((_) async {
      try {
        final tempPath = await _getTempDirPath();
        final cacheDir = Directory('$tempPath/gdrive_cache');
        if (!await cacheDir.exists()) {
          await cacheDir.create(recursive: true);
        }
        final file = File('${cacheDir.path}/${_safeKey(folderId)}.json');
        final tmpFile = File('${cacheDir.path}/${_safeKey(folderId)}.json.tmp');
        await tmpFile.writeAsString(json.encode(result.toJson()), flush: true);
        await tmpFile.rename(file.path);
      } catch (_) {}
    }).catchError((_) {});
    await _diskWriteQueue;
  }

  /// Load from disk cache (parsed off UI isolate) if memory is empty
  Future<GDriveFolderContentResult?> loadFromDisk(String folderId, {bool isPrivate = false}) async {
    final mem = get(folderId);
    if (mem != null) return mem;
    if (isPrivate) return null;
    try {
      final tempPath = await _getTempDirPath();
      final file = File('$tempPath/gdrive_cache/${_safeKey(folderId)}.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final result = await compute(_decodeGDriveCacheIsolate, content);
        if (result != null) {
          _putMemory(folderId, result, isPrivate: false);
          return result;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Evict only RAM cache on OS memory pressure without touching disk
  void clearMemoryOnly() {
    _memoryCache.clear();
  }

  /// Clear memory/disk cache. Set `privateOnly: true` when exiting Secret area so public Music cache is preserved!
  Future<void> clear([String? folderId, bool privateOnly = false]) async {
    if (privateOnly) {
      _memoryCache.removeWhere((_, entry) => entry.isPrivate);
      return;
    }
    if (folderId != null) {
      _memoryCache.remove(folderId);
      try {
        final tempPath = await _getTempDirPath();
        final file = File('$tempPath/gdrive_cache/${_safeKey(folderId)}.json');
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    } else {
      _memoryCache.clear();
      try {
        final tempPath = await _getTempDirPath();
        final cacheDir = Directory('$tempPath/gdrive_cache');
        if (await cacheDir.exists()) {
          await cacheDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }
}
