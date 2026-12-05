import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/audio_player_handler.dart';
import '../services/player_settings_service.dart';
import 'tv_focusable_card.dart';

class MusicPlayerBottomSheet extends StatefulWidget {
  const MusicPlayerBottomSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const MusicPlayerBottomSheet(),
    );
  }

  @override
  State<MusicPlayerBottomSheet> createState() => _MusicPlayerBottomSheetState();
}

class _MusicPlayerBottomSheetState extends State<MusicPlayerBottomSheet> with SingleTickerProviderStateMixin {
  static final RegExp _extRe = RegExp(r'\.(flac|mp3|m4a|wav|aac|ogg|opus|wma|alac|dsf|dff|ape|wv|aiff|aif)$', caseSensitive: false);
  static final bool _animateVinyl = kIsWeb || !Platform.isAndroid;

  AnimationController? _vinylController;
  StreamSubscription<PlaybackState>? _stateSub;
  bool _showQueue = false;
  bool _poppingOnEmpty = false;

  @override
  void initState() {
    super.initState();
    final handler = VolPiAudioHandler.instance;
    if (_animateVinyl) {
      _vinylController = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 18),
      );
      if (handler.playbackState.value.playing) {
        _vinylController!.repeat();
      }
      _stateSub = handler.playbackState.listen((state) {
        if (!mounted || _vinylController == null) return;
        if (state.playing && !_vinylController!.isAnimating) {
          _vinylController!.repeat();
        } else if (!state.playing && _vinylController!.isAnimating) {
          _vinylController!.stop();
        }
      });
    }
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _vinylController?.dispose();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _extractAudioExt(String title) {
    final m = _extRe.firstMatch(title.trim());
    return m != null ? m.group(1)!.toUpperCase() : 'AUDIO';
  }

  String _cleanTitle(String title) {
    return title.replaceFirst(_extRe, '').trim();
  }

  @override
  Widget build(BuildContext context) {
    final handler = VolPiAudioHandler.instance;
    final size = MediaQuery.sizeOf(context);
    final isMobile = size.width < 700;
    final isCompactLandscape = size.height < 640 && size.width >= 600;

    return StreamBuilder<MediaItem?>(
      stream: handler.mediaItem,
      initialData: handler.mediaItem.valueOrNull,
      builder: (context, mediaSnapshot) {
        final item = mediaSnapshot.data;
        if (item == null) {
          if (!_poppingOnEmpty) {
            _poppingOnEmpty = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
            });
          }
          return const SizedBox.shrink();
        }

        final rawTitle = item.title;
        final title = _cleanTitle(rawTitle);
        final artist = item.artist ?? 'Nghệ sĩ';
        final album = item.album ?? 'Album';
        final artUri = item.artUri?.toString();
        final ext = _extractAudioExt(rawTitle);
        final dur = item.duration ?? Duration.zero;

        return StreamBuilder<PlaybackState>(
          stream: handler.playbackState.distinct(
            (a, b) => a.playing == b.playing && a.processingState == b.processingState,
          ),
          initialData: handler.playbackState.value,
          builder: (context, stateSnapshot) {
            final state = stateSnapshot.data;

            return Container(
              height: size.height * (isMobile ? 0.90 : 0.88),
              decoration: const BoxDecoration(
                color: Color(0xFF141414),
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(top: BorderSide(color: Color(0xFF262626), width: 1.5)),
              ),
              child: Column(
                children: [
                  // Top Drag Handle & Controls (TV D-pad focusable)
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: 18, vertical: isCompactLandscape ? 8 : 12),
                    child: Row(
                      children: [
                        TvFocusableCard(
                          onTap: () => Navigator.of(context).pop(),
                          borderRadius: BorderRadius.circular(20),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white70, size: 26),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                album,
                                style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const Text(
                                'ĐANG PHÁT TỪ VOLPI MUSIC',
                                style: TextStyle(color: Color(0xFF38BDF8), fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        TvFocusableCard(
                          onTap: () => setState(() => _showQueue = !_showQueue),
                          borderRadius: BorderRadius.circular(20),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              _showQueue ? Icons.queue_music_rounded : Icons.queue_music_outlined,
                              color: _showQueue ? const Color(0xFF38BDF8) : Colors.white70,
                              size: 24,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  Expanded(
                    child: _showQueue
                        ? _buildQueueList(handler)
                        : _buildPlayerContent(
                            title,
                            artist,
                            artUri,
                            ext,
                            dur,
                            state,
                            handler,
                            isMobile,
                            isCompactLandscape,
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildVinylArtwork(String? artUri, double diameter) {
    final double innerSize = diameter * 0.48;
    Widget disc = Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const RadialGradient(
          colors: [
            Color(0xFF1E293B),
            Color(0xFF0F172A),
            Color(0xFF020617),
          ],
          stops: [0.3, 0.7, 1.0],
        ),
        border: Border.all(color: const Color(0xFF334155), width: 3),
      ),
      child: Center(
        child: Container(
          width: innerSize,
          height: innerSize,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Color(0xFF0369A1),
          ),
          clipBehavior: Clip.antiAlias,
          child: artUri != null && artUri.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: artUri,
                  fit: BoxFit.cover,
                  memCacheWidth: 240,
                  memCacheHeight: 240,
                  fadeInDuration: Duration.zero,
                  fadeOutDuration: Duration.zero,
                  errorWidget: (_, __, ___) => const Icon(Icons.music_note_rounded, color: Colors.white, size: 42),
                )
              : const Icon(Icons.music_note_rounded, color: Colors.white, size: 42),
        ),
      ),
    );

    if (_vinylController != null) {
      disc = RepaintBoundary(
        child: RotationTransition(
          turns: _vinylController!,
          child: disc,
        ),
      );
    }
    return disc;
  }

  /// Scoped positionStream StreamBuilder: ONLY rebuilds seek bar & timestamps (never vinyl or buttons)
  Widget _buildScopedSeekSection(Duration dur, VolPiAudioHandler handler) {
    final stream = handler.hasActivePlayer ? handler.player.positionStream : const Stream<Duration>.empty();
    return RepaintBoundary(
      child: StreamBuilder<Duration>(
        stream: stream,
        initialData: handler.playbackState.value.position,
        builder: (context, posSnap) {
          final pos = posSnap.data ?? Duration.zero;
          final bufferedPos = handler.hasActivePlayer ? handler.player.bufferedPosition : Duration.zero;
          final maxMs = dur.inMilliseconds.toDouble() > 0 ? dur.inMilliseconds.toDouble() : 1.0;

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: dur.inMilliseconds > 0
                            ? (bufferedPos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                            : 0.0,
                        minHeight: 4.0,
                        backgroundColor: const Color(0xFF1E293B),
                        valueColor: AlwaysStoppedAnimation<Color>(const Color(0xFF38BDF8).withOpacity(0.35)),
                      ),
                    ),
                  ),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4.0,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                      activeTrackColor: const Color(0xFF38BDF8),
                      inactiveTrackColor: Colors.transparent,
                      thumbColor: Colors.white,
                    ),
                    child: Slider(
                      min: 0,
                      max: maxMs,
                      value: pos.inMilliseconds.toDouble().clamp(0.0, maxMs),
                      onChanged: (val) => handler.seek(Duration(milliseconds: val.toInt())),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_formatDuration(pos), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                    if (dur.inMilliseconds > 0 && bufferedPos.inMilliseconds > 0)
                      Text(
                        'Đã nạp: ${_formatDuration(bufferedPos)} (${((bufferedPos.inMilliseconds / dur.inMilliseconds) * 100).clamp(0, 100).toInt()}%)',
                        style: TextStyle(color: const Color(0xFF38BDF8).withOpacity(0.75), fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    Text(_formatDuration(dur), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTransportControls(bool playing, bool isBuffering, VolPiAudioHandler handler, {bool compact = false}) {
    final double playSize = compact ? 54 : 64;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: handler.shuffleEnabledNotifier,
          builder: (_, isShuffle, __) => TvFocusableCard(
            onTap: handler.toggleShuffle,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                Icons.shuffle_rounded,
                size: compact ? 20 : 22,
                color: isShuffle ? const Color(0xFF38BDF8) : Colors.white54,
              ),
            ),
          ),
        ),
        SizedBox(width: compact ? 8 : 10),
        TvFocusableCard(
          onTap: () => handler.skipToPrevious(),
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(Icons.skip_previous_rounded, color: Colors.white, size: compact ? 30 : 34),
          ),
        ),
        SizedBox(width: compact ? 10 : 14),
        TvFocusableCard(
          autoFocus: true,
          onTap: () => playing ? handler.pause() : handler.play(),
          borderRadius: BorderRadius.circular(36),
          child: Container(
            width: playSize,
            height: playSize,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [Color(0xFF38BDF8), Color(0xFF0284C7)],
              ),
            ),
            child: Center(
              child: isBuffering
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: compact ? 30 : 34,
                    ),
            ),
          ),
        ),
        SizedBox(width: compact ? 10 : 14),
        TvFocusableCard(
          onTap: () => handler.skipToNext(),
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(Icons.skip_next_rounded, color: Colors.white, size: compact ? 30 : 34),
          ),
        ),
        SizedBox(width: compact ? 8 : 10),
        ValueListenableBuilder<bool>(
          valueListenable: handler.repeatOneNotifier,
          builder: (_, isRepeat, __) => TvFocusableCard(
            onTap: handler.toggleRepeatOne,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                isRepeat ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                size: compact ? 20 : 22,
                color: isRepeat ? const Color(0xFF38BDF8) : Colors.white54,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVolumeRow(VolPiAudioHandler handler, {bool compact = false}) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 24),
      child: StreamBuilder<double>(
        stream: handler.volumeStream,
        initialData: handler.volume,
        builder: (context, volSnap) {
          final vol = volSnap.data ?? 1.0;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B).withOpacity(0.6),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(
              children: [
                TvFocusableCard(
                  onTap: () => handler.setVolume(vol == 0 ? 1.0 : 0.0),
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(
                      vol == 0
                          ? Icons.volume_off_rounded
                          : (vol < 0.5 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
                      color: const Color(0xFF38BDF8),
                      size: 20,
                    ),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3.5,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                      activeTrackColor: const Color(0xFF38BDF8),
                      inactiveTrackColor: Colors.white12,
                      thumbColor: Colors.white,
                    ),
                    child: Slider(
                      value: vol.clamp(0.0, 1.0),
                      min: 0.0,
                      max: 1.0,
                      onChanged: (newVol) => handler.setVolume(newVol),
                    ),
                  ),
                ),
                SizedBox(
                  width: 38,
                  child: Text(
                    '${(vol * 100).round()}%',
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildPlayerContent(
    String title,
    String artist,
    String? artUri,
    String ext,
    Duration dur,
    PlaybackState? state,
    VolPiAudioHandler handler,
    bool isMobile,
    bool isCompactLandscape,
  ) {
    final playing = state?.playing ?? false;
    final isBuffering = state?.processingState == AudioProcessingState.buffering ||
        state?.processingState == AudioProcessingState.loading;

    final Widget qualityBadge = ValueListenableBuilder<bool>(
      valueListenable: handler.isFallbackCompatNotifier,
      builder: (_, isFallback, __) {
        return ValueListenableBuilder<String>(
          valueListenable: PlayerSettingsService.instance.musicQualityNotifier,
          builder: (_, mode, __) {
            final bool isCompat = isFallback || mode == 'compat';
            final bool isDsd = ext == 'DSF' || ext == 'DFF';
            final bool isLossless = ext == 'FLAC' || ext == 'WAV' || ext == 'ALAC' || ext == 'AIFF' || ext == 'M4A' || isDsd;
            final Color badgeColor = isCompat
                ? const Color(0xFF38BDF8)
                : (isDsd ? const Color(0xFFFBBF24) : (isLossless ? const Color(0xFF38BDF8) : Colors.white70));
            final String badgeText = isFallback
                ? '⚡ 320K AUTO FALLBACK ($ext)'
                : (mode == 'compat'
                    ? '🎵 320K TIÊU CHUẨN ($ext)'
                    : (isDsd
                        ? '✨ HI-RES DSD → 24-BIT / 88.2kHz LOSSLESS'
                        : (ext == 'FLAC'
                            ? '✨ FLAC HI-RES LOSSLESS'
                            : (ext == 'M4A' || ext == 'ALAC'
                                ? '✨ ALAC LOSSLESS'
                                : (ext == 'WAV' ? '✨ WAV PCM LOSSLESS' : '🎵 $ext HIGH QUALITY')))));
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: badgeColor.withOpacity(0.16),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: badgeColor.withOpacity(0.45)),
              ),
              child: Text(
                badgeText,
                style: TextStyle(color: badgeColor, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
            );
          },
        );
      },
    );

    // Giao diện 2 cột ngang cho Android TV (960x540dp) / màn hình thấp để không bao giờ bị tràn dọc
    if (isCompactLandscape) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 6, 28, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildVinylArtwork(artUri, 180),
                const SizedBox(height: 12),
                qualityBadge,
              ],
            ),
            const SizedBox(width: 28),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    artist,
                    style: const TextStyle(color: Colors.white60, fontSize: 13),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 12),
                  _buildScopedSeekSection(dur, handler),
                  const SizedBox(height: 10),
                  _buildTransportControls(playing, isBuffering, handler, compact: true),
                  const SizedBox(height: 10),
                  _buildVolumeRow(handler, compact: true),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          _buildVinylArtwork(artUri, isMobile ? 200 : 230),
          const SizedBox(height: 18),
          qualityBadge,
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          Text(
            artist,
            style: const TextStyle(color: Colors.white60, fontSize: 13),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 16),
          _buildScopedSeekSection(dur, handler),
          const SizedBox(height: 12),
          _buildTransportControls(playing, isBuffering, handler),
          const SizedBox(height: 14),
          _buildVolumeRow(handler),
        ],
      ),
    );
  }

  Widget _buildQueueList(VolPiAudioHandler handler) {
    return StreamBuilder<List<MediaItem>>(
      stream: handler.queue,
      initialData: handler.queue.value,
      builder: (context, snapshot) {
        final list = snapshot.data ?? [];
        if (list.isEmpty) {
          return const Center(child: Text('Danh sách phát trống', style: TextStyle(color: Colors.white54)));
        }

        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          itemCount: list.length,
          itemBuilder: (context, index) {
            final track = list[index];
            final isCurrent = index == handler.currentIndex;

            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: TvFocusableCard(
                autoFocus: isCurrent || (handler.currentIndex < 0 && index == 0),
                onTap: () => handler.skipToQueueItem(index),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: isCurrent ? const Color(0xFF0284C7).withOpacity(0.2) : const Color(0xFF1E293B).withOpacity(0.5),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isCurrent ? const Color(0xFF38BDF8) : Colors.transparent,
                      width: 1.2,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: isCurrent ? const Color(0xFF38BDF8) : const Color(0xFF334155),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Center(
                          child: isCurrent
                              ? const Icon(Icons.equalizer_rounded, color: Colors.white, size: 18)
                              : Text('${index + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _cleanTitle(track.title),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isCurrent ? const Color(0xFF38BDF8) : Colors.white,
                                fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              track.artist ?? 'Nghệ sĩ',
                              style: const TextStyle(color: Colors.white54, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
