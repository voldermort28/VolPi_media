import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../api/api_service.dart';
import '../models/favorite_item_model.dart';
import '../models/match_model.dart';
import '../models/movie_model.dart';
import '../models/watch_history_model.dart';
import '../services/favorites_service.dart';
import '../services/gdrive_cache_manager.dart';
import '../services/watch_history_service.dart';
import '../services/sync_service.dart';
import '../widgets/movie_action_dialog.dart';
import '../widgets/passcode_dialog.dart';
import '../widgets/resume_playback_dialog.dart';
import '../widgets/tv_focusable_card.dart';
import '../player/video_player_screen.dart';
import 'gdrive_screen.dart';
import 'telegram_screen.dart';

class SecretMovieScreen extends StatefulWidget {
  final ApiService apiService;
  final VoidCallback onExit;

  const SecretMovieScreen({
    super.key,
    required this.apiService,
    required this.onExit,
  });

  @override
  State<SecretMovieScreen> createState() => _SecretMovieScreenState();
}

class _SecretMovieScreenState extends State<SecretMovieScreen> {
  final ScrollController _scrollController = ScrollController();
  final ScrollController _favoritesScrollController = ScrollController();
  final ScrollController _genreScrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  // Tab 0: VLFilm, Tab 1: Viet69, Tab 2: xNhau, Tab 3: QMH, Tab 4: HeoAV, Tab 5: Phe69, Tab 6: Google Drive, Tab 7: Telegram Phim, Tab 8: Yêu thích
  int _selectedSourceIndex = 0;
  String _selectedGenre = 'Tất cả';
  final Set<int> _loadedSecretTabs = {0};
  int _loadRequestId = 0;

  final GlobalKey<GDriveScreenState> _gdriveKey = GlobalKey<GDriveScreenState>();
  final GlobalKey<TelegramScreenState> _telegramKey = GlobalKey<TelegramScreenState>();

  int get _contentStackIndex {
    if (_selectedSourceIndex < 6) return 0;
    if (_selectedSourceIndex == 6) return 1;
    if (_selectedSourceIndex == 7) return 2;
    return 3;
  }

  final List<String> _vlxxGenres = const [
    'Tất cả',
    'JAV',
    'Phim sex hay',
    'Vietsub',
    'Không che',
    'Học sinh',
    'Vụng trộm',
    'Phim cấp 3',
    'Châu Âu',
    'XVIDEOS',
    'XNXX',
  ];

  final List<String> _viet69Genres = const [
    'Tất cả',
    'Phim sex Việt mới',
    'Video thành viên',
    'Sinh viên',
    'Teen',
    'Check hàng',
    'Camera',
    'BDSM',
    'Máy bay bà già',
    'Thủ dâm',
  ];

  final List<String> _xnhauGenres = const [
    'Tất cả',
    'Việt Nam',
    'Tự quay',
    'Gái Xinh',
    'Gái Teen',
    'Thủ dâm',
    'Học sinh',
    'Vú bự',
    'Loạn luân',
    'Sinh viên',
    'Đít bự',
    'Quay lén',
    'Cặp đôi',
    'Máy bay',
  ];

  final List<String> _qmhGenres = const [
    'Tất cả',
    'Việt Nam',
    'Clip sex',
    'Gái xinh',
    'Học sinh',
    'Không che',
    'Nhật Bản',
    'Vietsub',
    'Vụng trộm',
    'Loạn luân',
    'Châu Âu',
    'Trung Quốc',
    'Hàn Quốc',
    'VLXX',
    'XNXX',
    'XVIDEOS',
  ];

  final List<String> _heoavGenres = const [
    'Tất cả',
    'Hot Tuần',
    'Xem nhiều',
    'Thích nhiều',
    'Điểm cao',
    'Decen - LTX',
    'Không che',
    'Vietsub',
    'Nữ sinh',
    'Gái xinh',
    'Loạn luân',
    'Vú to',
    'Lén lút',
    'Threesome',
    'Bố dượng',
    'Thuốc kích dục',
  ];

  final List<String> _phe69Genres = const [
    'Tất cả',
    'Việt Nam',
    'Phim mới',
    'Sinh viên',
    'Không che',
    'Mình dây',
    'Check hàng',
    'Doggy',
    'Gái dâm',
    'Camera',
    'BDSM',
    'Máy bay',
    'JAV HD',
  ];

  List<String> _getCurrentGenres() {
    if (_selectedSourceIndex == 0) return _vlxxGenres;
    if (_selectedSourceIndex == 1) return _viet69Genres;
    if (_selectedSourceIndex == 2) return _xnhauGenres;
    if (_selectedSourceIndex == 3) return _qmhGenres;
    if (_selectedSourceIndex == 4) return _heoavGenres;
    if (_selectedSourceIndex == 5) return _phe69Genres;
    return const [];
  }

  Color _getActiveGenreColor() {
    if (_selectedSourceIndex == 0) return const Color(0xFFF43F5E);
    if (_selectedSourceIndex == 1) return const Color(0xFFEA580C);
    if (_selectedSourceIndex == 2) return const Color(0xFFEC4899);
    if (_selectedSourceIndex == 3) return const Color(0xFF8B5CF6);
    if (_selectedSourceIndex == 4) return const Color(0xFF10B981);
    if (_selectedSourceIndex == 5) return const Color(0xFFF59E0B);
    return const Color(0xFF38BDF8);
  }

  List<MovieModel> _movies = [];
  List<FavoriteItem> _secretFavorites = [];
  List<WatchHistoryItem> _secretHistory = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int _currentPage = 1;
  bool _isSearching = false;
  String? _searchQuery;
  bool _dirtySecretData = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadSecretData();
    FavoritesService.instance.changeNotifier.addListener(_onSecretDataChanged);
    WatchHistoryService.instance.changeNotifier.addListener(_onSecretDataChanged);
    _loadMovies();
  }

  void _loadSecretData() {
    if (!mounted) return;
    _dirtySecretData = false;
    setState(() {
      _secretFavorites = FavoritesService.instance.getFavorites(category: 'secret');
      _secretHistory = WatchHistoryService.instance.getHistory(category: 'secret');
    });
  }

  void _onSecretDataChanged() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      _dirtySecretData = true;
      return;
    }
    _loadSecretData();
  }

  void _syncDirtySecretDataIfNeeded() {
    if (mounted && _dirtySecretData) {
      _loadSecretData();
    }
  }

  @override
  void dispose() {
    FavoritesService.instance.changeNotifier.removeListener(_onSecretDataChanged);
    WatchHistoryService.instance.changeNotifier.removeListener(_onSecretDataChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _favoritesScrollController.dispose();
    _genreScrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _movies.clear();
    GDriveCacheManager().clear(null, true);
    widget.onExit();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 600) {
      if (!_isLoading && !_isLoadingMore && _hasMore) {
        _loadMoreMovies();
      }
    }
  }

  Future<void> _loadMovies({String? search}) async {
    if (_selectedSourceIndex >= 6) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
      return;
    }

    final int reqId = ++_loadRequestId;
    final int targetSource = _selectedSourceIndex;
    final String targetGenre = _selectedGenre;

    setState(() {
      _isLoading = true;
      _isLoadingMore = false;
      _hasMore = true;
      _currentPage = 1;
      _searchQuery = search;
    });

    List<MovieModel> results = [];
    try {
      if (targetSource == 0) {
        // VLFilm
        results = await widget.apiService.getVlxxCatalog(
          searchQuery: search,
          skip: 0,
          genre: targetGenre,
        );
      } else if (targetSource == 1) {
        // Viet69
        results = await widget.apiService.getViet69Catalog(
          searchQuery: search,
          skip: 0,
          genre: targetGenre,
        );
      } else if (targetSource == 2) {
        // xNhau
        results = await widget.apiService.getXnhauCatalog(
          searchQuery: search,
          skip: 0,
          genre: targetGenre,
        );
      } else if (targetSource == 3) {
        // QMH
        results = await widget.apiService.getQmhCatalog(
          searchQuery: search,
          skip: 0,
          genre: targetGenre,
        );
      } else if (targetSource == 4) {
        // HeoAV
        results = await widget.apiService.getHeoavCatalog(
          searchQuery: search,
          skip: 0,
          genre: targetGenre,
        );
      } else if (targetSource == 5) {
        // Phe69
        results = await widget.apiService.getPhe69Catalog(
          searchQuery: search,
          skip: 0,
          genre: targetGenre,
        );
      }
    } catch (_) {
      results = [];
    } finally {
      if (mounted && reqId == _loadRequestId) {
        setState(() {
          _movies = results;
          _isLoading = false;
          if (results.isEmpty) {
            _hasMore = false;
          }
        });
      }
    }
  }

  Future<void> _loadMoreMovies() async {
    if (_selectedSourceIndex >= 6) return;
    if (_isLoadingMore || !_hasMore) return;

    final int reqId = _loadRequestId;
    final int targetSource = _selectedSourceIndex;
    final String targetGenre = _selectedGenre;
    final String? targetSearch = _searchQuery;

    setState(() {
      _isLoadingMore = true;
    });

    final nextPage = _currentPage + 1;
    // xNhau addon chia 28 phim/trang, các nguồn khác chia 30 phim/trang
    final int pageSize = targetSource == 2 ? 28 : 30;
    final currentSkip = (nextPage - 1) * pageSize;
    List<MovieModel> nextResults = [];

    try {
      if (targetSource == 0) {
        nextResults = await widget.apiService.getVlxxCatalog(
          searchQuery: targetSearch,
          skip: currentSkip,
          genre: targetGenre,
        );
      } else if (targetSource == 1) {
        nextResults = await widget.apiService.getViet69Catalog(
          searchQuery: targetSearch,
          skip: currentSkip,
          genre: targetGenre,
        );
      } else if (targetSource == 2) {
        nextResults = await widget.apiService.getXnhauCatalog(
          searchQuery: targetSearch,
          skip: currentSkip,
          genre: targetGenre,
        );
      } else if (targetSource == 3) {
        nextResults = await widget.apiService.getQmhCatalog(
          searchQuery: targetSearch,
          skip: currentSkip,
          genre: targetGenre,
        );
      } else if (targetSource == 4) {
        nextResults = await widget.apiService.getHeoavCatalog(
          searchQuery: targetSearch,
          skip: currentSkip,
          genre: targetGenre,
        );
      } else if (targetSource == 5) {
        nextResults = await widget.apiService.getPhe69Catalog(
          searchQuery: targetSearch,
          skip: currentSkip,
          genre: targetGenre,
        );
      }
    } catch (_) {
      nextResults = [];
    } finally {
      if (mounted && reqId == _loadRequestId) {
        setState(() {
          _isLoadingMore = false;
          if (nextResults.isEmpty) {
            _hasMore = false;
          } else {
            final existingIds = _movies.map((m) => m.id).toSet();
            final uniqueNew = nextResults.where((m) => !existingIds.contains(m.id)).toList();
            if (uniqueNew.isEmpty) {
              // Hết trang mới (server lặp lại trang cuối) -> ngưng loop
              _hasMore = false;
            } else {
              _currentPage = nextPage;
              _movies.addAll(uniqueNew);
              // Chặn mềm ở 360 phim thay vì xóa đầu danh sách (tránh lệch chỉ mục Next/Prev đang phát)
              if (_movies.length >= 360) {
                _hasMore = false;
              }
            }
          }
        });
      }
    }
  }

  void _switchSource(int index) {
    if (_selectedSourceIndex == index) return;
    setState(() {
      _selectedSourceIndex = index;
      _loadedSecretTabs.add(index);
      _selectedGenre = 'Tất cả';
      _isSearching = false;
      _searchController.clear();
      _searchQuery = null;
    });
    if (index < 6) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      _loadMovies();
    } else if (index == 8) {
      _loadSecretData();
    }
  }

  String? _resolveDirectCloudStreamUrl(String id, String title, String? fallbackUrl) {
    if (fallbackUrl != null && fallbackUrl.isNotEmpty) return fallbackUrl;
    if (id.startsWith('gdrive_')) {
      final fileId = id.substring('gdrive_'.length);
      if (fileId.isNotEmpty) {
        return widget.apiService.getGDriveStreamUrl(fileId, fileName: title);
      }
    } else if (id.startsWith('telegram_')) {
      final rest = id.substring('telegram_'.length);
      final lastUnderscore = rest.lastIndexOf('_');
      if (lastUnderscore > 0 && lastUnderscore < rest.length - 1) {
        final channelId = rest.substring(0, lastUnderscore);
        final msgId = int.tryParse(rest.substring(lastUnderscore + 1));
        if (msgId != null) {
          return widget.apiService.getTelegramStreamUrl(channelId, msgId);
        }
      }
    }
    return null;
  }

  void _playSecretItem({
    required String id,
    required String title,
    required String poster,
    int? positionMs,
    String? streamUrl,
  }) async {
    final bool isDirectCloudId = id.startsWith('telegram_') || id.startsWith('gdrive_');
    final historyId = isDirectCloudId ? id : (id.startsWith('movie:') ? id : 'movie:$id');
    final saved = WatchHistoryService.instance.getProgress(historyId);
    final posMs = positionMs ?? saved?.positionMs;

    Duration? startPosition;
    if (posMs != null && posMs > 15000) {
      final fakeItem = saved ?? WatchHistoryItem(
        id: historyId,
        mediaId: historyId,
        title: title,
        poster: poster,
        positionMs: posMs,
        durationMs: saved?.durationMs ?? 0,
        category: 'secret',
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      );
      final choice = await ResumePlaybackDialog.show(context, fakeItem, hasNextEpisode: false);
      if (choice == null || !mounted) return;
      if (choice == ResumeChoice.resume) {
        startPosition = Duration(milliseconds: posMs);
      } else {
        startPosition = Duration.zero;
        WatchHistoryService.instance.clearProgress(historyId);
      }
    }

    final List<StreamChannel> servers;
    if (isDirectCloudId) {
      final directUrl = _resolveDirectCloudStreamUrl(id, title, streamUrl ?? saved?.streamUrl);
      servers = (directUrl != null && directUrl.isNotEmpty)
          ? [
              StreamChannel(
                name: id.startsWith('telegram_') ? 'Telegram' : 'Google Drive',
                title: id.startsWith('telegram_') ? 'Telegram Cloud Stream' : 'Google Drive Stream',
                url: directUrl,
                headers: const {},
              ),
            ]
          : [];
    } else {
      final String cleanId = id.replaceFirst('movie:', '');
      final bool isPhe69 = cleanId.startsWith('phe69:');
      final bool isHeoav = cleanId.startsWith('heoav:');
      final bool isQmh = cleanId.startsWith('qmh:');
      final bool isXnhau = cleanId.startsWith('xnhau:');
      final bool isViet69 = cleanId.startsWith('viet69:');
      final String rawId = cleanId
          .replaceFirst('phe69:', '')
          .replaceFirst('heoav:', '')
          .replaceFirst('qmh:', '')
          .replaceFirst('xnhau:', '')
          .replaceFirst('viet69:', '')
          .replaceFirst('vlxx:', '');

      servers = isPhe69
          ? widget.apiService.getPhe69Streams(rawId)
          : (isHeoav
              ? widget.apiService.getHeoavStreams(rawId)
              : (isQmh
                  ? widget.apiService.getQmhStreams(rawId)
                  : (isXnhau
                      ? widget.apiService.getXnhauStreams(rawId)
                      : (isViet69
                          ? widget.apiService.getViet69Streams(rawId)
                          : widget.apiService.getVlxxStreams(rawId)))));
    }

    if (servers.isEmpty) {
      if (streamUrl != null && streamUrl.isNotEmpty) {
        servers.add(StreamChannel(name: 'Server 1', title: title, url: streamUrl, headers: const {}));
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Không tìm thấy link phát cho phim này.')),
          );
        }
        return;
      }
    }

    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(
          streamUrl: servers.first.url,
          title: title,
          subtitle: servers.first.title,
          headers: servers.first.headers,
          availableChannels: servers,
          isLive: false,
          initialPosition: startPosition,
          mediaId: historyId,
          mediaCategory: 'secret',
          mediaPoster: poster,
        ),
      ),
    );
    _syncDirtySecretDataIfNeeded();
  }

  void _openSecretItemMenu({
    required String id,
    required String title,
    required String poster,
    int? positionMs,
    String? streamUrl,
  }) async {
    final bool isDirectCloudId = id.startsWith('telegram_') || id.startsWith('gdrive_');
    final historyId = isDirectCloudId ? id : (id.startsWith('movie:') ? id : 'movie:$id');
    final isFav = FavoritesService.instance.isFavorite(historyId);
    final hasHist = WatchHistoryService.instance.getProgress(historyId) != null;

    final action = await MovieActionDialog.show(
      context,
      title: title,
      poster: poster,
      isFavorite: isFav,
      hasHistory: hasHist,
    );

    if (action == null || action == MovieAction.cancel || !mounted) return;

    if (action == MovieAction.toggleFavorite) {
      final nowFav = FavoritesService.instance.toggleFavorite(
        FavoriteItem(
          id: historyId,
          title: title,
          poster: poster,
          category: 'secret',
          createdAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      SyncService.schedulePush(widget.apiService.baseUrl);
      if (mounted) {
        _loadSecretData();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(nowFav ? 'Đã thêm vào danh sách Yêu thích ❤️' : 'Đã xóa khỏi danh sách Yêu thích 💔'),
            duration: const Duration(seconds: 2),
            backgroundColor: const Color(0xFF0284C7),
          ),
        );
      }
    } else if (action == MovieAction.removeHistory) {
      WatchHistoryService.instance.clearProgress(historyId);
      SyncService.schedulePush(widget.apiService.baseUrl);
      if (mounted) {
        _loadSecretData();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã xóa khỏi lịch sử xem 🗑️'),
            duration: const Duration(seconds: 2),
            backgroundColor: const Color(0xFFD97706),
          ),
        );
      }
    } else if (action == MovieAction.play) {
      _playSecretItem(
        id: id,
        title: title,
        poster: poster,
        positionMs: positionMs,
        streamUrl: streamUrl,
      );
    }
  }

  void _selectGenre(String genre) {
    if (_selectedGenre == genre) return;
    setState(() {
      _selectedGenre = genre;
      _isSearching = false;
      _searchController.clear();
      _searchQuery = null;
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _loadMovies();
  }

  void _submitSearch() {
    final query = _searchController.text.trim();
    if (query.isNotEmpty) {
      _loadMovies(search: query);
    }
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _isSearching = false;
    });
    _loadMovies();
  }

  void _playMovieAtIndex(int index, {BuildContext? replaceContext}) async {
    if (index < 0 || index >= _movies.length) return;

    final movie = _movies[index];
    final historyId = 'movie:${movie.id}';
    final saved = WatchHistoryService.instance.getProgress(historyId);

    Duration? startPosition;
    if (saved != null && saved.isInProgress && replaceContext == null) {
      final choice = await ResumePlaybackDialog.show(context, saved, hasNextEpisode: false);
      if (choice == null || !mounted) return;
      if (choice == ResumeChoice.resume) {
        startPosition = Duration(milliseconds: saved.positionMs);
      } else {
        startPosition = Duration.zero;
        WatchHistoryService.instance.clearProgress(historyId);
      }
    }

    final bool hasPrefix = movie.id.contains(':');
    final bool isPhe69 = movie.id.startsWith('phe69:') || (!hasPrefix && _selectedSourceIndex == 5);
    final bool isHeoav = movie.id.startsWith('heoav:') || (!hasPrefix && _selectedSourceIndex == 4);
    final bool isQmh = movie.id.startsWith('qmh:') || (!hasPrefix && _selectedSourceIndex == 3);
    final bool isXnhau = movie.id.startsWith('xnhau:') || (!hasPrefix && _selectedSourceIndex == 2);
    final bool isViet69 = movie.id.startsWith('viet69:') || (!hasPrefix && _selectedSourceIndex == 1);
    final List<StreamChannel> servers = isPhe69
        ? widget.apiService.getPhe69Streams(movie.rawId)
        : (isHeoav
            ? widget.apiService.getHeoavStreams(movie.rawId)
            : (isQmh
                ? widget.apiService.getQmhStreams(movie.rawId)
                : (isXnhau
                    ? widget.apiService.getXnhauStreams(movie.rawId)
                    : (isViet69
                        ? widget.apiService.getViet69Streams(movie.rawId)
                        : widget.apiService.getVlxxStreams(movie.rawId)))));

    final targetContext = (replaceContext != null && replaceContext.mounted) ? replaceContext : context;
    if (servers.isEmpty) {
      if (targetContext.mounted) {
        ScaffoldMessenger.of(targetContext).showSnackBar(
          const SnackBar(content: Text('Không tìm thấy link phát cho phim này.')),
        );
      }
      return;
    }

    final initialServer = servers.first;
    final String movieId = movie.id;

    // Auto-prefetch more movies if nearing the end
    if (index >= _movies.length - 3 && _hasMore && !_isLoadingMore) {
      _loadMoreMovies();
    }

    final playerRoute = MaterialPageRoute(
      builder: (playerCtx) => VideoPlayerScreen(
        streamUrl: initialServer.url,
        title: movie.title,
        subtitle: initialServer.title,
        headers: initialServer.headers,
        availableChannels: servers,
        isLive: false,
        initialPosition: startPosition,
        mediaId: historyId,
        mediaCategory: 'secret',
        mediaPoster: movie.poster,
        onNext: index + 1 < _movies.length
            ? () {
                final curIdx = _movies.indexWhere((m) => m.id == movieId);
                final nextIdx = curIdx >= 0 ? curIdx + 1 : index + 1;
                if (nextIdx < _movies.length) {
                  _playMovieAtIndex(nextIdx, replaceContext: playerCtx);
                }
              }
            : null,
        onPrevious: index > 0
            ? () {
                final curIdx = _movies.indexWhere((m) => m.id == movieId);
                final prevIdx = curIdx >= 0 ? curIdx - 1 : index - 1;
                if (prevIdx >= 0) {
                  _playMovieAtIndex(prevIdx, replaceContext: playerCtx);
                }
              }
            : null,
      ),
    );

    if (replaceContext != null) {
      if (replaceContext.mounted) {
        Navigator.of(replaceContext).pushReplacement(playerRoute);
      }
    } else if (mounted) {
      await Navigator.of(context).push(playerRoute);
      _syncDirtySecretDataIfNeeded();
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeColor = _selectedSourceIndex == 8
        ? const Color(0xFFE11D48)
        : (_selectedSourceIndex == 7
            ? const Color(0xFF0EA5E9)
            : (_selectedSourceIndex == 6
                ? const Color(0xFF0284C7)
                : (_selectedSourceIndex == 5
                    ? const Color(0xFFF59E0B)
                    : (_selectedSourceIndex == 4
                        ? const Color(0xFF10B981)
                        : (_selectedSourceIndex == 3
                            ? const Color(0xFF8B5CF6)
                            : (_selectedSourceIndex == 2
                                ? const Color(0xFFEC4899)
                                : (_selectedSourceIndex == 1 ? const Color(0xFFEA580C) : const Color(0xFFF43F5E))))))));

    final double screenWidth = MediaQuery.sizeOf(context).width;
    final bool isMobile = screenWidth < 680;
    final bool isLowMemAndroid = !kIsWeb && Platform.isAndroid;

    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) return;
        if (VideoPlayerScreen.isRecentExit()) return;
        if (_contentStackIndex == 1 && (_gdriveKey.currentState?.handleBackNavigation() ?? false)) {
          return;
        }
        if (_isSearching) {
          setState(() {
            _isSearching = false;
          });
          if (_searchQuery != null) _clearSearch();
          return;
        }
        Navigator.of(context).pop();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F0F0F),
        body: SafeArea(
          child: Column(
            children: [
              if (isMobile) ...[
                // Action Bar (Row 1 on Mobile)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(
                    children: [
                      TvFocusableCard(
                        autoFocus: false,
                        onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Icon(Icons.arrow_back, color: Colors.white, size: 20),
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (_isSearching && _selectedSourceIndex < 6) ...[
                      Expanded(
                        child: Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: themeColor, width: 1.5),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.search, color: Colors.white54, size: 18),
                              const SizedBox(width: 6),
                              Expanded(
                                child: TextField(
                                  controller: _searchController,
                                  focusNode: _searchFocusNode,
                                  style: const TextStyle(color: Colors.white, fontSize: 13),
                                  decoration: InputDecoration(
                                    hintText: _selectedSourceIndex == 5
                                        ? 'Tìm phim Phe69...'
                                        : (_selectedSourceIndex == 4
                                            ? 'Tìm phim HeoAV...'
                                            : (_selectedSourceIndex == 3
                                                ? 'Tìm phim QMH...'
                                                : (_selectedSourceIndex == 2
                                                    ? 'Tìm clip xNhau...'
                                                    : (_selectedSourceIndex == 1
                                                        ? 'Tìm clip Viet69...'
                                                        : 'Tìm phim VLFilm...')))),
                                    hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                  onChanged: (_) => setState(() {}),
                                  onSubmitted: (_) => _submitSearch(),
                                ),
                              ),
                              if (_searchController.text.isNotEmpty)
                                IconButton(
                                  icon: const Icon(Icons.clear, color: Colors.white54, size: 16),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  onPressed: () {
                                    _searchController.clear();
                                    _clearSearch();
                                  },
                                ),
                              IconButton(
                                icon: const Icon(Icons.close, color: Colors.white70, size: 18),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: () {
                                  setState(() {
                                    _isSearching = false;
                                  });
                                  if (_searchQuery != null) _clearSearch();
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ] else ...[
                      if (_searchQuery != null && _searchQuery!.isNotEmpty && _selectedSourceIndex < 6) ...[
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  'Tìm: "$_searchQuery"',
                                  style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close, color: Colors.white54, size: 16),
                                padding: const EdgeInsets.only(left: 4),
                                constraints: const BoxConstraints(),
                                onPressed: _clearSearch,
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        const Expanded(
                          child: Text(
                            'Kho Phim',
                            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      // Search Toggle Button (Tabs 0, 1, 2, 3, 4, 5)
                      if (_selectedSourceIndex < 6) ...[
                        TvFocusableCard(
                          onTap: () {
                            setState(() {
                              _isSearching = true;
                            });
                            Future.delayed(const Duration(milliseconds: 100), () {
                              if (mounted) _searchFocusNode.requestFocus();
                            });
                          },
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.search, color: Colors.white70, size: 16),
                                SizedBox(width: 4),
                                Text('Tìm kiếm', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      // Change PIN Button
                      TvFocusableCard(
                        onTap: () => PasscodeDialog.showChangePinDialog(context),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: const Icon(Icons.pin_rounded, color: Color(0xFF38BDF8), size: 16),
                        ),
                      ),
                      const SizedBox(width: 6),
                      // Exit & Lock Button
                      TvFocusableCard(
                        onTap: () => Navigator.of(context).pop(),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: Colors.redAccent.withOpacity(0.18),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.redAccent.withOpacity(0.3)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.lock_outline_rounded, color: Colors.redAccent, size: 16),
                              SizedBox(width: 4),
                              Text('Khóa', style: TextStyle(color: Colors.redAccent, fontSize: 12, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // Tab Switcher Row (Row 2 on Mobile - Horizontally scrollable)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  physics: const BouncingScrollPhysics(),
                  child: _buildTabSwitcher(),
                ),
              ),
            ] else ...[
              // Desktop & TV (Row 1 contains Back, Tabs inside Flexible/Scrollable, Spacer, Search, Lock)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: Row(
                  children: [
                    TvFocusableCard(
                      autoFocus: false,
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        color: const Color(0xFF1E293B),
                        child: const Icon(Icons.arrow_back, color: Colors.white, size: 20),
                      ),
                    ),
                    const SizedBox(width: 12),

                    // TAB SWITCHER: Takes all available space up to Search & Lock
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          child: _buildTabSwitcher(),
                        ),
                      ),
                    ),

                    const SizedBox(width: 12),
                    if (_searchQuery != null && _searchQuery!.isNotEmpty && _selectedSourceIndex < 6) ...[
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: Text(
                          'Tìm: "$_searchQuery"',
                          style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],

                    // Search toggle button or search input (Only for adult catalog tabs 0, 1, 2, 3, 4, 5)
                    if (_selectedSourceIndex < 6) ...[
                      if (_isSearching)
                        Expanded(
                          flex: 3,
                          child: Container(
                            height: 38,
                            margin: const EdgeInsets.symmetric(horizontal: 10),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: themeColor, width: 1.5),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.search, color: Colors.white54, size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _searchController,
                                    focusNode: _searchFocusNode,
                                    style: const TextStyle(color: Colors.white, fontSize: 13),
                                    decoration: InputDecoration(
                                      hintText: _selectedSourceIndex == 5
                                          ? 'Tìm phim Phe69 (Việt Nam, Sinh viên, JAV HD...)'
                                          : (_selectedSourceIndex == 4
                                              ? 'Tìm phim HeoAV (mã phim, diễn viên, Vietsub...)'
                                              : (_selectedSourceIndex == 3
                                                  ? 'Tìm phim QMH (Việt Nam, Gái xinh, Học sinh...)'
                                                  : (_selectedSourceIndex == 2
                                                      ? 'Tìm clip xNhau (Việt Nam, Tự quay, Gái xinh...)'
                                                      : (_selectedSourceIndex == 1
                                                          ? 'Nhập từ khóa clip, sinh viên, teen...'
                                                          : 'Nhập từ khóa, mã phim...')))),
                                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                                      border: InputBorder.none,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                    onSubmitted: (_) => _submitSearch(),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close, color: Colors.white54, size: 18),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  onPressed: _clearSearch,
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        TvFocusableCard(
                          onTap: () {
                            setState(() {
                              _isSearching = true;
                            });
                            Future.delayed(const Duration(milliseconds: 100), () {
                              if (mounted) _searchFocusNode.requestFocus();
                            });
                          },
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            color: const Color(0xFF1E293B),
                            child: const Row(
                              children: [
                                Icon(Icons.search, color: Colors.white70, size: 16),
                                SizedBox(width: 6),
                                Text('Tìm kiếm', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(width: 10),
                    ],

                    // Change PIN button
                    TvFocusableCard(
                      onTap: () => PasscodeDialog.showChangePinDialog(context),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        color: const Color(0xFF1E293B),
                        child: const Row(
                          children: [
                            Icon(Icons.pin_rounded, color: Color(0xFF38BDF8), size: 16),
                            SizedBox(width: 6),
                            Text('Đổi PIN', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Exit & Lock button
                    TvFocusableCard(
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        color: Colors.redAccent.withOpacity(0.2),
                        child: const Row(
                          children: [
                            Icon(Icons.lock_outline_rounded, color: Colors.redAccent, size: 16),
                            SizedBox(width: 6),
                            Text('Khóa & Thoát', style: TextStyle(color: Colors.redAccent, fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Category Bar / Dropdown (Visible when VLFilm, Viet69, xNhau, QMH, HeoAV or Phe69 tab is active & not in search mode)
            if (_selectedSourceIndex < 6 && (_searchQuery == null || _searchQuery!.isEmpty))
              Builder(
                builder: (context) {
                  final genres = _getCurrentGenres();
                  final activeColor = _getActiveGenreColor();
                  final bool useDropdown = isMobile || (!kIsWeb && Platform.isIOS);

                  if (useDropdown) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                      child: Row(
                        children: [
                          Container(
                            height: 38,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: activeColor.withOpacity(0.4), width: 1.2),
                              boxShadow: [
                                BoxShadow(
                                  color: activeColor.withOpacity(0.08),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: genres.contains(_selectedGenre) ? _selectedGenre : 'Tất cả',
                                icon: Icon(Icons.arrow_drop_down_rounded, color: activeColor, size: 24),
                                dropdownColor: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(12),
                                isDense: true,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                ),
                                items: genres.map((genre) {
                                  final isSel = genre == _selectedGenre;
                                  return DropdownMenuItem<String>(
                                    value: genre,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          isSel ? Icons.check_circle_rounded : Icons.circle_outlined,
                                          color: isSel ? activeColor : Colors.white30,
                                          size: 16,
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          genre,
                                          style: TextStyle(
                                            color: isSel ? activeColor : Colors.white,
                                            fontWeight: isSel ? FontWeight.bold : FontWeight.w500,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) _selectGenre(val);
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: activeColor.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Đang lọc: $_selectedGenre',
                              style: TextStyle(
                                color: activeColor,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  // Android TV / Large Screen: Keep original horizontal scrollable chips
                  return Container(
                    height: 40,
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListView.separated(
                      controller: _genreScrollController,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: genres.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final genre = genres[idx];
                        final bool isSelected = _selectedGenre == genre;
                        return TvFocusableCard(
                          onTap: () => _selectGenre(genre),
                          borderRadius: BorderRadius.circular(20),
                          focusBorderColor: activeColor,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            decoration: BoxDecoration(
                              color: isSelected ? activeColor : const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isSelected ? activeColor : Colors.white12,
                              ),
                            ),
                            child: Text(
                              genre,
                              style: TextStyle(
                                color: isSelected ? Colors.white : Colors.white70,
                                fontSize: 12,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),

            // Content Stack (0: Adult Catalog, 1: Google Drive, 2: Telegram, 3: Yêu thích)
            Expanded(
              child: IndexedStack(
                index: _contentStackIndex,
                children: [
                  // 0: Adult Movies Catalog (tabs 0: VLFilm, 1: Viet69, 2: xNhau)
                  ExcludeFocus(
                    excluding: _contentStackIndex != 0,
                    child: _isLoading
                        ? Center(child: CircularProgressIndicator(color: themeColor))
                        : _movies.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.search_off, size: 48, color: Colors.white38),
                                    const SizedBox(height: 12),
                                    Text(
                                      _searchQuery != null
                                          ? 'Không tìm thấy phim phù hợp với "$_searchQuery"'
                                          : 'Không tìm thấy nội dung.',
                                      style: const TextStyle(color: Colors.white54, fontSize: 14),
                                    ),
                                    if (_searchQuery != null) ...[
                                      const SizedBox(height: 16),
                                      TvFocusableCard(
                                        onTap: _clearSearch,
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                          color: const Color(0xFF1E293B),
                                          child: const Text('Xem tất cả phim', style: TextStyle(color: Colors.white, fontSize: 13)),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              )
                            : LayoutBuilder(
                                builder: (context, constraints) {
                                  int crossAxisCount = 2;
                                  if (constraints.maxWidth > 1200) {
                                    crossAxisCount = 5;
                                  } else if (constraints.maxWidth > 900) {
                                    crossAxisCount = 4;
                                  } else if (constraints.maxWidth > 600) {
                                    crossAxisCount = 3;
                                  }

                                  return CustomScrollView(
                                    controller: _scrollController,
                                    cacheExtent: 350,
                                    slivers: [
                                      // 1. Phim Yêu Thích Horizontal Row (khi không tìm kiếm)
                                      if ((_searchQuery == null || _searchQuery!.isEmpty) && _secretFavorites.isNotEmpty)
                                        SliverToBoxAdapter(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              _buildSectionTitle(
                                                '❤️ PHIM YÊU THÍCH',
                                                count: '${_secretFavorites.length}',
                                                onSeeAll: () => _switchSource(8),
                                              ),
                                              SizedBox(
                                                height: 180,
                                                child: ListView.separated(
                                                  scrollDirection: Axis.horizontal,
                                                  padding: const EdgeInsets.symmetric(horizontal: 20),
                                                  itemCount: _secretFavorites.length,
                                                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                                                  itemBuilder: (context, idx) {
                                                    return _buildHorizontalFavoriteCard(_secretFavorites[idx], idx, themeColor);
                                                  },
                                                ),
                                              ),
                                              const SizedBox(height: 16),
                                            ],
                                          ),
                                        ),

                                      // 2. Tiếp tục xem / Lịch sử gần đây (khi không tìm kiếm)
                                      if ((_searchQuery == null || _searchQuery!.isEmpty) && _secretHistory.isNotEmpty)
                                        SliverToBoxAdapter(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              _buildSectionTitle(
                                                '🍿 LỊCH SỬ XEM GẦN ĐÂY',
                                                count: '${_secretHistory.length}',
                                              ),
                                              SizedBox(
                                                height: 145,
                                                child: ListView.separated(
                                                  scrollDirection: Axis.horizontal,
                                                  padding: const EdgeInsets.symmetric(horizontal: 20),
                                                  itemCount: _secretHistory.length,
                                                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                                                  itemBuilder: (context, idx) {
                                                    return _buildHorizontalRecentCard(_secretHistory[idx], idx, themeColor);
                                                  },
                                                ),
                                              ),
                                              const SizedBox(height: 16),
                                            ],
                                          ),
                                        ),

                                      // 3. Tiêu đề Catalog Phim
                                      if (_searchQuery == null || _searchQuery!.isEmpty)
                                        SliverToBoxAdapter(
                                          child: _buildSectionTitle(
                                            _selectedSourceIndex == 5
                                                ? '🌟 DANH SÁCH PHE69'
                                                : (_selectedSourceIndex == 4
                                                    ? '💎 DANH SÁCH HEOAV'
                                                    : (_selectedSourceIndex == 3
                                                        ? '💜 DANH SÁCH QMH'
                                                        : (_selectedSourceIndex == 2
                                                            ? '⚡ DANH SÁCH XNHAU'
                                                            : (_selectedSourceIndex == 1
                                                                ? '🔥 DANH SÁCH VIET69'
                                                                : '🎬 DANH SÁCH VLFILM')))),
                                          ),
                                        ),

                                      // 4. Main Catalog Grid (Landscape 16:9 framing for adult video thumbs)
                                      SliverPadding(
                                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                                        sliver: SliverGrid(
                                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: crossAxisCount,
                                            crossAxisSpacing: 12,
                                            mainAxisSpacing: 14,
                                            childAspectRatio: 1.22,
                                          ),
                                          delegate: SliverChildBuilderDelegate(
                                            (context, idx) {
                                              // Auto-prefetch when reaching near end on TV Remote D-pad
                                              if (idx >= _movies.length - crossAxisCount &&
                                                  !_isLoading &&
                                                  !_isLoadingMore &&
                                                  _hasMore) {
                                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                                  if (mounted && !_isLoading && !_isLoadingMore && _hasMore) {
                                                    _loadMoreMovies();
                                                  }
                                                });
                                              }

                                              final movie = _movies[idx];
                                              return _buildMovieCard(movie, idx, themeColor);
                                            },
                                            childCount: _movies.length,
                                            addAutomaticKeepAlives: true,
                                          ),
                                        ),
                                      ),

                                      // Bottom Loading Indicator
                                      if (_isLoadingMore)
                                        SliverToBoxAdapter(
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 24),
                                            child: Center(
                                              child: Row(
                                                mainAxisAlignment: MainAxisAlignment.center,
                                                children: [
                                                  SizedBox(
                                                    width: 20,
                                                    height: 20,
                                                    child: CircularProgressIndicator(
                                                      strokeWidth: 2.5,
                                                      color: themeColor,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 12),
                                                  const Text(
                                                    'Đang tải thêm nội dung...',
                                                    style: TextStyle(
                                                      color: Color(0xFF94A3B8),
                                                      fontSize: 13,
                                                      fontWeight: FontWeight.w600,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),

                                      // End of catalog message
                                      if (!_hasMore && _movies.isNotEmpty)
                                        const SliverToBoxAdapter(
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 28),
                                            child: Center(
                                              child: Text(
                                                '🎉 Đã hiển thị toàn bộ danh sách',
                                                style: TextStyle(color: Colors.white38, fontSize: 13),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                  ),

                  // 1: Google Drive (tab 6 - giải phóng RAM trên Android TV khi không active)
                  ExcludeFocus(
                    excluding: _contentStackIndex != 1,
                    child: (isLowMemAndroid ? _contentStackIndex == 1 : _loadedSecretTabs.contains(6))
                        ? GDriveScreen(
                            key: _gdriveKey,
                            apiService: widget.apiService,
                            isActive: _contentStackIndex == 1,
                            isPrivate: true,
                          )
                        : const SizedBox.shrink(),
                  ),

                  // 2: Telegram Phim (tab 7 - giải phóng RAM trên Android TV khi không active)
                  ExcludeFocus(
                    excluding: _contentStackIndex != 2,
                    child: (isLowMemAndroid ? _contentStackIndex == 2 : _loadedSecretTabs.contains(7))
                        ? TelegramScreen(
                            key: _telegramKey,
                            apiService: widget.apiService,
                            isActive: _contentStackIndex == 2,
                          )
                        : const SizedBox.shrink(),
                  ),

                  // 3: Secret Yêu thích (tab 8)
                  ExcludeFocus(
                    excluding: _contentStackIndex != 3,
                    child: _secretFavorites.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.favorite_border_rounded, size: 56, color: Colors.white24),
                                const SizedBox(height: 14),
                                const Text(
                                  'Chưa có video nào trong danh sách Yêu thích',
                                  style: TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Nhấn giữ phím OK trên remote khi xem video để thêm vào Yêu thích ❤️',
                                  style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 12),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              int crossAxisCount = 2;
                              if (constraints.maxWidth > 1200) {
                                crossAxisCount = 5;
                              } else if (constraints.maxWidth > 900) {
                                crossAxisCount = 4;
                              } else if (constraints.maxWidth > 600) {
                                crossAxisCount = 3;
                              }

                              return CustomScrollView(
                                controller: _favoritesScrollController,
                                cacheExtent: 350,
                                slivers: [
                                  SliverPadding(
                                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                                    sliver: SliverGrid(
                                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: crossAxisCount,
                                        crossAxisSpacing: 12,
                                        mainAxisSpacing: 14,
                                        childAspectRatio: 1.22,
                                      ),
                                      delegate: SliverChildBuilderDelegate(
                                        (context, idx) {
                                          final fav = _secretFavorites[idx];
                                          return _buildSecretFavoriteGridCard(fav, idx, themeColor);
                                        },
                                        childCount: _secretFavorites.length,
                                        addAutomaticKeepAlives: true,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  }

  Widget _buildSectionTitle(String title, {String? count, VoidCallback? onSeeAll}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    count,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (onSeeAll != null)
            TvFocusableCard(
              onTap: onSeeAll,
              borderRadius: BorderRadius.circular(4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Row(
                  children: [
                    Text('Xem tất cả', style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)),
                    SizedBox(width: 4),
                    Icon(Icons.arrow_forward_ios_rounded, color: Colors.white70, size: 10),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHorizontalFavoriteCard(FavoriteItem fav, int index, Color themeColor) {
    return TvFocusableCard(
      onTap: () => _playSecretItem(id: fav.id, title: fav.title, poster: fav.poster),
      onLongPress: () => _openSecretItemMenu(id: fav.id, title: fav.title, poster: fav.poster),
      focusBorderColor: const Color(0xFFE11D48),
      borderRadius: BorderRadius.circular(8),
      scale: 1.05,
      child: Container(
        width: 120,
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white.withOpacity(0.08)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                    child: fav.poster.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: fav.poster,
                            fit: BoxFit.cover,
                            memCacheWidth: 160,
                            memCacheHeight: 220,
                            errorWidget: (_, __, ___) => Container(
                              color: const Color(0xFF334155),
                              child: const Icon(Icons.movie_outlined, color: Colors.white30, size: 28),
                            ),
                          )
                        : Container(color: const Color(0xFF334155)),
                  ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE11D48),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFFE11D48).withOpacity(0.5),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                      child: const Icon(Icons.favorite, color: Colors.white, size: 12),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
              child: Text(
                fav.title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHorizontalRecentCard(WatchHistoryItem item, int index, Color themeColor) {
    return TvFocusableCard(
      onTap: () => _playSecretItem(
        id: item.id,
        title: item.title,
        poster: item.poster,
        positionMs: item.positionMs,
        streamUrl: item.streamUrl,
      ),
      onLongPress: () => _openSecretItemMenu(
        id: item.id,
        title: item.title,
        poster: item.poster,
        positionMs: item.positionMs,
        streamUrl: item.streamUrl,
      ),
      focusBorderColor: const Color(0xFF38BDF8),
      borderRadius: BorderRadius.circular(8),
      scale: 1.05,
      child: Container(
        width: 190,
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white.withOpacity(0.08)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                    child: item.poster.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: item.poster,
                            fit: BoxFit.cover,
                            memCacheWidth: 220,
                            memCacheHeight: 130,
                            errorWidget: (_, __, ___) => Container(
                              color: const Color(0xFF334155),
                              child: const Icon(Icons.movie_outlined, color: Colors.white30, size: 28),
                            ),
                          )
                        : Container(color: const Color(0xFF334155)),
                  ),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.65),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                    ),
                  ),
                  if (item.progressPercent > 0.0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 3.5,
                      child: Container(
                        color: Colors.black45,
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: item.progressPercent,
                          child: Container(color: const Color(0xFFE50914)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.formattedPosition.isNotEmpty && item.formattedDuration.isNotEmpty
                        ? '${item.formattedPosition} / ${item.formattedDuration}'
                        : 'Đã xem gần đây',
                    style: const TextStyle(
                      color: Color(0xFF38BDF8),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSecretFavoriteGridCard(FavoriteItem fav, int index, Color themeColor) {
    final bool isDirectCloudId = fav.id.startsWith('telegram_') || fav.id.startsWith('gdrive_');
    final historyId = isDirectCloudId ? fav.id : (fav.id.startsWith('movie:') ? fav.id : 'movie:${fav.id}');
    final saved = WatchHistoryService.instance.getProgress(historyId);

    return TvFocusableCard(
      onTap: () => _playSecretItem(id: fav.id, title: fav.title, poster: fav.poster),
      onLongPress: () => _openSecretItemMenu(id: fav.id, title: fav.title, poster: fav.poster),
      focusBorderColor: const Color(0xFFE11D48),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                    child: fav.poster.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: fav.poster,
                            fit: BoxFit.cover,
                            memCacheWidth: 320,
                            memCacheHeight: 190,
                            errorWidget: (_, __, ___) => Container(
                              color: const Color(0xFF334155),
                              child: const Icon(Icons.movie_outlined, color: Colors.white30, size: 36),
                            ),
                          )
                        : Container(color: const Color(0xFF334155)),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE11D48),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFFE11D48).withOpacity(0.5),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: const Icon(Icons.favorite, color: Colors.white, size: 14),
                    ),
                  ),
                  if (saved != null)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.75),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.5), width: 0.8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.access_time_rounded, color: Color(0xFF38BDF8), size: 11),
                            if (saved.isInProgress) ...[
                              const SizedBox(width: 4),
                              Text(
                                '${(saved.progressPercent * 100).toInt()}%',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                fav.title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabSwitcher() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSourceTab(
            index: 0,
            label: 'VLFilm',
            icon: Icons.movie_outlined,
            activeColor: const Color(0xFFF43F5E),
          ),
          const SizedBox(width: 3),
          _buildSourceTab(
            index: 1,
            label: 'Viet69',
            icon: Icons.local_fire_department_rounded,
            activeColor: const Color(0xFFEA580C),
          ),
          const SizedBox(width: 3),
          _buildSourceTab(
            index: 2,
            label: 'xNhau',
            icon: Icons.flash_on_rounded,
            activeColor: const Color(0xFFEC4899),
          ),
          const SizedBox(width: 3),
          _buildSourceTab(
            index: 3,
            label: 'QMH',
            icon: Icons.play_circle_filled_rounded,
            activeColor: const Color(0xFF8B5CF6),
          ),
          const SizedBox(width: 3),
          _buildSourceTab(
            index: 4,
            label: 'HeoAV',
            icon: Icons.hd_rounded,
            activeColor: const Color(0xFF10B981),
          ),
          const SizedBox(width: 3),
          _buildSourceTab(
            index: 5,
            label: 'Phe69',
            icon: Icons.whatshot_rounded,
            activeColor: const Color(0xFFF59E0B),
          ),
          const SizedBox(width: 3),
          _buildSourceTab(
            index: 6,
            label: 'GDrive',
            icon: Icons.cloud_circle_rounded,
            activeColor: const Color(0xFF0284C7),
          ),
          const SizedBox(width: 3),
          _buildSourceTab(
            index: 7,
            label: 'Telegram',
            icon: Icons.send_rounded,
            activeColor: const Color(0xFF0EA5E9),
          ),
          const SizedBox(width: 3),
          _buildSourceTab(
            index: 8,
            label: _secretFavorites.isNotEmpty ? 'Yêu thích (${_secretFavorites.length})' : 'Yêu thích',
            icon: Icons.favorite_rounded,
            activeColor: const Color(0xFFE11D48),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceTab({
    required int index,
    required String label,
    required IconData icon,
    required Color activeColor,
  }) {
    final bool isSelected = _selectedSourceIndex == index;

    return TvFocusableCard(
      onTap: () => _switchSource(index),
      borderRadius: BorderRadius.circular(9),
      focusBorderColor: activeColor,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5.5),
        decoration: BoxDecoration(
          color: isSelected ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: isSelected ? Colors.white : Colors.white60, size: 14),
            const SizedBox(width: 4),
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

  void _openMovieMenu(MovieModel movie, int index) async {
    final historyId = 'movie:${movie.id}';
    final isFav = FavoritesService.instance.isFavorite(historyId);
    final hasHist = WatchHistoryService.instance.getProgress(historyId) != null;

    final action = await MovieActionDialog.show(
      context,
      title: movie.title,
      poster: movie.poster,
      isFavorite: isFav,
      hasHistory: hasHist,
    );

    if (action == null || action == MovieAction.cancel || !mounted) return;

    if (action == MovieAction.toggleFavorite) {
      final nowFav = FavoritesService.instance.toggleFavorite(
        FavoriteItem(
          id: historyId,
          title: movie.title,
          poster: movie.poster,
          category: 'secret',
          createdAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      SyncService.schedulePush(widget.apiService.baseUrl);
      if (mounted) {
        _loadSecretData();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(nowFav ? 'Đã thêm vào danh sách Yêu thích ❤️' : 'Đã xóa khỏi danh sách Yêu thích 💔'),
            duration: const Duration(seconds: 2),
            backgroundColor: const Color(0xFF0284C7),
          ),
        );
      }
    } else if (action == MovieAction.removeHistory) {
      WatchHistoryService.instance.clearProgress(historyId);
      SyncService.schedulePush(widget.apiService.baseUrl);
      if (mounted) {
        _loadSecretData();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã xóa khỏi lịch sử xem 🗑️'),
            duration: Duration(seconds: 2),
            backgroundColor: Color(0xFFD97706),
          ),
        );
      }
    } else if (action == MovieAction.play) {
      _playMovieAtIndex(index);
    }
  }

  Widget _buildMovieCard(MovieModel movie, int index, Color themeColor) {
    final historyId = 'movie:${movie.id}';
    final saved = WatchHistoryService.instance.getProgress(historyId);
    final isFav = FavoritesService.instance.isFavorite(historyId);

    return TvFocusableCard(
      onTap: () => _playMovieAtIndex(index),
      onLongPress: () => _openMovieMenu(movie, index),
      focusBorderColor: themeColor,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        color: const Color(0xFF1E293B),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Poster
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CachedNetworkImage(
                    imageUrl: movie.poster,
                    memCacheWidth: 320,
                    memCacheHeight: 190,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => Container(
                      color: const Color(0xFF334155),
                      child: const Icon(Icons.movie_outlined, color: Colors.white30, size: 36),
                    ),
                  ),
                  if (movie.ribbon.isNotEmpty)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: themeColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          movie.ribbon,
                          style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  // Badge icon đồng hồ ở góc trên bên trái avatar nếu phim đã xem
                  if (saved != null)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.75),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.5), width: 0.8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.access_time_rounded, color: Color(0xFF38BDF8), size: 11),
                            if (saved.isInProgress) ...[
                              const SizedBox(width: 4),
                              Text(
                                '${(saved.progressPercent * 100).toInt()}%',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  // Badge icon tim đỏ nếu đã yêu thích
                  if (isFav)
                    Positioned(
                      bottom: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE11D48),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(color: Colors.black.withOpacity(0.5), blurRadius: 4),
                          ],
                        ),
                        child: const Icon(Icons.favorite, color: Colors.white, size: 12),
                      ),
                    ),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.transparent, Colors.black87],
                        begin: Alignment.center,
                        end: Alignment.bottomCenter,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Title
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                movie.title,
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
