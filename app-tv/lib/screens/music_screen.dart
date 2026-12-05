import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../api/api_service.dart';
import '../models/gdrive_model.dart';
import '../services/audio_player_handler.dart';
import '../services/gdrive_cache_manager.dart';
import '../services/player_settings_service.dart';
import '../widgets/tv_focusable_card.dart';
import '../widgets/music_player_bottom_sheet.dart';
import '../player/video_player_screen.dart';

class MusicScreen extends StatefulWidget {
  final ApiService apiService;
  final bool isActive;

  const MusicScreen({
    super.key,
    required this.apiService,
    this.isActive = false,
  });

  @override
  MusicScreenState createState() => MusicScreenState();
}

class MusicScreenState extends State<MusicScreen> {
  // 0: Nghe Nhạc, 1: Video & Phim
  int _mediaSubTab = 0;

  List<GDriveSourceModel> _sources = [];
  GDriveSourceModel? _selectedSource;
  bool _isLoading = true;
  bool _isSyncing = false;
  String? _errorMessage;
  int _folderRequestId = 0;

  // Breadcrumbs: each item is {'id': folderId, 'name': folderName}
  final List<Map<String, String>> _breadcrumbs = [];

  List<GDriveItemModel> _folders = [];
  List<GDriveItemModel> _tracks = [];
  List<GDriveItemModel> _videos = [];
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  final FocusNode _firstCardFocusNode = FocusNode(debugLabel: 'MusicFirstCard');
  final FocusNode _searchCardFocusNode = FocusNode(debugLabel: 'MusicSearchCard');
  final FocusNode _searchTextFieldFocusNode = FocusNode(debugLabel: 'MusicSearchInput');
  bool _isSearchActive = false;

  // Lightweight audio-state listener (avoids per-track StreamBuilders rebuilding 5x/sec on position ticks)
  StreamSubscription<MediaItem?>? _mediaItemSub;
  StreamSubscription<PlaybackState>? _playbackStateSub;
  String? _currentAudioMediaId;
  String? _currentAudioFileId;
  bool _isAudioPlaying = false;
  bool _isAudioBuffering = false;
  String _musicQualityMode = PlayerSettingsService.instance.musicQualityMode;

  FocusNode get firstCardFocusNode => _firstCardFocusNode;

  @override
  void initState() {
    super.initState();
    _searchTextFieldFocusNode.addListener(() {
      if (mounted && !_searchTextFieldFocusNode.hasFocus && _isSearchActive) {
        setState(() {
          _isSearchActive = false;
        });
      }
    });

    final handler = VolPiAudioHandler.instance;
    _currentAudioMediaId = handler.mediaItem.value?.id;
    _currentAudioFileId = handler.mediaItem.value?.extras?['fileId'] as String?;
    final initialState = handler.playbackState.value;
    _isAudioPlaying = initialState.playing;
    _isAudioBuffering = initialState.processingState == AudioProcessingState.buffering ||
        initialState.processingState == AudioProcessingState.loading;

    _mediaItemSub = handler.mediaItem.listen((item) {
      final nextId = item?.id;
      final nextFileId = item?.extras?['fileId'] as String?;
      if (mounted && (nextId != _currentAudioMediaId || nextFileId != _currentAudioFileId)) {
        setState(() {
          _currentAudioMediaId = nextId;
          _currentAudioFileId = nextFileId;
        });
      }
    });

    _playbackStateSub = handler.playbackState.listen((state) {
      final nextPlaying = state.playing;
      final nextBuffering = state.processingState == AudioProcessingState.buffering ||
          state.processingState == AudioProcessingState.loading;
      if (mounted && (nextPlaying != _isAudioPlaying || nextBuffering != _isAudioBuffering)) {
        setState(() {
          _isAudioPlaying = nextPlaying;
          _isAudioBuffering = nextBuffering;
        });
      }
    });

    handler.lastErrorNotifier.addListener(_onAudioError);
    PlayerSettingsService.instance.musicQualityNotifier.addListener(_onQualityModeChanged);
    handler.onPrewarmNext = (nextItem) {
      final nextFileId = nextItem.extras?['fileId'] as String?;
      final nextFileName = nextItem.extras?['fileName'] as String? ?? nextItem.title;
      if (nextFileId != null && nextFileId.isNotEmpty) {
        widget.apiService.prewarmGDriveAudio(
          nextFileId,
          fileName: nextFileName,
          audioQualityMode: PlayerSettingsService.instance.musicQualityMode,
        );
      }
    };

    _loadSources();
  }

  void _onQualityModeChanged() {
    final nextMode = PlayerSettingsService.instance.musicQualityMode;
    if (mounted && nextMode != _musicQualityMode) {
      setState(() {
        _musicQualityMode = nextMode;
      });
    }
  }

  void _toggleMusicQualityMode() {
    final nextMode = _musicQualityMode == 'compat' ? 'hires' : 'compat';
    PlayerSettingsService.instance.setMusicQualityMode(nextMode);
    if (mounted) {
      setState(() => _musicQualityMode = nextMode);
      final label = nextMode == 'hires'
          ? 'Đã bật chế độ Hi-Res Lossless (FLAC / ALAC / DSD 24-bit)'
          : 'Đã chuyển chế độ Tiêu chuẩn 320k (nhẹ mạng, chống giật)';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
            backgroundColor: nextMode == 'hires' ? const Color(0xFFB45309) : const Color(0xFF0369A1),
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }

    // Nếu đang phát nhạc từ thư mục hiện tại, áp dụng chế độ chất lượng mới ngay cho danh sách phát
    final playingFileId = _currentAudioFileId;
    if (playingFileId != null && _tracks.isNotEmpty) {
      final currentTrack = _tracks.cast<GDriveItemModel?>().firstWhere(
            (t) => t?.id == playingFileId,
            orElse: () => null,
          );
      if (currentTrack != null) {
        _playTrack(currentTrack, _tracks);
      }
    }
  }

  void _onAudioError() {
    final err = VolPiAudioHandler.instance.lastErrorNotifier.value;
    if (!mounted || err == null || err.isEmpty) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.error_outline_rounded, color: Colors.amber, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(err, style: const TextStyle(color: Colors.white, fontSize: 12))),
            ],
          ),
          backgroundColor: const Color(0xFF1E293B),
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  void dispose() {
    VolPiAudioHandler.instance.lastErrorNotifier.removeListener(_onAudioError);
    PlayerSettingsService.instance.musicQualityNotifier.removeListener(_onQualityModeChanged);
    _mediaItemSub?.cancel();
    _playbackStateSub?.cancel();
    _firstCardFocusNode.dispose();
    _searchCardFocusNode.dispose();
    _searchTextFieldFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    await _loadSources(forceRefresh: true);
  }

  Future<void> _loadSources({bool forceRefresh = false}) async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // Chỉ lấy các nguồn Google Drive CÔNG KHAI (isPrivate: false)
      final allSources = await widget.apiService.getGDriveSources(isPrivate: false, forceRefresh: forceRefresh);
      if (!mounted) return;

      setState(() {
        _sources = allSources;
        _isLoading = false;
      });

      if (allSources.isNotEmpty) {
        // Giữ nguyên nguồn người dùng đã chọn khi Refresh nếu vẫn tồn tại
        final prevId = _selectedSource?.id;
        final existing = prevId == null
            ? null
            : allSources.cast<GDriveSourceModel?>().firstWhere(
                  (s) => s?.id == prevId,
                  orElse: () => null,
                );
        if (existing != null) {
          _selectSource(existing, forceRefresh: forceRefresh);
        } else {
          _autoSelectSourceForSubTab(forceRefresh: forceRefresh);
        }
      } else {
        setState(() {
          _selectedSource = null;
          _folders = [];
          _tracks = [];
          _videos = [];
          _breadcrumbs.clear();
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Không thể tải nguồn media: $e';
      });
    }
  }

  void _autoSelectSourceForSubTab({bool forceRefresh = false}) {
    if (_sources.isEmpty) return;

    if (_mediaSubTab == 0) {
      // Nhạc: Ưu tiên chọn nguồn có chữ 'music' hoặc 'nhạc'
      final musicSource = _sources.firstWhere(
        (s) => s.name.toLowerCase().contains('music') || s.name.toLowerCase().contains('nhạc'),
        orElse: () => _sources.first,
      );
      _selectSource(musicSource, forceRefresh: forceRefresh);
    } else {
      // Video: Ưu tiên chọn nguồn có chữ 'phim' hoặc 'video' hoặc 'movie'
      final videoSource = _sources.firstWhere(
        (s) => s.name.toLowerCase().contains('phim') || s.name.toLowerCase().contains('video') || s.name.toLowerCase().contains('movie'),
        orElse: () => _sources.firstWhere(
          (s) => !s.name.toLowerCase().contains('music') && !s.name.toLowerCase().contains('nhạc'),
          orElse: () => _sources.first,
        ),
      );
      _selectSource(videoSource, forceRefresh: forceRefresh);
    }
  }

  void _setSubTab(int tab) {
    if (_mediaSubTab == tab) return;
    setState(() {
      _mediaSubTab = tab;
      _searchQuery = '';
      _searchController.clear();
    });
    _autoSelectSourceForSubTab();
  }

  void _selectSource(GDriveSourceModel source, {bool forceRefresh = false}) {
    setState(() {
      _selectedSource = source;
      _breadcrumbs.clear();
      _breadcrumbs.add({'id': source.folderId, 'name': source.name});
      _searchQuery = '';
      _searchController.clear();
    });
    _loadFolder(source.folderId, forceRefresh: forceRefresh);
  }

  Future<void> _loadFolder(String folderId, {bool forceRefresh = false}) async {
    if (!mounted) return;
    final int reqId = ++_folderRequestId;

    // 1. Check local cache (memory / disk) for 0ms instant display
    final cached = GDriveCacheManager().get(folderId) ?? await GDriveCacheManager().loadFromDisk(folderId);
    if (!mounted || reqId != _folderRequestId) return;

    if (cached != null && !forceRefresh) {
      setState(() {
        _folders = cached.folders;
        _tracks = cached.audios;
        _videos = cached.videos;
        _isLoading = false;
        _isSyncing = true;
        _errorMessage = null;
      });
    } else {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final result = await widget.apiService.getGDriveFolderContents(folderId, forceRefresh: forceRefresh);
      if (!mounted || reqId != _folderRequestId) return;

      if (result != null) {
        await GDriveCacheManager().set(folderId, result);
        if (!mounted || reqId != _folderRequestId) return;
        setState(() {
          _folders = result.folders;
          _tracks = result.audios;
          _videos = result.videos;
          _isLoading = false;
          _isSyncing = false;
          _errorMessage = null;
        });
      } else if (cached == null) {
        setState(() {
          _folders = [];
          _tracks = [];
          _videos = [];
          _isLoading = false;
          _isSyncing = false;
          _errorMessage = 'Thư mục trống hoặc không thể tải dữ liệu.';
        });
      } else {
        setState(() {
          _isSyncing = false;
        });
      }
    } catch (e) {
      if (!mounted || reqId != _folderRequestId) return;
      setState(() {
        _isLoading = false;
        _isSyncing = false;
        if (cached == null) {
          _errorMessage = 'Lỗi truy cập thư mục: $e';
        }
      });
    }
  }

  void _navigateToSubfolder(GDriveItemModel folder) {
    setState(() {
      _breadcrumbs.add({'id': folder.id, 'name': folder.name});
      _searchQuery = '';
      _searchController.clear();
    });
    _loadFolder(folder.id);
  }

  bool _navigateBack() {
    if (_breadcrumbs.length > 1) {
      setState(() {
        _breadcrumbs.removeLast();
        _searchQuery = '';
        _searchController.clear();
      });
      final current = _breadcrumbs.last;
      _loadFolder(current['id']!);
      return true;
    }
    return false;
  }

  void _playTrack(GDriveItemModel track, List<GDriveItemModel> trackList) {
    final targetIndex = trackList.indexWhere((t) => t.id == track.id);
    if (targetIndex == -1) return;

    final currentAlbum = _breadcrumbs.isNotEmpty ? _breadcrumbs.last['name'] ?? 'Album' : 'Album';
    final qualityMode = PlayerSettingsService.instance.musicQualityMode;

    // Tạo danh sách MediaItem cho toàn bộ trackList này theo chế độ Hi-Res Lossless / 320k
    final mediaItems = trackList.map((t) {
      final streamUrl = widget.apiService.getGDriveStreamUrl(
        t.id,
        fileName: t.name,
        audioQualityMode: qualityMode,
      );
      return MediaItem(
        id: streamUrl,
        title: t.name,
        album: currentAlbum,
        artist: t.folderName ?? _selectedSource?.name ?? 'VolPi Music',
        artUri: (t.thumbnailUrl != null && t.thumbnailUrl!.isNotEmpty) ? Uri.tryParse(t.thumbnailUrl!) : null,
        extras: <String, dynamic>{
          'fileId': t.id,
          'fileName': t.name,
          'size': t.size,
          'folderPath': t.folderPath ?? '',
          'qualityMode': qualityMode,
        },
      );
    }).toList();

    VolPiAudioHandler.instance.setPlaylist(mediaItems, initialIndex: targetIndex);
  }

  void _playAll() {
    if (_tracks.isNotEmpty) {
      _playTrack(_tracks[0], _tracks);
    }
  }

  void _playVideo(GDriveItemModel video, {BuildContext? replaceContext}) {
    final streamUrl = widget.apiService.getGDriveStreamUrl(video.id, fileName: video.name);
    final currentIndex = _videos.indexWhere((v) => v.id == video.id);

    final playerRoute = MaterialPageRoute(
      builder: (playerCtx) => VideoPlayerScreen(
        streamUrl: streamUrl,
        title: video.name,
        subtitle: _selectedSource?.name ?? 'Google Drive Video',
        mediaId: 'gdrive_${video.id}',
        mediaCategory: 'gdrive',
        mediaPoster: video.thumbnailUrl ?? '',
        onNext: (currentIndex != -1 && currentIndex < _videos.length - 1)
            ? () => _playVideo(_videos[currentIndex + 1], replaceContext: playerCtx)
            : null,
        onPrevious: (currentIndex > 0)
            ? () => _playVideo(_videos[currentIndex - 1], replaceContext: playerCtx)
            : null,
      ),
    );

    if (replaceContext != null) {
      if (replaceContext.mounted) {
        Navigator.of(replaceContext).pushReplacement(playerRoute);
      }
    } else if (mounted) {
      Navigator.of(context).push(playerRoute);
    }
  }

  void _showSourceSelectionDialog() {
    final bool isVideoMode = _mediaSubTab == 1;

    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: const Color(0xFF141414),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF262626)),
        ),
        title: Row(
          children: [
            Icon(
              isVideoMode ? Icons.video_collection_rounded : Icons.library_music_rounded,
              color: isVideoMode ? const Color(0xFFF59E0B) : const Color(0xFF38BDF8),
              size: 24,
            ),
            const SizedBox(width: 10),
            Text(
              isVideoMode ? 'Chọn Nguồn Video Google Drive' : 'Chọn Nguồn Nhạc Google Drive',
              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(dialogCtx).height * 0.65,
          ),
          child: SizedBox(
            width: 440,
            child: _sources.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Text(
                      'Chưa có nguồn công khai nào.\nVui lòng vào website quản trị https://stremio.laboon.vn/gdrive để tick chọn "Đây là nguồn công khai".',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  )
                : ListView.separated(
                    itemCount: _sources.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (ctx, index) {
                      final source = _sources[index];
                      final isSelected = source.id == _selectedSource?.id;
                      final activeColor = isVideoMode ? const Color(0xFFF59E0B) : const Color(0xFF38BDF8);

                      return TvFocusableCard(
                        onTap: () {
                          Navigator.of(dialogCtx).pop();
                          _selectSource(source);
                        },
                        borderRadius: BorderRadius.circular(10),
                        focusBorderColor: activeColor,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: isSelected ? activeColor.withOpacity(0.2) : const Color(0xFF1F1F1F),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected ? activeColor : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isVideoMode ? Icons.video_collection_rounded : Icons.album_rounded,
                              size: 20,
                              color: isSelected ? activeColor : Colors.white70,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    source.name,
                                    style: TextStyle(
                                      color: isSelected ? Colors.white : Colors.white70,
                                      fontSize: 13,
                                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                    ),
                                  ),
                                  if (source.count > 0)
                                    Text(
                                      '${source.count} tập tin',
                                      style: const TextStyle(color: Colors.white38, fontSize: 10),
                                    ),
                                ],
                              ),
                            ),
                            if (isSelected) Icon(Icons.check_circle_rounded, color: activeColor, size: 18),
                          ],
                        ),
                      ),
                    );
                  },
                ),
          ),
        ),
      ),
    );
  }

  bool handleBackNavigation() {
    if (_breadcrumbs.length > 1) {
      _navigateBack();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF0F0F0F),
      child: Column(
        children: [
          _buildTopBar(),
          _buildBreadcrumbBar(),
          Expanded(child: _buildBody()),
          _buildMiniPlayer(),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    final activeThemeColor = _mediaSubTab == 0 ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B);
    final bool isNarrow = MediaQuery.sizeOf(context).width < 680;

    final segmented = Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      padding: const EdgeInsets.all(2.5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSegmentButton(
            index: 0,
            label: 'Nghe Nhạc',
            icon: Icons.music_note_rounded,
            activeColor: const Color(0xFF0284C7),
          ),
          const SizedBox(width: 3),
          _buildSegmentButton(
            index: 1,
            label: 'Video & Phim',
            icon: Icons.video_library_rounded,
            activeColor: const Color(0xFFD97706),
          ),
        ],
      ),
    );

    final sourceButton = TvFocusableCard(
      onTap: _showSourceSelectionDialog,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: activeThemeColor.withOpacity(0.5), width: 1.2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _mediaSubTab == 0 ? Icons.library_music_rounded : Icons.video_collection_rounded,
              size: 18,
              color: activeThemeColor,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isNarrow ? 110 : 160),
              child: Text(
                _selectedSource?.name ?? 'Chọn Nguồn',
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.arrow_drop_down_rounded, color: Colors.white70, size: 20),
          ],
        ),
      ),
    );

    final searchBox = _isSearchActive
        ? Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: activeThemeColor, width: 1.5),
            ),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: activeThemeColor, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchTextFieldFocusNode,
                    autofocus: true,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: InputDecoration(
                      hintText: _mediaSubTab == 0 ? 'Tìm bài hát hoặc album...' : 'Tìm video hoặc phim...',
                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                    onChanged: (val) {
                      setState(() {
                        _searchQuery = val.trim().toLowerCase();
                      });
                    },
                    onSubmitted: (_) {
                      setState(() => _isSearchActive = false);
                      _searchCardFocusNode.requestFocus();
                    },
                  ),
                ),
                if (_searchQuery.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _searchQuery = '';
                        _searchController.clear();
                      });
                    },
                    child: const Icon(Icons.close_rounded, color: Colors.white54, size: 16),
                  ),
              ],
            ),
          )
        : TvFocusableCard(
            focusNode: _searchCardFocusNode,
            onTap: () {
              setState(() => _isSearchActive = true);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _searchTextFieldFocusNode.requestFocus();
              });
            },
            borderRadius: BorderRadius.circular(8),
            focusBorderColor: activeThemeColor,
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.search_rounded, color: Colors.white54, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _searchQuery.isEmpty
                          ? (_mediaSubTab == 0 ? 'Tìm bài hát hoặc album...' : 'Tìm video hoặc phim...')
                          : _searchController.text,
                      style: TextStyle(
                        color: _searchQuery.isEmpty ? Colors.white38 : Colors.white,
                        fontSize: 12,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_searchQuery.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _searchQuery = '';
                          _searchController.clear();
                        });
                      },
                      child: const Icon(Icons.close_rounded, color: Colors.white54, size: 16),
                    ),
                ],
              ),
            ),
          );

    final bool isHiResMode = _musicQualityMode != 'compat';
    final qualityToggleButton = TvFocusableCard(
      onTap: _toggleMusicQualityMode,
      borderRadius: BorderRadius.circular(10),
      focusBorderColor: isHiResMode ? const Color(0xFFF59E0B) : const Color(0xFF38BDF8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: isHiResMode ? const Color(0xFFF59E0B).withOpacity(0.16) : const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isHiResMode ? const Color(0xFFF59E0B).withOpacity(0.75) : const Color(0xFF38BDF8).withOpacity(0.5),
            width: 1.2,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isHiResMode ? Icons.high_quality_rounded : Icons.speed_rounded,
              size: 16,
              color: isHiResMode ? const Color(0xFFFBBF24) : const Color(0xFF38BDF8),
            ),
            const SizedBox(width: 5),
            Text(
              isHiResMode ? 'HI-RES' : '320K',
              style: TextStyle(
                color: isHiResMode ? const Color(0xFFFDE68A) : const Color(0xFF7DD3FC),
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
              ),
            ),
          ],
        ),
      ),
    );

    final refreshButton = TvFocusableCard(
      onTap: () {
        if (_breadcrumbs.isNotEmpty) {
          _loadFolder(_breadcrumbs.last['id']!, forceRefresh: true);
        } else {
          _loadSources(forceRefresh: true);
        }
      },
      borderRadius: BorderRadius.circular(8),
      focusBorderColor: activeThemeColor,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(Icons.refresh_rounded, color: activeThemeColor, size: 20),
      ),
    );

    return Container(
      padding: EdgeInsets.symmetric(horizontal: isNarrow ? 12 : 16, vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF141414),
        border: Border(bottom: BorderSide(color: Color(0xFF262626))),
      ),
      child: isNarrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      segmented,
                      const SizedBox(width: 8),
                      sourceButton,
                      if (_mediaSubTab == 0) ...[
                        const SizedBox(width: 8),
                        qualityToggleButton,
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: searchBox),
                    const SizedBox(width: 6),
                    refreshButton,
                  ],
                ),
              ],
            )
          : Row(
              children: [
                segmented,
                const SizedBox(width: 12),
                sourceButton,
                if (_mediaSubTab == 0) ...[
                  const SizedBox(width: 8),
                  qualityToggleButton,
                ],
                const SizedBox(width: 10),
                Expanded(child: searchBox),
                const SizedBox(width: 8),
                refreshButton,
              ],
            ),
    );
  }

  Widget _buildSegmentButton({
    required int index,
    required String label,
    required IconData icon,
    required Color activeColor,
  }) {
    final bool isSelected = _mediaSubTab == index;

    return TvFocusableCard(
      onTap: () => _setSubTab(index),
      borderRadius: BorderRadius.circular(8),
      focusBorderColor: activeColor,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: isSelected ? Colors.white : Colors.white60),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : Colors.white70,
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBreadcrumbBar() {
    if (_breadcrumbs.isEmpty) return const SizedBox.shrink();
    final activeThemeColor = _mediaSubTab == 0 ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: const Color(0xFF141414),
      child: Row(
        children: [
          if (_breadcrumbs.length > 1)
            InkWell(
              onTap: _navigateBack,
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.arrow_back_rounded, size: 14, color: activeThemeColor),
                    const SizedBox(width: 4),
                    Text('Lùi lại', style: TextStyle(color: activeThemeColor, fontSize: 11, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),

          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List.generate(_breadcrumbs.length, (idx) {
                  final crumb = _breadcrumbs[idx];
                  final isLast = idx == _breadcrumbs.length - 1;

                  return Row(
                    children: [
                      if (idx > 0)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4),
                          child: Icon(Icons.chevron_right_rounded, size: 16, color: Colors.white38),
                        ),
                      GestureDetector(
                        onTap: isLast
                            ? null
                            : () {
                                setState(() {
                                  _breadcrumbs.removeRange(idx + 1, _breadcrumbs.length);
                                });
                                _loadFolder(crumb['id']!);
                              },
                        child: Text(
                          crumb['name']!,
                          style: TextStyle(
                            color: isLast ? Colors.white : activeThemeColor,
                            fontSize: 11,
                            fontWeight: isLast ? FontWeight.bold : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  );
                }),
              ),
            ),
          ),

          if (_isSyncing) ...[
            const SizedBox(width: 8),
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white54),
            ),
            const SizedBox(width: 4),
            const Text('Đang đồng bộ...', style: TextStyle(color: Colors.white54, fontSize: 10)),
            const SizedBox(width: 8),
          ],

          if (_mediaSubTab == 0 && _tracks.isNotEmpty)
            ElevatedButton.icon(
              onPressed: _playAll,
              icon: const Icon(Icons.play_circle_fill_rounded, size: 16),
              label: const Text('Phát Tất Cả'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(
              strokeWidth: 2.5,
              color: _mediaSubTab == 0 ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B),
            ),
            const SizedBox(height: 12),
            Text(
              _mediaSubTab == 0 ? 'Đang nạp danh sách nhạc...' : 'Đang nạp danh sách video...',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, color: Colors.amber, size: 48),
              const SizedBox(height: 12),
              Text(_errorMessage!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 13)),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () => _loadSources(forceRefresh: true),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Thử Lại'),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
              ),
            ],
          ),
        ),
      );
    }

    final filteredFolders = _folders.where((f) {
      if (_searchQuery.isEmpty) return true;
      return f.name.toLowerCase().contains(_searchQuery);
    }).toList();

    final filteredTracks = _tracks.where((t) {
      if (_searchQuery.isEmpty) return true;
      return t.name.toLowerCase().contains(_searchQuery);
    }).toList();

    final filteredVideos = _videos.where((v) {
      if (_searchQuery.isEmpty) return true;
      return v.name.toLowerCase().contains(_searchQuery);
    }).toList();

    if (_mediaSubTab == 0) {
      // -------------------------------------------------------------
      // SUB-TAB 0: NGHE NHẠC (ALBUM, BÀI HÁT & VIDEO MV)
      // -------------------------------------------------------------
      if (filteredFolders.isEmpty && filteredTracks.isEmpty && filteredVideos.isEmpty) {
        return const Center(
          child: Text('Thư mục này không có tập tin nhạc nào.', style: TextStyle(color: Colors.white54, fontSize: 13)),
        );
      }

      return CustomScrollView(
        slivers: [
          // 1. Folders / Albums Section
          if (filteredFolders.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.folder_special_rounded, color: Color(0xFFF59E0B), size: 18),
                    SizedBox(width: 8),
                    Text('ALBUM & THƯ MỤC NHẠC', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 170,
                  childAspectRatio: 0.88,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, idx) {
                    final folder = filteredFolders[idx];
                    return _buildFolderCard(folder, isFirst: idx == 0);
                  },
                  childCount: filteredFolders.length,
                ),
              ),
            ),
          ],

          // 2. Audio Tracks Section
          if (filteredTracks.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.music_note_rounded, color: Color(0xFF38BDF8), size: 18),
                    SizedBox(width: 8),
                    Text('DANH SÁCH BÀI HÁT', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, idx) {
                    final track = filteredTracks[idx];
                    return _buildTrackListItem(
                      track,
                      idx,
                      filteredTracks,
                      isFirst: filteredFolders.isEmpty && idx == 0,
                    );
                  },
                  childCount: filteredTracks.length,
                ),
              ),
            ),
          ],

          // 3. Video MV Section in Music Folder (if any)
          if (filteredVideos.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 24, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.video_collection_rounded, color: Color(0xFFF59E0B), size: 18),
                    SizedBox(width: 8),
                    Text('VIDEO & MV TRONG THƯ MỤC NÀY', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 220,
                  childAspectRatio: 1.15,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, idx) {
                    final video = filteredVideos[idx];
                    return _buildVideoCard(
                      video,
                      isFirst: filteredFolders.isEmpty && filteredTracks.isEmpty && idx == 0,
                    );
                  },
                  childCount: filteredVideos.length,
                ),
              ),
            ),
          ],

          const SliverToBoxAdapter(child: SizedBox(height: 85)),
        ],
      );
    } else {
      // -------------------------------------------------------------
      // SUB-TAB 1: KHO VIDEO & PHIM (DUYỆT FOLDER PHIM, DANH SÁCH VIDEO)
      // -------------------------------------------------------------
      if (filteredFolders.isEmpty && filteredVideos.isEmpty) {
        return const Center(
          child: Text('Thư mục này không có tập tin video nào.', style: TextStyle(color: Colors.white54, fontSize: 13)),
        );
      }

      return CustomScrollView(
        slivers: [
          // 1. Video Folders Section
          if (filteredFolders.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.folder_special_rounded, color: Color(0xFFF59E0B), size: 18),
                    SizedBox(width: 8),
                    Text('THƯ MỤC PHIM & VIDEO', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 170,
                  childAspectRatio: 0.88,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, idx) {
                    final folder = filteredFolders[idx];
                    return _buildFolderCard(folder, isFirst: idx == 0);
                  },
                  childCount: filteredFolders.length,
                ),
              ),
            ),
          ],

          // 2. Video Grid Section
          if (filteredVideos.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                child: Row(
                  children: [
                    const Icon(Icons.movie_rounded, color: Color(0xFFF59E0B), size: 18),
                    const SizedBox(width: 8),
                    Text(
                      'DANH SÁCH VIDEO & PHIM (${filteredVideos.length})',
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 240,
                  childAspectRatio: 1.15,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, idx) {
                    final video = filteredVideos[idx];
                    return _buildVideoCard(
                      video,
                      isFirst: filteredFolders.isEmpty && idx == 0,
                    );
                  },
                  childCount: filteredVideos.length,
                ),
              ),
            ),
          ],

          const SliverToBoxAdapter(child: SizedBox(height: 85)),
        ],
      );
    }
  }

  Widget _buildFolderCard(GDriveItemModel folder, {bool isFirst = false}) {
    final activeThemeColor = _mediaSubTab == 0 ? const Color(0xFFF59E0B) : const Color(0xFF38BDF8);

    return TvFocusableCard(
      focusNode: isFirst ? _firstCardFocusNode : null,
      onTap: () => _navigateToSubfolder(folder),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B).withOpacity(0.6),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: activeThemeColor.withOpacity(0.35)),
        ),
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: activeThemeColor.withOpacity(0.18),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.folder_rounded, color: activeThemeColor, size: 28),
            ),
            const SizedBox(height: 8),
            Text(
              folder.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(4)),
              child: Text('Thư mục', style: TextStyle(color: activeThemeColor, fontSize: 9, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVideoCard(GDriveItemModel video, {bool isFirst = false}) {
    return TvFocusableCard(
      focusNode: isFirst ? _firstCardFocusNode : null,
      onTap: () => _playVideo(video),
      borderRadius: BorderRadius.circular(12),
      focusBorderColor: const Color(0xFFF59E0B),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B).withOpacity(0.6),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withOpacity(0.08)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Thumbnail / Poster with play overlay
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  video.thumbnailUrl != null && video.thumbnailUrl!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: video.thumbnailUrl!,
                          memCacheWidth: 320,
                          memCacheHeight: 190,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => Container(color: const Color(0xFF0F172A)),
                          errorWidget: (_, __, ___) => Container(
                            color: const Color(0xFF0F172A),
                            child: const Center(
                              child: Icon(Icons.movie_rounded, color: Colors.white30, size: 36),
                            ),
                          ),
                        )
                      : Container(
                          color: const Color(0xFF0F172A),
                          child: const Center(
                            child: Icon(Icons.movie_rounded, color: Colors.white30, size: 36),
                          ),
                        ),
                  Center(
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.6),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white24),
                      ),
                      child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 24),
                    ),
                  ),
                  Positioned(
                    bottom: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        video.formattedSize,
                        style: const TextStyle(color: Colors.white70, fontSize: 9, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Video title
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                video.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _parseAudioExt(String fileName) {
    const validExts = {'FLAC', 'MP3', 'M4A', 'WAV', 'AAC', 'OGG', 'OPUS', 'WMA', 'ALAC', 'AIFF', 'AIF', 'DSF', 'DFF', 'APE', 'WV'};
    final dotIdx = fileName.lastIndexOf('.');
    if (dotIdx > 0 && dotIdx < fileName.length - 1) {
      final candidate = fileName.substring(dotIdx + 1).trim().toUpperCase();
      if (validExts.contains(candidate)) return candidate;
    }
    return 'AUDIO';
  }

  bool _isHiResTrack(GDriveItemModel track, String ext) {
    if (ext == 'DSF' || ext == 'DFF') return true;
    final haystack = '${track.name} ${track.folderPath ?? ''} ${track.folderName ?? ''}'.toLowerCase();
    if (haystack.contains('hi-res') ||
        haystack.contains('hires') ||
        haystack.contains('24bit') ||
        haystack.contains('24-bit') ||
        haystack.contains('96khz') ||
        haystack.contains('192khz') ||
        haystack.contains('mqa') ||
        haystack.contains('dsd')) {
      return true;
    }
    return false;
  }

  Widget _buildTrackListItem(
    GDriveItemModel track,
    int index,
    List<GDriveItemModel> currentList, {
    bool isFirst = false,
  }) {
    final name = track.name;
    final ext = _parseAudioExt(name);
    final isHiRes = _isHiResTrack(track, ext);
    final isLossless = ext == 'FLAC' || ext == 'WAV' || ext == 'ALAC' || ext == 'AIFF' || ext == 'APE' || ext == 'WV' || (ext == 'M4A' && track.size > 15 * 1024 * 1024);
    final streamUrl = widget.apiService.getGDriveStreamUrl(
      track.id,
      fileName: track.name,
      audioQualityMode: _musicQualityMode,
    );
    final handler = VolPiAudioHandler.instance;
    final bool isCurrent = (_currentAudioFileId != null && _currentAudioFileId == track.id) ||
        (_currentAudioMediaId != null && _currentAudioMediaId == streamUrl);
    final bool isPlaying = isCurrent && _isAudioPlaying;
    final bool isBuffering = isCurrent && _isAudioBuffering;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      child: TvFocusableCard(
        focusNode: isFirst ? _firstCardFocusNode : null,
        onTap: () {
          if (isCurrent) {
            if (isPlaying) {
              handler.pause();
            } else {
              handler.play();
            }
          } else {
            _playTrack(track, currentList);
          }
        },
        borderRadius: BorderRadius.circular(10),
        focusBorderColor: const Color(0xFF38BDF8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isCurrent ? const Color(0xFF0284C7).withOpacity(0.22) : const Color(0xFF1E293B).withOpacity(0.4),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isCurrent ? const Color(0xFF38BDF8).withOpacity(0.8) : Colors.white.withOpacity(0.06),
              width: isCurrent ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              // Track Number Badge / Equalizer / Loading Spinner
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: isCurrent ? const Color(0xFF0284C7) : const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Center(
                  child: isBuffering
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      : (isPlaying
                          ? const Icon(Icons.equalizer_rounded, color: Colors.white, size: 18)
                          : Text(
                              '${index + 1}',
                              style: TextStyle(
                                color: isCurrent ? Colors.white : const Color(0xFF38BDF8),
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            )),
                ),
              ),

              const SizedBox(width: 12),

              // Title and Size
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color: isCurrent ? const Color(0xFF38BDF8) : Colors.white,
                        fontSize: 13,
                        fontWeight: isCurrent ? FontWeight.bold : FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(
                          track.formattedSize,
                          style: const TextStyle(color: Colors.white54, fontSize: 10),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: isHiRes
                                ? const Color(0xFFF59E0B).withOpacity(0.2)
                                : (isLossless ? const Color(0xFF0284C7).withOpacity(0.2) : Colors.white10),
                            borderRadius: BorderRadius.circular(3),
                            border: isHiRes
                                ? Border.all(color: const Color(0xFFF59E0B).withOpacity(0.55), width: 0.7)
                                : null,
                          ),
                          child: Text(
                            isHiRes ? 'HI-RES • $ext' : (isLossless && ext == 'M4A' ? 'ALAC' : ext),
                            style: TextStyle(
                              color: isHiRes
                                  ? const Color(0xFFFBBF24)
                                  : (isLossless ? const Color(0xFF38BDF8) : Colors.white60),
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Action Status Icon
              Icon(
                isBuffering
                    ? Icons.hourglass_top_rounded
                    : (isPlaying
                        ? Icons.pause_circle_filled_rounded
                        : (isCurrent ? Icons.play_circle_filled_rounded : Icons.play_circle_outline_rounded)),
                color: const Color(0xFF38BDF8),
                size: 26,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMiniPlayer() {
    final handler = VolPiAudioHandler.instance;

    return StreamBuilder<MediaItem?>(
      stream: handler.mediaItem,
      builder: (context, mediaSnapshot) {
        final item = mediaSnapshot.data;
        if (item == null) return const SizedBox.shrink();

        return StreamBuilder<PlaybackState>(
          stream: handler.playbackState,
          builder: (context, stateSnapshot) {
            final state = stateSnapshot.data;
            final playing = state?.playing ?? false;
            final buffered = state?.bufferedPosition ?? Duration.zero;
            final dur = item.duration ?? Duration.zero;
            final isBuffering = state?.processingState == AudioProcessingState.buffering ||
                state?.processingState == AudioProcessingState.loading;

            return Container(
              decoration: const BoxDecoration(
                color: Color(0xFF141414),
                border: Border(top: BorderSide(color: Color(0xFF0284C7), width: 1.5)),
                boxShadow: [
                  BoxShadow(color: Colors.black54, blurRadius: 12, offset: Offset(0, -2)),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Dual-Layer Thin Buffer & Live Position Bar at Top
                  if (dur.inMilliseconds > 0)
                    RepaintBoundary(
                      child: StreamBuilder<Duration>(
                        stream: handler.player.positionStream,
                        initialData: handler.player.position,
                        builder: (context, posSnap) {
                          final pos = posSnap.data ?? state?.position ?? Duration.zero;
                          return SizedBox(
                            height: 2.5,
                            width: double.infinity,
                            child: Stack(
                              children: [
                                Container(color: const Color(0xFF262626)),
                                FractionallySizedBox(
                                  widthFactor: (buffered.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0),
                                  child: Container(color: const Color(0xFF38BDF8).withOpacity(0.35)),
                                ),
                                FractionallySizedBox(
                                  widthFactor: (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0),
                                  child: Container(color: const Color(0xFF38BDF8)),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),

                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Row(
                      children: [
                        // Focusable Track Info Area (opens full player sheet on TV & Mobile)
                        Expanded(
                          child: TvFocusableCard(
                            onTap: () => MusicPlayerBottomSheet.show(context),
                            borderRadius: BorderRadius.circular(8),
                            focusBorderColor: const Color(0xFF38BDF8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              child: Row(
                                children: [
                                  Container(
                                    width: 42,
                                    height: 42,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF222222),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: item.artUri != null
                                        ? CachedNetworkImage(
                                            imageUrl: item.artUri.toString(),
                                            fit: BoxFit.cover,
                                            memCacheWidth: 100,
                                            memCacheHeight: 100,
                                            fadeInDuration: Duration.zero,
                                            fadeOutDuration: Duration.zero,
                                            errorWidget: (_, __, ___) => const Icon(
                                              Icons.music_note_rounded,
                                              color: Color(0xFF38BDF8),
                                              size: 24,
                                            ),
                                          )
                                        : const Icon(Icons.music_note_rounded, color: Color(0xFF38BDF8), size: 24),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          item.title,
                                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                item.artist ?? item.album ?? 'VolPi Music',
                                                style: const TextStyle(color: Colors.white60, fontSize: 11),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (dur.inMilliseconds > 0 && buffered.inMilliseconds > 0) ...[
                                              const SizedBox(width: 8),
                                              Text(
                                                'Buffer: ${((buffered.inMilliseconds / dur.inMilliseconds) * 100).clamp(0, 100).toInt()}%',
                                                style: TextStyle(
                                                  color: const Color(0xFF38BDF8).withOpacity(0.75),
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        // Mini Controls (TV-focusable & touch-friendly)
                        TvFocusableCard(
                          onTap: () => handler.skipToPrevious(),
                          borderRadius: BorderRadius.circular(20),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.skip_previous_rounded, color: Colors.white70, size: 24),
                          ),
                        ),
                        const SizedBox(width: 2),
                        TvFocusableCard(
                          onTap: () => playing ? handler.pause() : handler.play(),
                          borderRadius: BorderRadius.circular(24),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: isBuffering
                                ? const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                                    ),
                                  )
                                : Icon(
                                    playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                                    color: const Color(0xFF38BDF8),
                                    size: 32,
                                  ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        TvFocusableCard(
                          onTap: () => handler.skipToNext(),
                          borderRadius: BorderRadius.circular(20),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.skip_next_rounded, color: Colors.white70, size: 24),
                          ),
                        ),
                        const SizedBox(width: 2),
                        TvFocusableCard(
                          onTap: () => handler.stopAndClear(),
                          borderRadius: BorderRadius.circular(20),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.close_rounded, color: Colors.white54, size: 20),
                          ),
                        ),

                        // Volume Slider on Desktop / macOS / Web only (Android TV uses hardware remote volume)
                        if (MediaQuery.sizeOf(context).width >= 700 && (kIsWeb || !Platform.isAndroid)) ...[
                          const SizedBox(width: 8),
                          StreamBuilder<double>(
                            stream: handler.volumeStream,
                            initialData: handler.volume,
                            builder: (context, volSnap) {
                              final vol = volSnap.data ?? 1.0;
                              return Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: Icon(
                                      vol == 0
                                          ? Icons.volume_off_rounded
                                          : (vol < 0.5 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
                                      color: Colors.white70,
                                      size: 20,
                                    ),
                                    splashRadius: 18,
                                    onPressed: () => handler.setVolume(vol == 0 ? 1.0 : 0.0),
                                  ),
                                  SizedBox(
                                    width: 85,
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 3,
                                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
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
                                ],
                              );
                            },
                          ),
                        ],
                      ],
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
}
