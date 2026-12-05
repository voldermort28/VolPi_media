import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class PlayerSettingsService {
  static final PlayerSettingsService _instance = PlayerSettingsService._();
  static PlayerSettingsService get instance => _instance;
  PlayerSettingsService._();

  double _volume = 1.0;
  bool _isMuted = false;
  double _preMuteVolume = 1.0;
  bool _useNetflixUI = true;
  String _musicQualityMode = 'hires'; // 'hires' (Bit-Exact Lossless/Hi-Res) | 'compat' (320k MP3)
  bool _isInitialized = false;
  bool _hasUserModified = false;
  bool _dirty = false;
  String? _cachedDocsPath;
  Future<void>? _initFuture;
  Timer? _writeDebounce;
  Future<void> _writeQueue = Future.value();

  final ValueNotifier<bool> uiChangeNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<String> musicQualityNotifier = ValueNotifier<String>('hires');

  double get volume => _volume;
  bool get isMuted => _isMuted;
  double get preMuteVolume => _preMuteVolume;
  bool get useNetflixUI => _useNetflixUI;
  String get musicQualityMode => _musicQualityMode;
  bool get isHiResMusic => _musicQualityMode != 'compat';

  Future<String> _getDocsPath() async {
    if (_cachedDocsPath != null) return _cachedDocsPath!;
    final dir = await getApplicationDocumentsDirectory();
    _cachedDocsPath = dir.path;
    return _cachedDocsPath!;
  }

  /// Khởi tạo và nạp cài đặt đã lưu từ file JSON vào RAM (memoized, chống ghi đè nếu user đã chỉnh)
  Future<void> init() {
    if (_isInitialized) return Future.value();
    return _initFuture ??= _doInit();
  }

  Future<void> _doInit() async {
    try {
      final path = await _getDocsPath();
      final file = File('$path/volpi_player_settings.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        if (content.trim().isNotEmpty) {
          final data = jsonDecode(content);
          if (data is Map<String, dynamic> && !_hasUserModified) {
            if (data['volume'] is num) {
              _volume = (data['volume'] as num).toDouble().clamp(0.0, 1.0);
            }
            if (data['isMuted'] is bool) {
              _isMuted = data['isMuted'] as bool;
            }
            if (data['preMuteVolume'] is num) {
              _preMuteVolume = (data['preMuteVolume'] as num).toDouble().clamp(0.0, 1.0);
            }
            _useNetflixUI = true;
            uiChangeNotifier.value = _useNetflixUI;
            if (data['musicQualityMode'] is String) {
              final m = (data['musicQualityMode'] as String).toLowerCase();
              _musicQualityMode = (m == 'compat') ? 'compat' : 'hires';
              musicQualityNotifier.value = _musicQualityMode;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('PlayerSettingsService.init error: $e');
    } finally {
      _isInitialized = true;
    }
  }

  /// Cập nhật và lưu cài đặt giao diện
  void setUseNetflixUI(bool value) {
    if (_useNetflixUI != value) {
      _useNetflixUI = value;
      uiChangeNotifier.value = value;
      _dirty = true;
      _scheduleWrite();
    }
  }

  /// Cập nhật và lưu chế độ chất lượng nhạc ('hires' hoặc 'compat')
  void setMusicQualityMode(String mode) {
    final normalized = (mode == 'compat') ? 'compat' : 'hires';
    if (_musicQualityMode != normalized) {
      _hasUserModified = true;
      _musicQualityMode = normalized;
      musicQualityNotifier.value = normalized;
      _dirty = true;
      _scheduleWrite();
    }
  }

  /// Cập nhật và lưu mức âm lượng bền vững (có debounce 300ms chống ghi đĩa liên tục khi kéo slider)
  void saveVolume({required double volume, required bool isMuted, double? preMuteVolume}) {
    _hasUserModified = true;
    _volume = volume.clamp(0.0, 1.0);
    _isMuted = isMuted;
    if (preMuteVolume != null) {
      _preMuteVolume = preMuteVolume.clamp(0.0, 1.0);
    }
    _dirty = true;
    _scheduleWrite();
  }

  /// Xả ngay dữ liệu âm lượng chưa kịp ghi xuống đĩa (gọi khi thoát player / thoát app)
  Future<void> flush() async {
    _writeDebounce?.cancel();
    _writeDebounce = null;
    if (_dirty) {
      _enqueueWrite();
    }
    await _writeQueue;
  }

  void _scheduleWrite() {
    _writeDebounce?.cancel();
    _writeDebounce = Timer(const Duration(milliseconds: 300), () {
      _enqueueWrite();
    });
  }

  void _enqueueWrite() {
    _writeQueue = _writeQueue.then((_) => _writeToDisk()).catchError((_) {});
  }

  Future<void> _writeToDisk() async {
    if (!_dirty) return;
    _dirty = false;
    try {
      final path = await _getDocsPath();
      final file = File('$path/volpi_player_settings.json');
      final tmpFile = File('$path/volpi_player_settings.json.tmp');
      final data = {
        'volume': _volume,
        'isMuted': _isMuted,
        'preMuteVolume': _preMuteVolume,
        'useNetflixUI': _useNetflixUI,
        'musicQualityMode': _musicQualityMode,
      };
      await tmpFile.writeAsString(jsonEncode(data), flush: true);
      await tmpFile.rename(file.path);
    } catch (e) {
      _dirty = true;
      debugPrint('PlayerSettingsService._writeToDisk error: $e');
    }
  }
}
