import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

class VolPiAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  static VolPiAudioHandler? _instance;
  static bool _isInitialized = false;
  static Future<VolPiAudioHandler>? _initFuture;

  static VolPiAudioHandler get instance => _instance ??= VolPiAudioHandler._internal();

  static Future<VolPiAudioHandler> init() {
    if (_isInitialized && _instance != null) return Future.value(_instance!);
    return _initFuture ??= _doInit();
  }

  static Future<VolPiAudioHandler> _doInit() async {
    final handler = instance;
    // Trên Android / Android TV: dùng trực tiếp just_audio + BaseAudioHandler trong RAM,
    // không gọi AudioService.init để tránh crash ForegroundService / AudioServiceActivity trên Android TV.
    if (!kIsWeb && Platform.isAndroid) {
      _isInitialized = true;
      return handler;
    }
    try {
      await AudioService.init<VolPiAudioHandler>(
        builder: () => handler,
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.volpi.volpiMedia.audio',
          androidNotificationChannelName: 'VolPi Media Audio Playback',
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
          notificationColor: Color(0xFF0284C7),
        ),
      ).timeout(const Duration(seconds: 4));
      _isInitialized = true;
    } catch (e) {
      debugPrint('[VolPiAudioHandler] AudioService.init fallback (local player active): $e');
    }
    return handler;
  }

  AudioPlayer? _playerInstance;
  final List<StreamSubscription<dynamic>> _playerSubs = [];
  int _currentIndex = -1;
  int _loadGeneration = 0;
  bool _handledCompletionForCurrentLoad = false;
  Duration _lastReportedBuffered = Duration.zero;

  final ValueNotifier<bool> shuffleEnabledNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> repeatOneNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<String?> lastErrorNotifier = ValueNotifier<String?>(null);
  final ValueNotifier<bool> isFallbackCompatNotifier = ValueNotifier<bool>(false);
  void Function(MediaItem nextItem)? onPrewarmNext;
  Timer? _prewarmTimer;
  final Random _rng = Random();

  AudioPlayer get _player {
    if (_playerInstance == null) {
      final p = AudioPlayer(
        audioLoadConfiguration: AudioLoadConfiguration(
          androidLoadControl: AndroidLoadControl(
            // Hi-Res Lossless buffer tuning: smooth 24-bit/96kHz FLAC without OOM on 1-2GB RAM TV boxes
            minBufferDuration: const Duration(seconds: 20),
            maxBufferDuration: const Duration(seconds: 45),
            bufferForPlaybackDuration: const Duration(milliseconds: 1500),
            bufferForPlaybackAfterRebufferDuration: const Duration(seconds: 3),
            targetBufferBytes: 16 * 1024 * 1024,
            prioritizeTimeOverSizeThresholds: false,
          ),
          darwinLoadControl: DarwinLoadControl(
            automaticallyWaitsToMinimizeStalling: true,
            preferredForwardBufferDuration: const Duration(seconds: 25),
          ),
        ),
      );
      _playerInstance = p;
      _initStreams(p);
    }
    return _playerInstance!;
  }

  AudioPlayer get player => _player;
  bool get hasActivePlayer => _playerInstance != null;
  int get currentIndex => _currentIndex;
  Stream<double> get volumeStream => _player.volumeStream;
  double get volume => _playerInstance?.volume ?? 1.0;
  Future<void> setVolume(double volume) => _player.setVolume(volume.clamp(0.0, 1.0));

  bool get isShuffleEnabled => shuffleEnabledNotifier.value;
  bool get isRepeatOne => repeatOneNotifier.value;

  void toggleShuffle() {
    shuffleEnabledNotifier.value = !shuffleEnabledNotifier.value;
  }

  void toggleRepeatOne() {
    repeatOneNotifier.value = !repeatOneNotifier.value;
  }

  /// Tạm dừng nhạc nền an toàn ngay cả khi bài hát đang trong quá trình tải (ngăn nhạc đè lên Video)
  Future<void> pauseIfPlaying() async {
    _loadGeneration++; // Hủy mọi tác vụ setAudioSource đang chạy dở để không tự play sau 2 giây
    final p = _playerInstance;
    if (p != null) {
      try {
        await p.pause();
      } catch (_) {}
    }
  }

  VolPiAudioHandler._internal();

  void _cancelPlayerSubs() {
    for (final sub in _playerSubs) {
      try {
        sub.cancel();
      } catch (_) {}
    }
    _playerSubs.clear();
  }

  void _initStreams(AudioPlayer audioPlayer) {
    _cancelPlayerSubs();
    _lastReportedBuffered = Duration.zero;

    // 1. Broadcast playback state to OS (Lockscreen, Notification, Dynamic Island)
    _playerSubs.add(audioPlayer.playbackEventStream.listen((PlaybackEvent event) {
      final playing = audioPlayer.playing;
      playbackState.add(
        playbackState.value.copyWith(
          controls: [
            MediaControl.skipToPrevious,
            if (playing) MediaControl.pause else MediaControl.play,
            MediaControl.skipToNext,
            MediaControl.stop,
          ],
          systemActions: const {
            MediaAction.seek,
            MediaAction.seekForward,
            MediaAction.seekBackward,
          },
          androidCompactActionIndices: const [0, 1, 2],
          processingState: const {
            ProcessingState.idle: AudioProcessingState.idle,
            ProcessingState.loading: AudioProcessingState.loading,
            ProcessingState.buffering: AudioProcessingState.buffering,
            ProcessingState.ready: AudioProcessingState.ready,
            ProcessingState.completed: AudioProcessingState.completed,
          }[audioPlayer.processingState]!,
          playing: playing,
          updatePosition: audioPlayer.position,
          bufferedPosition: audioPlayer.bufferedPosition,
          speed: audioPlayer.speed,
          queueIndex: _currentIndex,
        ),
      );
    }, onError: (Object e, StackTrace st) {
      debugPrint('[VolPiAudioHandler] Playback stream error: $e');
      _reportError(e, mediaItem.value?.title);
    }));

    // 2. Broadcast duration updates
    _playerSubs.add(audioPlayer.durationStream.listen((duration) {
      if (duration != null && mediaItem.value != null) {
        mediaItem.add(mediaItem.value!.copyWith(duration: duration));
      }
    }));

    // 2b. Throttle buffered position updates (mỗi >= 3s) để tránh bão rebuild MiniPlayer & danh sách nhạc trên TV yếu
    _playerSubs.add(audioPlayer.bufferedPositionStream.listen((buffered) {
      if ((buffered - _lastReportedBuffered).abs() < const Duration(seconds: 3)) {
        return;
      }
      _lastReportedBuffered = buffered;
      playbackState.add(
        playbackState.value.copyWith(
          updatePosition: audioPlayer.position,
          bufferedPosition: buffered,
        ),
      );
    }));

    // 3. Auto-play next track when track completes (deduplicated per track load)
    _playerSubs.add(audioPlayer.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        if (!_handledCompletionForCurrentLoad) {
          _handledCompletionForCurrentLoad = true;
          if (repeatOneNotifier.value) {
            _replayCurrent();
          } else {
            skipToNext();
          }
        }
      } else if (state.processingState == ProcessingState.ready) {
        _handledCompletionForCurrentLoad = false;
      }
    }));
  }

  Future<void> _replayCurrent() async {
    try {
      await _player.seek(Duration.zero);
      // Không await _player.play() vì just_audio.play() chỉ hoàn tất khi bài kết thúc/pause
      unawaited(_player.play().catchError((_) {}));
    } catch (e) {
      debugPrint('[VolPiAudioHandler] Replay error: $e');
    }
  }

  /// Sets playlist and starts playing track at index
  Future<void> setPlaylist(List<MediaItem> items, {int initialIndex = 0}) async {
    if (items.isEmpty) return;
    queue.add(items);
    _currentIndex = initialIndex.clamp(0, items.length - 1);
    await _playCurrent();
  }

  String _formatFriendlyError(Object e, String? trackTitle) {
    final msg = e.toString().toLowerCase();
    final name = (trackTitle != null && trackTitle.isNotEmpty) ? '"$trackTitle"' : 'bài hát này';
    if (msg.contains('422') || msg.contains('416') || msg.contains('empty_file')) {
      return 'Không thể phát $name: file trên Google Drive bị rỗng (0 byte).';
    }
    if (msg.contains('403')) {
      return 'Không thể phát $name: chưa có quyền truy cập file (403).';
    }
    if (msg.contains('429') || msg.contains('quota')) {
      return 'Google Drive giới hạn lượt tải (429). Vui lòng kiểm tra kết nối OAuth.';
    }
    if (msg.contains('timeout') || msg.contains('socket')) {
      return 'Quá thời gian tải $name. Vui lòng thử lại.';
    }
    return 'Không thể phát $name. Định dạng không hỗ trợ hoặc lỗi kết nối.';
  }

  void _reportError(Object e, String? trackTitle) {
    final friendly = _formatFriendlyError(e, trackTitle);
    // Force notification even if same error text repeats
    lastErrorNotifier.value = null;
    lastErrorNotifier.value = friendly;
  }

  String? _buildCompatFallbackUrl(String originalUrl) {
    if (!originalUrl.contains('/api/gdrive/stream/') || originalUrl.contains('mode=compat')) {
      return null;
    }
    final uri = Uri.tryParse(originalUrl);
    if (uri == null) return null;
    final params = Map<String, String>.from(uri.queryParameters);
    params['mode'] = 'compat';
    final segs = List<String>.from(uri.pathSegments);
    if (segs.length >= 5) {
      final last = segs.last;
      if (!last.toLowerCase().endsWith('.mp3')) {
        params.putIfAbsent('orig', () => last);
        segs[segs.length - 1] = '$last.mp3';
      }
    }
    return uri.replace(pathSegments: segs, queryParameters: params).toString();
  }

  void _schedulePrewarmNext(int gen) {
    _prewarmTimer?.cancel();
    if (onPrewarmNext == null) return;
    final list = queue.value;
    if (list.length <= 1) return;
    final nextIdx = _currentIndex + 1;
    if (nextIdx < 0 || nextIdx >= list.length) return;
    final nextItem = list[nextIdx];
    _prewarmTimer = Timer(const Duration(seconds: 3), () {
      if (gen != _loadGeneration) return;
      onPrewarmNext?.call(nextItem);
    });
  }

  Future<void> _playCurrent() async {
    if (_currentIndex < 0 || _currentIndex >= queue.value.length) return;
    final int gen = ++_loadGeneration;
    _prewarmTimer?.cancel();
    _handledCompletionForCurrentLoad = false;
    _lastReportedBuffered = Duration.zero;
    lastErrorNotifier.value = null;
    isFallbackCompatNotifier.value = false;
    final item = queue.value[_currentIndex];
    mediaItem.add(item);

    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.loading,
        playing: true,
        updatePosition: Duration.zero,
        bufferedPosition: Duration.zero,
        queueIndex: _currentIndex,
      ),
    );

    try {
      await _player.stop();
      if (gen != _loadGeneration) return;
      await _player.setAudioSource(
        AudioSource.uri(
          Uri.parse(item.id),
          tag: item,
        ),
      );
      if (gen != _loadGeneration) return;
      unawaited(_player.play().catchError((_) {}));
      _schedulePrewarmNext(gen);
    } catch (e) {
      debugPrint('[VolPiAudioHandler] Error loading Hi-Res track: $e');
      if (gen != _loadGeneration) return;

      // Auto-fallback to universal 320k MP3 stream if device codec fails on a Hi-Res file
      final errLower = e.toString().toLowerCase();
      final isHardError = errLower.contains('422') ||
          errLower.contains('416') ||
          errLower.contains('403') ||
          errLower.contains('404') ||
          errLower.contains('empty_file');
      final fallbackUrl = isHardError ? null : _buildCompatFallbackUrl(item.id);

      if (fallbackUrl != null) {
        try {
          debugPrint('[VolPiAudioHandler] Auto-fallback to 320k compat: $fallbackUrl');
          await _player.stop();
          if (gen != _loadGeneration) return;
          await _player.setAudioSource(
            AudioSource.uri(
              Uri.parse(fallbackUrl),
              tag: item,
            ),
          );
          if (gen != _loadGeneration) return;
          isFallbackCompatNotifier.value = true;
          unawaited(_player.play().catchError((_) {}));
          _schedulePrewarmNext(gen);
          return;
        } catch (fallbackErr) {
          debugPrint('[VolPiAudioHandler] Fallback compat also failed: $fallbackErr');
        }
      }

      if (gen == _loadGeneration) {
        _reportError(e, item.title);
        playbackState.add(
          playbackState.value.copyWith(
            processingState: AudioProcessingState.idle,
            playing: false,
          ),
        );
      }
    }
  }

  @override
  Future<void> play() async {
    unawaited(_player.play().catchError((_) {}));
  }

  @override
  Future<void> pause() async {
    await _playerInstance?.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    await _playerInstance?.seek(position);
  }

  @override
  Future<void> skipToNext() async {
    final list = queue.value;
    if (list.isEmpty) return;
    if (shuffleEnabledNotifier.value && list.length > 1) {
      int nextIdx = _rng.nextInt(list.length);
      if (nextIdx == _currentIndex) {
        nextIdx = (_currentIndex + 1) % list.length;
      }
      _currentIndex = nextIdx;
      await _playCurrent();
      return;
    }
    if (_currentIndex < list.length - 1) {
      _currentIndex++;
      await _playCurrent();
    } else {
      await _playerInstance?.seek(Duration.zero);
      await _playerInstance?.pause();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if ((_playerInstance?.position.inSeconds ?? 0) > 3) {
      await _playerInstance?.seek(Duration.zero);
      return;
    }
    if (_currentIndex > 0) {
      _currentIndex--;
      await _playCurrent();
    } else {
      await _playerInstance?.seek(Duration.zero);
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index >= 0 && index < queue.value.length) {
      _currentIndex = index;
      await _playCurrent();
    }
  }

  /// Dừng hẳn nhạc, ẩn MiniPlayer và giải phóng hoàn toàn native ExoPlayer khỏi RAM Android TV
  Future<void> stopAndClear() async {
    _loadGeneration++;
    _prewarmTimer?.cancel();
    isFallbackCompatNotifier.value = false;
    _cancelPlayerSubs();
    final old = _playerInstance;
    _playerInstance = null;
    if (old != null) {
      try {
        await old.stop();
        await old.dispose();
      } catch (_) {}
    }
    mediaItem.add(null);
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.idle,
        playing: false,
      ),
    );
  }

  @override
  Future<void> stop() async {
    await _playerInstance?.stop();
    await super.stop();
  }

  void dispose() {
    _loadGeneration++;
    _prewarmTimer?.cancel();
    _cancelPlayerSubs();
    final old = _playerInstance;
    _playerInstance = null;
    old?.dispose();
    shuffleEnabledNotifier.dispose();
    repeatOneNotifier.dispose();
    lastErrorNotifier.dispose();
    isFallbackCompatNotifier.dispose();
  }
}
