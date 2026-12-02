import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'api/api_service.dart';
import 'layout/adaptive_layout.dart';
import 'layout/netflix_layout.dart';

import 'services/favorites_service.dart';
import 'services/gdrive_cache_manager.dart';
import 'services/player_settings_service.dart';
import 'services/update_service.dart';
import 'services/watch_history_service.dart';
import 'services/audio_player_handler.dart';

class _MemoryPressureObserver with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    GDriveCacheManager().clearMemoryOnly();
    ApiService.clearGlobalMemoryCaches();
    NetflixLayout.memoryPressureNotifier.value++;
    debugPrint('[MemoryGuard] Evicted imageCache, RAM caches & inactive tabs on OS memory pressure');
  }
}

final _MemoryPressureObserver _memoryObserver = _MemoryPressureObserver();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Chặn toàn bộ lỗi UI & Async chưa bắt được để tránh văng app đột ngột trên Android TV
  FlutterError.onError = (FlutterErrorDetails details) {
    debugPrint('[FlutterError] ${details.exceptionAsString()}');
  };
  WidgetsBinding.instance.platformDispatcher.onError = (Object error, StackTrace stack) {
    debugPrint('[AsyncError] $error');
    return true;
  };

  // Tự động xả cache ảnh ngay lập tức khi Android TV cảnh báo thiếu RAM (tránh bị lmkd giết app)
  WidgetsBinding.instance.addObserver(_memoryObserver);

  // Giới hạn ImageCache chặt chẽ hơn trên Android TV (RAM 1.5-2GB) để tránh tràn VRAM & GC giật
  final bool isAndroid = !kIsWeb && Platform.isAndroid;
  PaintingBinding.instance.imageCache.maximumSize = isAndroid ? 60 : 110;
  PaintingBinding.instance.imageCache.maximumSizeBytes = isAndroid ? (14 << 20) : (24 << 20);

  // Allow all orientations (TV landscape, Phone portrait/landscape, iPad both)
  try {
    unawaited(
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]),
    );
  } catch (e) {
    debugPrint('[Main] setPreferredOrientations warning: $e');
  }

  Future<void> safeInit(String name, Future<dynamic> Function() task) async {
    try {
      await task().timeout(const Duration(milliseconds: 1500));
    } catch (e) {
      debugPrint('[Main] $name init fallback: $e');
    }
  }

  // Khởi tạo các service lưu trữ nhẹ vào RAM (có timeout bảo vệ tuyệt đối không treo màn hình khởi động)
  await Future.wait([
    safeInit('WatchHistory', () => WatchHistoryService.instance.init()),
    safeInit('Favorites', () => FavoritesService.instance.init()),
    safeInit('PlayerSettings', () => PlayerSettingsService.instance.init()),
  ]);

  final apiService = ApiService();

  runApp(VolPiMediaApp(apiService: apiService));

  // Khởi tạo AudioService và dọn dẹp APK ngầm sau khi UI đã hiển thị (không bao giờ chặn runApp)
  unawaited(VolPiAudioHandler.init());
  unawaited(UpdateService.cleanupStaleApk());
}

class VolPiMediaApp extends StatelessWidget {
  final ApiService apiService;

  const VolPiMediaApp({super.key, required this.apiService});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VolPi Media',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0F0F0F),
        primaryColor: const Color(0xFF38BDF8),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          secondary: Color(0xFF0284C7),
          surface: Color(0xFF1E293B),
        ),
        fontFamily: 'Roboto',
      ),
      home: AdaptiveLayout(apiService: apiService),
    );
  }
}
