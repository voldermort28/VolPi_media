import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'watch_history_service.dart';
import 'favorites_service.dart';

dynamic _decodeSyncJsonIsolate(Uint8List bytes) {
  return jsonDecode(utf8.decode(bytes));
}

class SyncService with WidgetsBindingObserver {
  static final SyncService _lifecycleObserver = SyncService._();
  SyncService._();

  static const String _syncKey = '3105';
  static Timer? _pushDebounce;
  static Timer? _periodicPullTimer;
  static String? _configuredBaseUrl;
  static bool _listenersAttached = false;
  static bool _isAppForeground = true;
  static DateTime? _lastPullAt;
  static Future<void> _syncMutex = Future.value();
  static http.Client? _injectedClient;
  static http.Client? _fallbackClient;

  static http.Client _resolveClient(http.Client? explicit) {
    return explicit ?? _injectedClient ?? (_fallbackClient ??= http.Client());
  }

  /// Khởi tạo và thiết lập tự động đồng bộ 2 chiều (dùng chung HTTP client với ApiService, tự tạm dừng khi app ẩn nền)
  static void init(String baseUrl, {http.Client? client}) {
    _configuredBaseUrl = baseUrl;
    if (client != null) {
      _injectedClient = client;
    }
    if (!_listenersAttached) {
      _listenersAttached = true;
      WidgetsBinding.instance.addObserver(_lifecycleObserver);
      WatchHistoryService.instance.syncTriggerNotifier.addListener(_onDataChanged);
      FavoritesService.instance.syncTriggerNotifier.addListener(_onDataChanged);
    }

    // Khởi động nhẹ nhàng: chỉ pull dữ liệu mới về; chỉ push nếu có lệnh xóa chờ từ phiên trước
    final hasPendingDeletions = WatchHistoryService.instance.pendingDeletions.isNotEmpty ||
        FavoritesService.instance.pendingDeletions.isNotEmpty;
    if (hasPendingDeletions) {
      syncFull(baseUrl);
    } else {
      pullFromServer(baseUrl);
    }
    _startPeriodicPull();
  }

  static void _startPeriodicPull() {
    _periodicPullTimer?.cancel();
    _periodicPullTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (_isAppForeground && _configuredBaseUrl != null) {
        pullFromServer(_configuredBaseUrl);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppForeground = true;
      _startPeriodicPull();
      if (_configuredBaseUrl != null) {
        final shouldPull = _lastPullAt == null || DateTime.now().difference(_lastPullAt!).inSeconds >= 30;
        if (shouldPull) {
          pullFromServer(_configuredBaseUrl);
        }
      }
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _isAppForeground = false;
      _periodicPullTimer?.cancel();
      WatchHistoryService.instance.flush();
      FavoritesService.instance.flush();
    }
  }

  static void _onDataChanged() {
    if (_configuredBaseUrl != null) {
      schedulePush(_configuredBaseUrl!);
    }
  }

  /// Xếp hàng thực thi tuần tự các tác vụ đồng bộ (chống race condition giữa pull & push)
  static Future<void> _enqueue(Future<void> Function() task) {
    _syncMutex = _syncMutex.then((_) => task()).catchError((_) {});
    return _syncMutex;
  }

  /// Đồng bộ đầy đủ 2 chiều: Kéo dữ liệu từ server về trước, sau đó đẩy dữ liệu cục bộ lên
  static Future<void> syncFull(String baseUrl, {http.Client? client}) {
    return _enqueue(() async {
      await _pullInternal(baseUrl, client: client);
      await _pushInternal(baseUrl, client: client);
    });
  }

  static Future<void> pullFromServer(String? baseUrl, {http.Client? client}) {
    final targetUrl = baseUrl ?? _configuredBaseUrl;
    if (targetUrl == null) return Future.value();
    return _enqueue(() => _pullInternal(targetUrl, client: client));
  }

  static Future<void> pushToServer(String? baseUrl, {http.Client? client}) {
    final targetUrl = baseUrl ?? _configuredBaseUrl;
    if (targetUrl == null) return Future.value();
    return _enqueue(() => _pushInternal(targetUrl, client: client));
  }

  static void schedulePush(String? baseUrl, {http.Client? client}) {
    final targetUrl = baseUrl ?? _configuredBaseUrl;
    if (targetUrl == null) return;
    _pushDebounce?.cancel();
    _pushDebounce = Timer(const Duration(seconds: 3), () {
      pushToServer(targetUrl, client: client);
    });
  }

  static Future<dynamic> _decodeBytes(Uint8List bytes) async {
    if (bytes.length > 32768) {
      return compute(_decodeSyncJsonIsolate, bytes);
    }
    return jsonDecode(utf8.decode(bytes));
  }

  static void _applySyncData(Map data, int syncStartedAtMs) {
    if (data['deletedFavoriteIds'] is List) {
      FavoritesService.instance.removeLocalOnlyBatch(
        (data['deletedFavoriteIds'] as List).where((e) => e != null).map((e) => e.toString()),
        syncStartedAtMs: syncStartedAtMs,
      );
    }
    if (data['deletedHistoryIds'] is List) {
      WatchHistoryService.instance.removeLocalOnlyBatch(
        (data['deletedHistoryIds'] as List).where((e) => e != null).map((e) => e.toString()),
        syncStartedAtMs: syncStartedAtMs,
      );
    }
    if (data['history'] is List) {
      WatchHistoryService.instance.importFromSync(
        List<Map<String, dynamic>>.from(
          (data['history'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)),
        ),
      );
    }
    if (data['favorites'] is List) {
      FavoritesService.instance.importFromSync(
        List<Map<String, dynamic>>.from(
          (data['favorites'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)),
        ),
      );
    }
  }

  static Future<void> _pullInternal(String targetUrl, {http.Client? client}) async {
    final httpClient = _resolveClient(client);
    final int startedAtMs = DateTime.now().millisecondsSinceEpoch;
    try {
      final url = Uri.parse('$targetUrl/api/user/sync?key=$_syncKey&_t=$startedAtMs');
      final res = await httpClient.get(url).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        _lastPullAt = DateTime.now();
        final body = await _decodeBytes(res.bodyBytes);
        if (body is Map && body['success'] == true && body['data'] is Map) {
          _applySyncData(body['data'] as Map, startedAtMs);
        }
      }
    } catch (e) {
      debugPrint('SyncService.pullFromServer failed: $e');
    }
  }

  static Future<void> _pushInternal(String targetUrl, {http.Client? client}) async {
    final httpClient = _resolveClient(client);
    final int startedAtMs = DateTime.now().millisecondsSinceEpoch;
    try {
      // Loại bỏ hoàn toàn mục riêng tư (category: 'secret') khỏi luồng đồng bộ công khai
      final historyPayload = WatchHistoryService.instance.exportForSync(excludeCategory: 'secret');
      final favoritesPayload = FavoritesService.instance.exportForSync(excludeCategory: 'secret');
      final sentDeletedFavIds = List<String>.from(FavoritesService.instance.pendingDeletions);
      final sentDeletedHistoryIds = List<String>.from(WatchHistoryService.instance.pendingDeletions);

      final body = {
        'key': _syncKey,
        'history': historyPayload,
        'favorites': favoritesPayload,
        'deletedFavoriteIds': sentDeletedFavIds,
        'deletedHistoryIds': sentDeletedHistoryIds,
      };

      final url = Uri.parse('$targetUrl/api/user/sync');
      final res = await httpClient
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 200) {
        _lastPullAt = DateTime.now();
        // Chỉ xóa đúng snapshot các ID đã được gửi thành công lên server
        WatchHistoryService.instance.removePendingDeletions(sentDeletedHistoryIds);
        FavoritesService.instance.removePendingDeletions(sentDeletedFavIds);

        final resBody = await _decodeBytes(res.bodyBytes);
        if (resBody is Map && resBody['success'] == true && resBody['data'] is Map) {
          _applySyncData(resBody['data'] as Map, startedAtMs);
        }
      }
    } catch (e) {
      debugPrint('SyncService.pushToServer failed: $e');
    }
  }
}
