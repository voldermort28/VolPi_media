import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:path_provider/path_provider.dart';
import '../models/favorite_item_model.dart';
import '../models/watch_history_model.dart';

class FavoritesService {
  static final FavoritesService _instance = FavoritesService._();
  static FavoritesService get instance => _instance;
  FavoritesService._();

  final Map<String, FavoriteItem> _cache = {};
  final Map<String, int> _localMutationMs = {};
  Timer? _writeDebounce;
  Future<void> _writeQueue = Future.value();
  Future<void>? _initFuture;
  String? _cachedDocsPath;
  static const int _maxItems = 500;
  static const int _maxPendingDeletions = 500;
  bool _isInitialized = false;
  bool _dirty = false;

  final ValueNotifier<int> changeNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> syncTriggerNotifier = ValueNotifier<int>(0);

  final Set<String> _pendingDeletions = {};
  List<String> get pendingDeletions => _pendingDeletions.toList();

  Future<String> _getDocsPath() async {
    if (_cachedDocsPath != null) return _cachedDocsPath!;
    final dir = await getApplicationDocumentsDirectory();
    _cachedDocsPath = dir.path;
    return _cachedDocsPath!;
  }

  void _capPendingDeletions() {
    while (_pendingDeletions.length > _maxPendingDeletions) {
      _pendingDeletions.remove(_pendingDeletions.first);
    }
  }

  void _enforceLimit() {
    if (_cache.length > _maxItems) {
      final sorted = _cache.values.toList()
        ..sort((a, b) => WatchHistoryItem.compareIsoUtc(a.createdAt, b.createdAt));
      for (int i = 0; i < sorted.length - _maxItems; i++) {
        _cache.remove(sorted[i].id);
      }
    }
  }

  void clearPendingDeletions() {
    if (_pendingDeletions.isNotEmpty) {
      _pendingDeletions.clear();
      _dirty = true;
      _scheduleDiskWrite();
    }
  }

  void removePendingDeletions(Iterable<String> ids) {
    bool changed = false;
    for (final id in ids) {
      if (_pendingDeletions.remove(id)) changed = true;
    }
    if (changed) {
      _dirty = true;
      _scheduleDiskWrite();
    }
  }

  Future<void> init() {
    if (_isInitialized) return Future.value();
    return _initFuture ??= _doInit();
  }

  Future<void> _doInit() async {
    try {
      final path = await _getDocsPath();
      final file = File('$path/volpi_favorites.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        if (content.trim().isNotEmpty) {
          final data = jsonDecode(content);
          if (data is Map) {
            if (data['pendingDeletions'] is List) {
              for (final id in data['pendingDeletions'] as List) {
                final str = id?.toString() ?? '';
                if (str.isNotEmpty && !_cache.containsKey(str)) {
                  _pendingDeletions.add(str);
                }
              }
              _capPendingDeletions();
            }
            if (data['items'] is List) {
              for (final raw in data['items'] as List) {
                if (raw is Map) {
                  final item = FavoriteItem.fromJson(Map<String, dynamic>.from(raw));
                  if (item.id.isNotEmpty && !_pendingDeletions.contains(item.id) && !_cache.containsKey(item.id)) {
                    _cache[item.id] = item;
                  }
                }
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('FavoritesService.init error: $e');
    } finally {
      _isInitialized = true;
      _notifyUi();
    }
  }

  bool isFavorite(String id) => _cache.containsKey(id);

  List<FavoriteItem> getFavorites({String? category, String? excludeCategory}) {
    return _cache.values
        .where((item) {
          if (category != null && item.category != category) return false;
          if (excludeCategory != null) {
            if (item.category == excludeCategory) return false;
            if (excludeCategory == 'secret' && WatchHistoryItem.isSecretOrPrivateItem(item.id, item.category)) {
              return false;
            }
          }
          return true;
        })
        .toList()
      ..sort((a, b) => WatchHistoryItem.compareIsoUtc(b.createdAt, a.createdAt));
  }

  bool toggleFavorite(FavoriteItem item) {
    final isSecret = WatchHistoryItem.isSecretOrPrivateItem(item.id, item.category);
    _localMutationMs[item.id] = DateTime.now().millisecondsSinceEpoch;
    _dirty = true;
    if (_cache.containsKey(item.id)) {
      _cache.remove(item.id);
      if (!isSecret) {
        _pendingDeletions.add(item.id);
        _capPendingDeletions();
        _notifySync();
      }
      _notifyUi();
      _scheduleDiskWrite();
      return false;
    } else {
      _cache[item.id] = item;
      _pendingDeletions.remove(item.id);
      _enforceLimit();
      _notifyUi();
      if (!isSecret) _notifySync();
      _scheduleDiskWrite();
      return true;
    }
  }

  void addFavorite(FavoriteItem item) {
    _cache[item.id] = item;
    _localMutationMs[item.id] = DateTime.now().millisecondsSinceEpoch;
    _pendingDeletions.remove(item.id);
    _dirty = true;
    _enforceLimit();
    _notifyUi();
    if (!WatchHistoryItem.isSecretOrPrivateItem(item.id, item.category)) {
      _notifySync();
    }
    _scheduleDiskWrite();
  }

  void removeFavorite(String id) {
    final removed = _cache.remove(id);
    if (removed != null) {
      _localMutationMs[id] = DateTime.now().millisecondsSinceEpoch;
      if (!WatchHistoryItem.isSecretOrPrivateItem(id, removed.category)) {
        _pendingDeletions.add(id);
        _capPendingDeletions();
        _notifySync();
      }
      _dirty = true;
      _notifyUi();
      _scheduleDiskWrite();
    }
  }

  void removeLocalOnly(String id) {
    if (_cache.containsKey(id)) {
      _cache.remove(id);
      _dirty = true;
      _notifyUi();
      _scheduleDiskWrite();
    }
  }

  void removeLocalOnlyBatch(Iterable<String> ids, {int? syncStartedAtMs}) {
    bool changed = false;
    for (final id in ids) {
      if (!_cache.containsKey(id)) continue;
      if (syncStartedAtMs != null && (_localMutationMs[id] ?? 0) >= syncStartedAtMs) {
        continue;
      }
      _cache.remove(id);
      changed = true;
    }
    if (changed) {
      _dirty = true;
      _notifyUi();
      _scheduleDiskWrite();
    }
  }

  void _notifyUi() {
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks || phase == SchedulerPhase.midFrameMicrotasks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        changeNotifier.value++;
      });
    } else {
      changeNotifier.value++;
    }
  }

  void _notifySync() {
    syncTriggerNotifier.value++;
  }

  void _scheduleDiskWrite() {
    _writeDebounce?.cancel();
    _writeDebounce = Timer(const Duration(seconds: 4), () {
      _enqueueDiskWrite();
    });
  }

  Future<void> _enqueueDiskWrite() {
    if (!_isInitialized || !_dirty) return _writeQueue;
    _writeQueue = _writeQueue.then((_) => _writeToDisk()).catchError((_) {});
    return _writeQueue;
  }

  Future<void> _writeToDisk() async {
    if (!_isInitialized || !_dirty) return;
    _dirty = false;
    try {
      final path = await _getDocsPath();
      final file = File('$path/volpi_favorites.json');
      final tmpFile = File('$path/volpi_favorites.json.tmp');
      final data = {
        'items': _cache.values.map((i) => i.toJson()).toList(),
        'pendingDeletions': _pendingDeletions.toList(),
        'savedAt': DateTime.now().toUtc().toIso8601String(),
      };
      await tmpFile.writeAsString(jsonEncode(data), flush: true);
      await tmpFile.rename(file.path);
    } catch (e) {
      _dirty = true;
      debugPrint('FavoritesService._writeToDisk error: $e');
    }
  }

  Future<void> flush() async {
    _writeDebounce?.cancel();
    _writeDebounce = null;
    if (_dirty && _isInitialized) {
      await _enqueueDiskWrite();
    }
  }

  List<Map<String, dynamic>> exportForSync({String? excludeCategory = 'secret'}) {
    return _cache.values
        .where((i) {
          if (excludeCategory == null) return true;
          if (i.category == excludeCategory) return false;
          if (excludeCategory == 'secret' && WatchHistoryItem.isSecretOrPrivateItem(i.id, i.category)) {
            return false;
          }
          return true;
        })
        .map((i) => i.toJson())
        .toList();
  }

  void importFromSync(List<Map<String, dynamic>> items) {
    bool hasChange = false;
    for (final raw in items) {
      try {
        final incoming = FavoriteItem.fromJson(raw);
        if (incoming.id.isEmpty) continue;
        if (_pendingDeletions.contains(incoming.id)) continue;
        if (!_cache.containsKey(incoming.id)) {
          _cache[incoming.id] = incoming;
          hasChange = true;
        }
      } catch (_) {}
    }
    if (hasChange) {
      _dirty = true;
      _enforceLimit();
      _notifyUi();
      _scheduleDiskWrite();
    }
  }
}
