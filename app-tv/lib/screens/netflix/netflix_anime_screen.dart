import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../api/api_service.dart';
import '../../models/anime_model.dart';
import '../../models/favorite_item_model.dart';
import '../../models/watch_history_model.dart';
import '../../player/video_player_screen.dart';
import '../../services/favorites_service.dart';
import '../../services/watch_history_service.dart';
import '../../widgets/loading_dialog_helper.dart';
import '../../widgets/movie_action_dialog.dart';
import '../../widgets/netflix/netflix_scrollable_row.dart';
import '../../widgets/resume_playback_dialog.dart';
import '../../widgets/tv_focusable_card.dart';
import '../anime_detail_screen.dart';

class NetflixAnimeScreen extends StatefulWidget {
  final ApiService apiService;
  final ValueChanged<int>? onNavigateTab;
  final bool isActive;
  final bool Function()? isSidebarFocused;

  const NetflixAnimeScreen({
    super.key,
    required this.apiService,
    this.onNavigateTab,
    this.isActive = true,
    this.isSidebarFocused,
  });

  @override
  NetflixAnimeScreenState createState() => NetflixAnimeScreenState();
}

class NetflixAnimeScreenState extends State<NetflixAnimeScreen> {
  Future<void> refresh() => _loadAllData(forceRefresh: true);

  final List<Map<String, String>> _categories = const [
    {
      'id': 'yumei-pokemon',
      'title': '⚡ POKÉMON SERIES',
      'badge': '29 MÙA & HORIZONS',
      'icon': '🔴',
    },
    {
      'id': 'yumei-sentai',
      'title': '⚔️ SUPER SENTAI (SIÊU NHÂN)',
      'badge': '18 SERIES',
      'icon': '⚡',
    },
    {
      'id': 'yumei-power-rangers',
      'title': '⚡ POWER RANGERS',
      'badge': 'BIỆT KÍCH',
      'icon': '🛡️',
    },
    {
      'id': 'yumei-anime',
      'title': '🌸 ANIME TUỔI THƠ & NỔI BẬT',
      'badge': 'HUYỀN THOẠI',
      'icon': '✨',
    },
    {
      'id': 'yumei-movies',
      'title': '🎬 PHIM LẺ & CHIẾU RẠP ANIME',
      'badge': 'THE MOVIES',
      'icon': '🍿',
    },
  ];

  final Map<String, List<AnimeModel>> _catalogData = {};
  List<WatchHistoryItem> _continueWatching = [];
  List<AnimeModel> _favorites = [];
  List<AnimeModel> _featuredList = [];
  final ValueNotifier<int> _bannerIndexNotifier = ValueNotifier<int>(0);
  final ValueNotifier<bool> _bannerInteractingNotifier = ValueNotifier<bool>(false);
  final PageController _bannerPageController = PageController();
  Timer? _bannerTimer;
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _dirtyHistoryOrFavs = false;
  int _loadGen = 0;
  String? _errorMessage;

  final ScrollController _scrollController = ScrollController();
  final FocusNode _billboardPlayFocusNode = FocusNode();
  FocusNode get billboardPlayFocusNode => _billboardPlayFocusNode;

  @override
  void initState() {
    super.initState();
    WatchHistoryService.instance.changeNotifier.addListener(_onHistoryOrFavoritesChanged);
    FavoritesService.instance.changeNotifier.addListener(_onHistoryOrFavoritesChanged);
    _loadAllData();
  }

  @override
  void dispose() {
    _bannerTimer?.cancel();
    _bannerPageController.dispose();
    _bannerIndexNotifier.dispose();
    _bannerInteractingNotifier.dispose();
    _scrollController.dispose();
    WatchHistoryService.instance.changeNotifier.removeListener(_onHistoryOrFavoritesChanged);
    FavoritesService.instance.changeNotifier.removeListener(_onHistoryOrFavoritesChanged);
    _billboardPlayFocusNode.dispose();
    super.dispose();
  }

  bool get _isVisibleNow => widget.isActive && (ModalRoute.of(context)?.isCurrent ?? true);

  void _scrollToTopOnBillboardFocus() {
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _flushDirtyHistoryOrFavs() {
    if (!mounted || !_dirtyHistoryOrFavs) return;
    _dirtyHistoryOrFavs = false;
    _updateHistoryAndFavorites();
  }

  void _onHistoryOrFavoritesChanged() {
    if (!mounted) return;
    // Chặn bão rebuild 5s/lần khi đang mở VideoPlayerScreen đè trên màn hình
    if (!_isVisibleNow) {
      _dirtyHistoryOrFavs = true;
      return;
    }
    _updateHistoryAndFavorites();
  }

  String _cleanAnimeSlug(String rawId) {
    String id = rawId.trim();
    id = id.replaceAll(RegExp(r'^anime:'), '');
    id = id.replaceAll(RegExp(r':ep:\d+.*$'), '');
    id = id.replaceAll(RegExp(r':\d+:\d+$'), '');
    return id;
  }

  int _extractEpisodeNumber(WatchHistoryItem item) {
    if (item.episode > 0) return item.episode;
    final match = RegExp(r':ep:(\d+)').firstMatch(item.id) ?? RegExp(r':\d+:(\d+)$').firstMatch(item.id);
    if (match != null) {
      return int.tryParse(match.group(1)!) ?? 1;
    }
    final subMatch = RegExp(r'[Tt]ập\s*(\d+)').firstMatch(item.subtitle);
    if (subMatch != null) {
      return int.tryParse(subMatch.group(1)!) ?? 1;
    }
    return 1;
  }

  List<WatchHistoryItem> _readContinueWatching() {
    final allHistory = WatchHistoryService.instance.getContinueWatching(excludeCategory: 'secret');
    return allHistory.where((item) {
      final id = item.id.toLowerCase();
      final cat = item.category.toLowerCase();
      return cat == 'anime' || id.startsWith('anime:') || id.startsWith('yumei:');
    }).toList();
  }

  List<AnimeModel> _readAnimeFavorites() {
    final allFavs = FavoritesService.instance.getFavorites(excludeCategory: 'secret');
    return allFavs.map<AnimeModel>((f) {
      final cleanId = _cleanAnimeSlug(f.id);
      return AnimeModel(
        id: cleanId,
        name: f.title,
        poster: f.poster,
        background: f.poster,
        description: '',
      );
    }).toList();
  }

  void _updateHistoryAndFavorites() {
    setState(() {
      _continueWatching = _readContinueWatching();
      _favorites = _readAnimeFavorites();
    });
  }

  Future<void> _loadAllData({bool forceRefresh = false}) async {
    final int gen = ++_loadGen;
    final bool hadData = _hasLoadedOnce;
    if (!hadData) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
        _continueWatching = _readContinueWatching();
        _favorites = _readAnimeFavorites();
      });
    } else if (_errorMessage != null) {
      setState(() {
        _errorMessage = null;
      });
    }

    try {
      final futures = _categories.map((cat) => widget.apiService.getAnimeCatalog(cat['id']!, forceRefresh: forceRefresh));
      final results = await Future.wait(futures);

      if (!mounted || gen != _loadGen) return;

      int totalItems = 0;
      for (int i = 0; i < _categories.length; i++) {
        _catalogData[_categories[i]['id']!] = results[i];
        totalItems += results[i].length;
      }

      if (totalItems == 0 && !hadData) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Không thể tải danh mục Anime & Phim. Vui lòng kiểm tra mạng và thử lại.';
        });
        return;
      }

      // Select Featured Billboard Anime (random pool of 6 items)
      final pool = <AnimeModel>[];
      for (final list in _catalogData.values) {
        for (final anime in list) {
          if (anime.background.isNotEmpty && anime.background != anime.poster) {
            pool.add(anime);
          }
        }
      }
      if (pool.length < 6) {
        for (final list in _catalogData.values) {
          for (final anime in list) {
            if (!pool.any((item) => item.id == anime.id)) {
              pool.add(anime);
            }
          }
        }
      }
      pool.shuffle(Random());
      final featured = pool.take(6).toList();

      _bannerIndexNotifier.value = 0;
      setState(() {
        _featuredList = featured;
        _continueWatching = _readContinueWatching();
        _favorites = _readAnimeFavorites();
        _hasLoadedOnce = true;
        _dirtyHistoryOrFavs = false;
        _isLoading = false;
      });

      _startBannerTimer();

      // Auto-focus billboard play button CHỈ lần đầu tải khi tab active và Sidebar KHÔNG giữ focus
      if (!hadData && widget.isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !widget.isActive || _featuredList.isEmpty) return;
          if (widget.isSidebarFocused?.call() ?? false) return;
          if (_billboardPlayFocusNode.canRequestFocus) {
            _billboardPlayFocusNode.requestFocus();
          }
        });
      }
    } catch (e) {
      if (mounted && gen == _loadGen) {
        setState(() {
          _isLoading = false;
          if (!_hasLoadedOnce) {
            _errorMessage = 'Không thể tải danh mục Anime & Phim: $e';
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant NetflixAnimeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      if (widget.isActive) {
        _startBannerTimer();
        _flushDirtyHistoryOrFavs();
      } else {
        _bannerTimer?.cancel();
      }
    }
  }

  void _startBannerTimer() {
    _bannerTimer?.cancel();
    if (!widget.isActive || _featuredList.length <= 1) return;
    _bannerTimer = Timer.periodic(const Duration(seconds: 7), (timer) {
      if (!mounted || !widget.isActive || _bannerInteractingNotifier.value) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (_bannerPageController.hasClients) {
        final nextIndex = (_bannerIndexNotifier.value + 1) % _featuredList.length;
        _bannerPageController.animateToPage(
          nextIndex,
          duration: const Duration(milliseconds: 550),
          curve: Curves.easeInOutCubic,
        );
      }
    });
  }

  void _openDetail(AnimeModel anime) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AnimeDetailScreen(
          anime: anime,
          apiService: widget.apiService,
        ),
      ),
    );
  }

  void _openDetailWithPlaylist(List<AnimeModel> playlist, int index) {
    if (index < 0 || index >= playlist.length) return;
    final anime = playlist[index];
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AnimeDetailScreen(
          anime: anime,
          apiService: widget.apiService,
          onNextMovie: index + 1 < playlist.length
              ? () => _openDetailWithPlaylist(playlist, index + 1)
              : null,
          onPreviousMovie: index > 0
              ? () => _openDetailWithPlaylist(playlist, index - 1)
              : null,
        ),
      ),
    );
  }

  void _playContinueWatching(WatchHistoryItem item) {
    final idx = _continueWatching.indexWhere((h) => h.id == item.id);
    if (idx != -1) {
      _playContinueWatchingAtIndex(idx);
    }
  }

  void _playContinueWatchingAtIndex(int index, {BuildContext? replaceContext}) async {
    if (index < 0 || index >= _continueWatching.length) return;
    final item = _continueWatching[index];
    final targetContext = replaceContext ?? context;

    final cleanId = _cleanAnimeSlug(item.mediaId.isNotEmpty ? item.mediaId : item.id);
    final epNum = _extractEpisodeNumber(item);
    final isSingleMovie = cleanId.contains('yumei:m:') || cleanId.contains('yumei:movie:');
    final isAnimeSeries = !isSingleMovie &&
        (item.category == 'anime' ||
            item.id.startsWith('anime:') ||
            item.id.startsWith('yumei:') ||
            item.subtitle.toLowerCase().contains('tập') ||
            item.episode > 0) &&
        cleanId.isNotEmpty;

    Duration startPos = Duration(milliseconds: item.positionMs);
    if (replaceContext == null) {
      final choice = await ResumePlaybackDialog.show(
        context,
        item,
        hasNextEpisode: isAnimeSeries,
        nextEpisodeNumber: isAnimeSeries ? epNum + 1 : null,
      );
      if (choice == null || !mounted) return;
      if (choice == ResumeChoice.nextEpisode) {
        if (isAnimeSeries) {
          _loadAndPlayEpisode(
            animeId: cleanId,
            animeTitle: item.title,
            poster: item.poster,
            season: item.season > 0 ? item.season : 1,
            episode: epNum + 1,
            continueIndex: index,
          );
          return;
        }
      }
      startPos = (choice == ResumeChoice.resume) ? Duration(milliseconds: item.positionMs) : Duration.zero;
      if (choice == ResumeChoice.restart) {
        WatchHistoryService.instance.clearProgress(item.id);
      }
    }

    final playerRoute = MaterialPageRoute(
      builder: (playerCtx) => VideoPlayerScreen(
        streamUrl: item.streamUrl,
        title: item.title,
        subtitle: epNum > 0 ? 'Tập $epNum' : '',
        availableChannels: [
          StreamChannel(
            name: 'Server 1',
            title: epNum > 0 ? 'Tập $epNum' : item.title,
            url: item.streamUrl,
            headers: const {},
          ),
        ],
        isLive: false,
        initialPosition: startPos,
        mediaId: item.id,
        mediaCategory: item.category,
        mediaPoster: item.poster,
        episode: epNum,
        season: item.season,
        onNext: isAnimeSeries
            ? () => _loadAndPlayEpisode(
                  animeId: cleanId,
                  animeTitle: item.title,
                  poster: item.poster,
                  season: item.season > 0 ? item.season : 1,
                  episode: epNum + 1,
                  continueIndex: index,
                  replaceContext: playerCtx,
                )
            : null,
        onPrevious: isAnimeSeries && epNum > 1
            ? () => _loadAndPlayEpisode(
                  animeId: cleanId,
                  animeTitle: item.title,
                  poster: item.poster,
                  season: item.season > 0 ? item.season : 1,
                  episode: epNum - 1,
                  continueIndex: index,
                  replaceContext: playerCtx,
                )
            : null,
      ),
    );

    if (replaceContext != null) {
      if (replaceContext.mounted) {
        Navigator.of(replaceContext).pushReplacement(playerRoute);
      }
    } else if (mounted) {
      Navigator.of(context).push(playerRoute).then((_) => _flushDirtyHistoryOrFavs());
    }
  }

  void _loadAndPlayEpisode({
    required String animeId,
    required String animeTitle,
    required String poster,
    required int season,
    required int episode,
    required int continueIndex,
    BuildContext? replaceContext,
  }) async {
    final targetContext = replaceContext ?? context;
    if (!targetContext.mounted) return;

    final streams = await LoadingDialogHelper.runWithLoading(
      targetContext,
      () => widget.apiService.getAnimeEpisodeStreams(animeId, season, episode),
    );

    if (!mounted || !targetContext.mounted || streams == null) return;

    if (streams.isEmpty) {
      ScaffoldMessenger.of(targetContext).showSnackBar(
        SnackBar(
          content: Text('Không tìm thấy tập $episode hoặc đã hết các tập của $animeTitle!'),
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    final playStream = streams.first;
    final historyId = 'anime:$animeId:ep:$episode';

    final playerRoute = MaterialPageRoute(
      builder: (playerCtx) => VideoPlayerScreen(
        streamUrl: playStream.url,
        title: animeTitle,
        subtitle: 'Tập $episode',
        headers: playStream.headers,
        availableChannels: streams,
        mediaId: historyId,
        mediaCategory: 'anime',
        mediaPoster: poster,
        episode: episode,
        season: season,
        isLive: false,
        onNext: () {
          _loadAndPlayEpisode(
            animeId: animeId,
            animeTitle: animeTitle,
            poster: poster,
            season: season,
            episode: episode + 1,
            continueIndex: continueIndex,
            replaceContext: playerCtx,
          );
        },
        onPrevious: episode > 1
            ? () {
                _loadAndPlayEpisode(
                  animeId: animeId,
                  animeTitle: animeTitle,
                  poster: poster,
                  season: season,
                  episode: episode - 1,
                  continueIndex: continueIndex,
                  replaceContext: playerCtx,
                );
              }
            : null,
      ),
    );

    if (replaceContext != null) {
      if (replaceContext.mounted) {
        Navigator.of(replaceContext).pushReplacement(playerRoute);
      }
    } else if (mounted) {
      Navigator.of(context).push(playerRoute).then((_) => _flushDirtyHistoryOrFavs());
    }
  }

  void _openContinueWatchingMenu(WatchHistoryItem item) async {
    final favId = 'anime:${_cleanAnimeSlug(item.id)}';
    final isFav = FavoritesService.instance.isFavorite(favId) ||
        FavoritesService.instance.isFavorite(item.id);

    final action = await MovieActionDialog.show(
      context,
      title: item.title,
      poster: item.poster,
      isFavorite: isFav,
      hasHistory: true,
    );

    if (action == null || action == MovieAction.cancel || !mounted) return;

    if (action == MovieAction.toggleFavorite) {
      final nowFav = FavoritesService.instance.toggleFavorite(
        FavoriteItem(
          id: favId,
          title: item.title,
          poster: item.poster,
          category: 'anime',
          createdAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(nowFav ? 'Đã thêm vào Yêu thích' : 'Đã xóa khỏi Yêu thích'),
            backgroundColor: nowFav ? const Color(0xFFE50914) : Colors.grey[800],
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } else if (action == MovieAction.removeHistory) {
      WatchHistoryService.instance.clearProgress(item.id);
    } else if (action == MovieAction.play) {
      final idx = _continueWatching.indexWhere((h) => h.id == item.id);
      if (idx != -1) {
        _playContinueWatchingAtIndex(idx);
      }
    }
  }

  void _openAnimeCardMenu(AnimeModel anime) async {
    final favId = 'anime:${anime.id}';
    final isFav = FavoritesService.instance.isFavorite(favId);

    final action = await MovieActionDialog.show(
      context,
      title: anime.name,
      poster: anime.poster,
      isFavorite: isFav,
      hasHistory: false,
    );

    if (action == null || action == MovieAction.cancel || !mounted) return;

    if (action == MovieAction.play) {
      _openDetail(anime);
      return;
    }

    if (action == MovieAction.toggleFavorite) {
      final nowFav = FavoritesService.instance.toggleFavorite(
        FavoriteItem(
          id: favId,
          title: anime.name,
          poster: anime.poster,
          category: 'anime',
          createdAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(nowFav ? 'Đã thêm vào Yêu thích' : 'Đã xóa khỏi Yêu thích'),
            backgroundColor: nowFav ? const Color(0xFFE50914) : Colors.grey[800],
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return _buildSkeletonLoading();
    }

    if (_errorMessage != null && _catalogData.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, color: Color(0xFFE50914), size: 48),
              const SizedBox(height: 16),
              Text(
                _errorMessage!,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              TvFocusableCard(
                autoFocus: true,
                onTap: _loadAllData,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  color: const Color(0xFFE50914),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.refresh_rounded, color: Colors.white, size: 18),
                      SizedBox(width: 8),
                      Text('Thử Lại', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final List<Widget> sections = [];
    if (_featuredList.isNotEmpty) {
      sections.add(_buildBillboardSlider());
    }
    sections.add(const SizedBox(height: 16));

    if (_continueWatching.isNotEmpty) {
      sections.add(_buildSectionHeader('▶ TIẾP TỤC XEM ANIME & PHIM', badge: 'LỊCH SỬ'));
      sections.add(_buildContinueWatchingRow());
      sections.add(const SizedBox(height: 24));
    }

    if (_favorites.isNotEmpty) {
      sections.add(_buildSectionHeader('❤️ DANH SÁCH YÊU THÍCH CỦA BẠN', badge: 'YÊU THÍCH'));
      sections.add(_buildAnimePosterRow(_favorites));
      sections.add(const SizedBox(height: 24));
    }

    for (final cat in _categories) {
      final list = _catalogData[cat['id']!] ?? const [];
      if (list.isNotEmpty) {
        sections.add(_buildSectionHeader(cat['title']!, badge: cat['badge']));
        sections.add(_buildAnimePosterRow(list));
        sections.add(const SizedBox(height: 24));
      }
    }
    sections.add(const SizedBox(height: 32));

    // Virtualize toàn bộ các hàng Anime theo chiều dọc bằng ListView.builder để tiết kiệm RAM trên Android TV yếu
    return Container(
      color: const Color(0xFF0F0F0F),
      child: RefreshIndicator(
        onRefresh: () => _loadAllData(forceRefresh: true),
        color: const Color(0xFFE50914),
        child: ListView.builder(
          controller: _scrollController,
          cacheExtent: 250,
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: sections.length,
          itemBuilder: (_, idx) => sections[idx],
        ),
      ),
    );
  }

  // =========================================================================
  // HERO BILLBOARD BANNER (Scoped ValueListenableBuilder: đổi slide 7s KHÔNG rebuild 5 hàng phim bên dưới)
  // =========================================================================
  Widget _buildBillboardSlider() {
    if (_featuredList.isEmpty) return const SizedBox.shrink();

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (hasFocus) {
        _bannerInteractingNotifier.value = hasFocus;
      },
      child: MouseRegion(
        onEnter: (_) => _bannerInteractingNotifier.value = true,
        onExit: (_) => _bannerInteractingNotifier.value = false,
        child: SizedBox(
          height: 330,
          width: double.infinity,
          child: Stack(
            children: [
              // 1. Sliding backdrop images only (zero FocusNodes inside PageView -> never dual-attaches)
              ExcludeFocus(
                excluding: true,
                child: PageView.builder(
                  controller: _bannerPageController,
                  itemCount: _featuredList.length,
                  onPageChanged: (index) {
                    _bannerIndexNotifier.value = index;
                  },
                  itemBuilder: (context, index) {
                    final anime = _featuredList[index];
                    final bgUrl = anime.background.isNotEmpty ? anime.background : anime.poster;
                    return Container(
                      height: 330,
                      width: double.infinity,
                      color: const Color(0xFF0F0F0F),
                      child: bgUrl.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: bgUrl,
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              memCacheWidth: 640,
                              memCacheHeight: 360,
                              fadeInDuration: Duration.zero,
                              fadeOutDuration: Duration.zero,
                              errorWidget: (_, __, ___) => const SizedBox(),
                            )
                          : const SizedBox(),
                    );
                  },
                ),
              ),

              // 2. Lightweight static vignette overlays (2 layers instead of 3, shared across slides)
              IgnorePointer(
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Color(0xFF0F0F0F),
                        Color(0xE00F0F0F),
                        Color(0x880F0F0F),
                        Colors.transparent,
                      ],
                      stops: [0.0, 0.42, 0.72, 1.0],
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                    ),
                  ),
                ),
              ),
              IgnorePointer(
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF0F0F0F), Colors.transparent],
                      stops: [0.0, 0.72],
                      begin: Alignment.bottomCenter,
                      end: Alignment.center,
                    ),
                  ),
                ),
              ),

              // 3. Static-focus Billboard Metadata & Action Bar (single FocusNode never migrates across slides)
              ValueListenableBuilder<int>(
                valueListenable: _bannerIndexNotifier,
                builder: (context, bannerIdx, _) {
                  final safeIdx = bannerIdx.clamp(0, _featuredList.length - 1);
                  final anime = _featuredList[safeIdx];
                  final favId = 'anime:${anime.id}';

                  return Padding(
                    padding: const EdgeInsets.fromLTRB(32, 28, 32, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE50914),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'ANIME YUMEI',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              'FULL HD • THUYẾT MINH & LỒNG TIẾNG',
                              style: TextStyle(
                                color: Color(0xFF38BDF8),
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          anime.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.5,
                            height: 1.15,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 8),
                        if (anime.description.isNotEmpty) ...[
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 620),
                            child: Text(
                              anime.description,
                              style: const TextStyle(
                                color: Color(0xFFCBD5E1),
                                fontSize: 12,
                                height: 1.4,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(height: 16),
                        ] else
                          const SizedBox(height: 12),
                        Focus(
                          canRequestFocus: false,
                          skipTraversal: true,
                          onKeyEvent: (node, event) {
                            if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowUp) {
                              _scrollToTopOnBillboardFocus();
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          child: Row(
                            children: [
                              TvFocusableCard(
                                focusNode: _billboardPlayFocusNode,
                                verticalScrollAlignment: 0.0,
                                onFocusChange: (hasFocus) {
                                  if (hasFocus) _scrollToTopOnBillboardFocus();
                                },
                                onTap: () => _openDetail(anime),
                                borderRadius: BorderRadius.circular(6),
                                scale: 1.06,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE50914),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20),
                                      SizedBox(width: 6),
                                      Text(
                                        'Xem Ngay',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              TvFocusableCard(
                                verticalScrollAlignment: 0.0,
                                onFocusChange: (hasFocus) {
                                  if (hasFocus) _scrollToTopOnBillboardFocus();
                                },
                                onTap: () => _openDetail(anime),
                                borderRadius: BorderRadius.circular(6),
                                scale: 1.06,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.18),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: Colors.white24),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.info_outline_rounded, color: Colors.white, size: 18),
                                      SizedBox(width: 6),
                                      Text(
                                        'Chi Tiết',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              ValueListenableBuilder<int>(
                                valueListenable: FavoritesService.instance.changeNotifier,
                                builder: (_, __, ___) {
                                  final isFav = FavoritesService.instance.isFavorite(favId);
                                  return TvFocusableCard(
                                    verticalScrollAlignment: 0.0,
                                    onFocusChange: (hasFocus) {
                                      if (hasFocus) _scrollToTopOnBillboardFocus();
                                    },
                                    onTap: () {
                                      final nowFav = FavoritesService.instance.toggleFavorite(
                                        FavoriteItem(
                                          id: favId,
                                          title: anime.name,
                                          poster: anime.poster,
                                          category: 'anime',
                                          createdAt: DateTime.now().toUtc().toIso8601String(),
                                        ),
                                      );
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(nowFav ? 'Đã thêm vào Yêu thích' : 'Đã xóa khỏi Yêu thích'),
                                          backgroundColor: nowFav ? const Color(0xFFE50914) : Colors.grey[800],
                                          duration: const Duration(seconds: 2),
                                        ),
                                      );
                                    },
                                    borderRadius: BorderRadius.circular(6),
                                    scale: 1.06,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withOpacity(0.12),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: Colors.white24),
                                      ),
                                      child: Icon(
                                        isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                        color: isFav ? const Color(0xFFE50914) : Colors.white,
                                        size: 18,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),

              // 4. Hover Arrows (Mouse-only — excluded from TV D-pad focus)
              if (_featuredList.length > 1)
                ValueListenableBuilder<bool>(
                  valueListenable: _bannerInteractingNotifier,
                  builder: (_, interacting, __) {
                    if (!interacting) return const SizedBox.shrink();
                    return Stack(
                      children: [
                        Positioned(
                          left: 16,
                          top: 0,
                          bottom: 0,
                          child: ExcludeFocus(
                            excluding: true,
                            child: Center(
                              child: IconButton(
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.black.withOpacity(0.55),
                                  foregroundColor: Colors.white,
                                  shape: const CircleBorder(),
                                  padding: const EdgeInsets.all(12),
                                ),
                                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                                onPressed: () {
                                  final prevIndex = (_bannerIndexNotifier.value - 1 + _featuredList.length) % _featuredList.length;
                                  _bannerPageController.animateToPage(
                                    prevIndex,
                                    duration: const Duration(milliseconds: 350),
                                    curve: Curves.easeOutCubic,
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 16,
                          top: 0,
                          bottom: 0,
                          child: ExcludeFocus(
                            excluding: true,
                            child: Center(
                              child: IconButton(
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.black.withOpacity(0.55),
                                  foregroundColor: Colors.white,
                                  shape: const CircleBorder(),
                                  padding: const EdgeInsets.all(12),
                                ),
                                icon: const Icon(Icons.arrow_forward_ios_rounded, size: 20),
                                onPressed: () {
                                  final nextIndex = (_bannerIndexNotifier.value + 1) % _featuredList.length;
                                  _bannerPageController.animateToPage(
                                    nextIndex,
                                    duration: const Duration(milliseconds: 350),
                                    curve: Curves.easeOutCubic,
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),

              // 5. Slide Indicator Dots (Scoped rebuild)
              if (_featuredList.length > 1)
                Positioned(
                  bottom: 16,
                  right: 32,
                  child: ValueListenableBuilder<int>(
                    valueListenable: _bannerIndexNotifier,
                    builder: (_, currentIdx, __) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(_featuredList.length, (i) {
                        final isActive = i == currentIdx;
                        return GestureDetector(
                          onTap: () {
                            _bannerPageController.animateToPage(
                              i,
                              duration: const Duration(milliseconds: 350),
                              curve: Curves.easeInOut,
                            );
                          },
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            width: isActive ? 22 : 8,
                            height: 6,
                            decoration: BoxDecoration(
                              color: isActive ? const Color(0xFFE50914) : Colors.white.withOpacity(0.35),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // SECTION HEADER
  // =========================================================================
  Widget _buildSectionHeader(String title, {String? badge}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 12, 28, 8),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
            ),
          ),
          if (badge != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.08),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: Colors.white12),
              ),
              child: Text(
                badge,
                style: const TextStyle(
                  color: Color(0xFF94A3B8),
                  fontSize: 9.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // =========================================================================
  // CONTINUE WATCHING HORIZONTAL ROW (16:9 Thumbnail + Progress Bar)
  // =========================================================================
  Widget _buildContinueWatchingRow() {
    return NetflixScrollableRow(
      height: 165,
      itemCount: _continueWatching.length,
      itemSpacing: 14,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      itemBuilder: (context, idx) {
        final item = _continueWatching[idx];
        return TvFocusableCard(
          onTap: () => _playContinueWatchingAtIndex(idx),
          onLongPress: () => _openContinueWatchingMenu(item),
          borderRadius: BorderRadius.circular(8),
          scale: 1.05,
          focusBorderColor: Colors.white,
          child: Container(
            width: 220,
            decoration: BoxDecoration(
              color: const Color(0xFF161616),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 16:9 Thumbnail
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                        child: CachedNetworkImage(
                          imageUrl: item.poster,
                          fit: BoxFit.cover,
                          memCacheWidth: 220,
                          memCacheHeight: 124,
                          fadeInDuration: Duration.zero,
                          fadeOutDuration: Duration.zero,
                          placeholder: (_, __) => Container(color: const Color(0xFF202020)),
                          errorWidget: (_, __, ___) => Container(
                            color: const Color(0xFF202020),
                            child: const Icon(Icons.movie_rounded, color: Colors.white24, size: 28),
                          ),
                        ),
                      ),

                      // Vignette
                      Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Colors.transparent, Color(0x99000000)],
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                          ),
                        ),
                      ),

                      // Episode Badge
                      if (item.episode > 0)
                        Positioned(
                          top: 6,
                          left: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE50914),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'TẬP ${item.episode}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),

                      // Center Play Icon
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.65),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                        ),
                      ),

                      // Red Progress Bar
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 3.5,
                        child: Container(
                          color: const Color(0xFF333333),
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: item.progressPercent.clamp(0.0, 1.0),
                            child: Container(color: const Color(0xFFE50914)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Title & Duration
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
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
                        '${item.formattedPosition} / ${item.formattedDuration}',
                        style: const TextStyle(
                          color: Color(0xFFE50914),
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
      },
    );
  }

  // =========================================================================
  // ANIME POSTER ROW (2:3 Vertical Movie Poster Style)
  // =========================================================================
  Widget _buildAnimePosterRow(List<AnimeModel> items) {
    return NetflixScrollableRow(
      height: 235,
      itemCount: items.length,
      itemSpacing: 12,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      itemBuilder: (context, idx) {
        final anime = items[idx];
        return TvFocusableCard(
          onTap: () => _openDetailWithPlaylist(items, idx),
          onLongPress: () => _openAnimeCardMenu(anime),
          borderRadius: BorderRadius.circular(8),
          scale: 1.06,
          focusBorderColor: Colors.white,
          child: SizedBox(
            width: 130,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Vertical Poster 2:3
                Container(
                  height: 185,
                  width: 130,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1A1A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white.withOpacity(0.06)),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(7),
                        child: CachedNetworkImage(
                          imageUrl: anime.poster,
                          fit: BoxFit.cover,
                          memCacheWidth: 180,
                          memCacheHeight: 260,
                          fadeInDuration: Duration.zero,
                          fadeOutDuration: Duration.zero,
                          placeholder: (_, __) => Container(
                            color: const Color(0xFF1E1E1E),
                            child: const Center(
                              child: Icon(Icons.auto_awesome, color: Colors.white10, size: 24),
                            ),
                          ),
                          errorWidget: (_, __, ___) => Container(
                            color: const Color(0xFF1E1E1E),
                            child: const Center(
                              child: Icon(Icons.broken_image_rounded, color: Colors.white24, size: 24),
                            ),
                          ),
                        ),
                      ),

                      // Bottom subtle shadow inside poster
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 50,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(7)),
                            gradient: LinearGradient(
                              colors: [Colors.transparent, Colors.black.withOpacity(0.65)],
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 6),

                // Title below poster
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    anime.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                      height: 1.25,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // =========================================================================
  // SKELETON LOADING
  // =========================================================================
  Widget _buildSkeletonLoading() {
    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Billboard skeleton
            Container(
              height: 320,
              width: double.infinity,
              color: const Color(0xFF181818),
              child: const Center(
                child: CircularProgressIndicator(color: Color(0xFFE50914)),
              ),
            ),
            const SizedBox(height: 24),

            // Rows skeleton
            for (int i = 0; i < 3; i++) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
                child: Container(
                  width: 180,
                  height: 16,
                  decoration: BoxDecoration(
                    color: const Color(0xFF202020),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              SizedBox(
                height: 235,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: 6,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (_, __) => Container(
                    width: 130,
                    height: 185,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1C1C1C),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ],
        ),
      ),
    );
  }
}
