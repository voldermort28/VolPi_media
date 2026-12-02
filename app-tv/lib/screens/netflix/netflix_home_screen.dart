import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../api/api_service.dart';
import '../../models/anime_model.dart';
import '../../models/favorite_item_model.dart';
import '../../models/match_model.dart';
import '../../models/watch_history_model.dart';
import '../../player/video_player_screen.dart';
import '../../services/favorites_service.dart';
import '../../services/watch_history_service.dart';
import '../../widgets/loading_dialog_helper.dart';
import '../../widgets/resume_playback_dialog.dart';
import '../../widgets/movie_action_dialog.dart';
import '../../widgets/tv_focusable_card.dart';
import '../../widgets/netflix/netflix_scrollable_row.dart';
import '../anime_detail_screen.dart';

class NetflixHomeScreen extends StatefulWidget {
  final ApiService apiService;
  final bool isActive;
  final bool Function()? isSidebarFocused;
  final ValueChanged<int>? onNavigateTab;

  const NetflixHomeScreen({
    super.key,
    required this.apiService,
    this.isActive = true,
    this.isSidebarFocused,
    this.onNavigateTab,
  });

  @override
  NetflixHomeScreenState createState() => NetflixHomeScreenState();
}

class _HomeCategoryBucket {
  final List<MatchModel> matches;
  final bool isFallbackSchedule;

  const _HomeCategoryBucket({
    this.matches = const [],
    this.isFallbackSchedule = false,
  });
}

class NetflixHomeScreenState extends State<NetflixHomeScreen> {
  static final RegExp _nonAlnumRe = RegExp(r'[^a-z0-9]');

  Future<void> refresh() => _loadData(forceRefresh: true);

  List<MatchModel> _liveMatches = [];
  List<MatchModel> _majorMatches = [];
  _HomeCategoryBucket _muBucket = const _HomeCategoryBucket();
  _HomeCategoryBucket _vietnamBucket = const _HomeCategoryBucket();
  _HomeCategoryBucket _eplBucket = const _HomeCategoryBucket();
  _HomeCategoryBucket _c1Bucket = const _HomeCategoryBucket();
  _HomeCategoryBucket _laLigaBucket = const _HomeCategoryBucket();
  _HomeCategoryBucket _serieABucket = const _HomeCategoryBucket();
  _HomeCategoryBucket _bundesligaBucket = const _HomeCategoryBucket();
  List<MatchModel> _otherTodayMatches = [];
  List<MatchModel> _recentFinishedMatches = [];
  List<WatchHistoryItem> _continueWatching = [];
  List<FavoriteItem> _favorites = [];
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _dirtyHistoryOrFavs = false;
  int _loadGen = 0;
  String? _errorMessage;
  Timer? _liveMinuteTimer;

  final ScrollController _scrollController = ScrollController();
  final FocusNode _firstCardFocusNode = FocusNode();

  FocusNode get firstCardFocusNode => _firstCardFocusNode;
  FocusNode get billboardPlayFocusNode => _firstCardFocusNode;

  @override
  void initState() {
    super.initState();
    WatchHistoryService.instance.changeNotifier.addListener(_onHistoryChanged);
    FavoritesService.instance.changeNotifier.addListener(_onFavoritesChanged);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant NetflixHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      if (widget.isActive) {
        _syncLiveMinuteTimer();
        _flushDirtyLocalState();
      } else {
        _liveMinuteTimer?.cancel();
      }
    }
  }

  @override
  void dispose() {
    _liveMinuteTimer?.cancel();
    WatchHistoryService.instance.changeNotifier.removeListener(_onHistoryChanged);
    FavoritesService.instance.changeNotifier.removeListener(_onFavoritesChanged);
    _scrollController.dispose();
    _firstCardFocusNode.dispose();
    super.dispose();
  }

  bool get _isVisibleNow => widget.isActive && (ModalRoute.of(context)?.isCurrent ?? true);

  void _syncLiveMinuteTimer() {
    _liveMinuteTimer?.cancel();
    if (!widget.isActive || _liveMatches.isEmpty) return;
    _liveMinuteTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted && _isVisibleNow && _liveMatches.isNotEmpty) {
        setState(() {});
      }
    });
  }

  void _flushDirtyLocalState() {
    if (!mounted || !_dirtyHistoryOrFavs) return;
    _dirtyHistoryOrFavs = false;
    setState(() {
      _continueWatching = WatchHistoryService.instance.getContinueWatching(excludeCategory: 'secret');
      _favorites = FavoritesService.instance.getFavorites(excludeCategory: 'secret');
    });
  }

  void _onHistoryChanged() {
    if (!mounted) return;
    // Chặn bão rebuild 5s/lần khi đang mở VideoPlayerScreen đè lên trên
    if (!_isVisibleNow) {
      _dirtyHistoryOrFavs = true;
      return;
    }
    setState(() {
      _continueWatching = WatchHistoryService.instance.getContinueWatching(excludeCategory: 'secret');
    });
  }

  void _onFavoritesChanged() {
    if (!mounted) return;
    if (!_isVisibleNow) {
      _dirtyHistoryOrFavs = true;
      return;
    }
    setState(() {
      _favorites = FavoritesService.instance.getFavorites(excludeCategory: 'secret');
    });
  }

  int _sortEpochOf(MatchModel m) => m.matchStartTime?.millisecondsSinceEpoch ?? m.matchTimestamp;

  List<MatchModel> _sortMatchesChrono(List<MatchModel> list) {
    final copy = List<MatchModel>.from(list);
    copy.sort((a, b) {
      if (a.isOngoingNow != b.isOngoingNow) {
        return a.isOngoingNow ? -1 : 1;
      }
      final tA = _sortEpochOf(a);
      final tB = _sortEpochOf(b);
      if (tA > 0 && tB > 0 && tA != tB) return tA.compareTo(tB);
      return a.importanceScore.compareTo(b.importanceScore);
    });
    return copy;
  }

  String _normTeamKey(String s) {
    final lower = s
        .toLowerCase()
        .replaceAll('man utd', 'manchesterunited')
        .replaceAll('man united', 'manchesterunited')
        .replaceAll('man city', 'manchestercity')
        .replaceAll(_nonAlnumRe, '');
    return lower.length > 10 ? lower.substring(0, 10) : lower;
  }

  String _dedupMatchKey(MatchModel m) {
    final hShort = _normTeamKey(m.homeTeam);
    final aShort = _normTeamKey(m.awayTeam);
    final ts = _sortEpochOf(m);
    final bucket = ts > 0 ? (ts / (3 * 3600 * 1000)).round() : 0;
    return '${hShort}_${aShort}_$bucket';
  }

  Future<void> _loadData({bool forceRefresh = false}) async {
    final int gen = ++_loadGen;
    final bool hadData = _hasLoadedOnce;
    if (!hadData) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    } else if (_errorMessage != null) {
      setState(() {
        _errorMessage = null;
      });
    }

    try {
      // Fetch Xoilac live matches and GMT+7 upcoming/finished schedules in parallel
      final liveFuture = widget.apiService.getLiveMatches(forceRefresh: forceRefresh, source: 'xoilac');
      final schedulesFuture = widget.apiService
          .getHomeFootballSchedules(forceRefresh: forceRefresh)
          .catchError((_) => HomeFootballSchedules.empty);

      final results = await liveFuture;
      final schedules = await schedulesFuture;
      if (!mounted || gen != _loadGen) return;

      final nonEsports = results.where((m) => !m.isEsports).toList();
      final activeMatches = nonEsports.where((m) => !m.isFinishedMatch).toList();

      // 1. Live Now Matches (with 15m halftime + stoppage included)
      final live = _sortMatchesChrono(
        activeMatches.where((m) => m.isOngoingNow).toList(),
      ).take(15).toList();

      // 2. Score-based ranking for Spotlight / Major Matches (⭐ Tâm điểm)
      int getMatchScore(MatchModel m) {
        int score = 0;
        if (m.isVietnam) score += 10000;
        if (m.isMuFavorite) score += 8000;
        if (m.isFavorite) score += 6000;
        if (m.isPremierLeagueOrC1) score += 4000;
        if (m.isHot) score += 2000;
        if (m.isFamous) score += 1000;
        if (m.isOngoingNow) score += 500;
        return score;
      }

      final major = activeMatches.where((m) => m.matchesLeagueCategory('major')).toList();
      major.sort((a, b) {
        final scoreA = getMatchScore(a);
        final scoreB = getMatchScore(b);
        if (scoreA != scoreB) return scoreB.compareTo(scoreA);
        return _sortEpochOf(a).compareTo(_sortEpochOf(b));
      });

      // Helper: build today-in-Vietnam category bucket, falling back to next-round / future fixtures
      _HomeCategoryBucket buildBucket(String catId, List<MatchModel> fallbackList, {int maxItems = 15}) {
        final todayMatches = _sortMatchesChrono(
          activeMatches.where((m) => m.matchesLeagueCategory(catId) && m.isTodayVietnam).toList(),
        );
        if (todayMatches.isNotEmpty) {
          return _HomeCategoryBucket(matches: todayMatches.take(maxItems).toList(), isFallbackSchedule: false);
        }
        if (fallbackList.isNotEmpty) {
          return _HomeCategoryBucket(matches: fallbackList.take(maxItems).toList(), isFallbackSchedule: true);
        }
        final futureFromXoilac = _sortMatchesChrono(
          activeMatches.where((m) => m.matchesLeagueCategory(catId)).toList(),
        );
        if (futureFromXoilac.isNotEmpty) {
          return _HomeCategoryBucket(matches: futureFromXoilac.take(maxItems).toList(), isFallbackSchedule: false);
        }
        return const _HomeCategoryBucket();
      }

      final muBucket = buildBucket('mu', schedules.muUpcoming, maxItems: 10);
      final vietnamBucket = buildBucket('vietnam', schedules.nextRounds['vietnam'] ?? const []);
      final eplBucket = buildBucket('epl', schedules.nextRounds['epl'] ?? const []);
      final c1Bucket = buildBucket('c1', schedules.nextRounds['c1'] ?? const []);
      final laLigaBucket = buildBucket('laliga', schedules.nextRounds['laliga'] ?? const []);
      final serieABucket = buildBucket('seriea', schedules.nextRounds['seriea'] ?? const []);
      final bundesligaBucket = buildBucket('bundesliga', schedules.nextRounds['bundesliga'] ?? const []);

      final otherToday = _sortMatchesChrono(
        activeMatches.where((m) =>
            m.isTodayVietnam &&
            !m.matchesLeagueCategory('vietnam') &&
            !m.matchesLeagueCategory('epl') &&
            !m.matchesLeagueCategory('c1') &&
            !m.matchesLeagueCategory('laliga') &&
            !m.matchesLeagueCategory('seriea') &&
            !m.matchesLeagueCategory('bundesliga')).toList(),
      ).take(15).toList();

      // 6. Recently Finished Matches strictly within last 10 hours
      final Map<String, MatchModel> finishedMap = {};
      for (final m in schedules.recentFinished) {
        if (m.isFinishedWithin10Hours) {
          finishedMap[_dedupMatchKey(m)] = m;
        }
      }
      for (final m in nonEsports.where((m) => m.isFinishedWithin10Hours)) {
        final key = _dedupMatchKey(m);
        if (!finishedMap.containsKey(key)) {
          finishedMap[key] = m;
        }
      }
      final recentFinished = finishedMap.values.toList()
        ..sort((a, b) => _sortEpochOf(b).compareTo(_sortEpochOf(a)));

      setState(() {
        _liveMatches = live;
        _majorMatches = major.take(15).toList();
        _muBucket = muBucket;
        _vietnamBucket = vietnamBucket;
        _eplBucket = eplBucket;
        _c1Bucket = c1Bucket;
        _laLigaBucket = laLigaBucket;
        _serieABucket = serieABucket;
        _bundesligaBucket = bundesligaBucket;
        _otherTodayMatches = otherToday;
        _recentFinishedMatches = recentFinished.take(15).toList();
        _continueWatching = WatchHistoryService.instance.getContinueWatching(excludeCategory: 'secret');
        _favorites = FavoritesService.instance.getFavorites(excludeCategory: 'secret');
        _hasLoadedOnce = true;
        _dirtyHistoryOrFavs = false;
        _isLoading = false;
      });

      _syncLiveMinuteTimer();

      // Chỉ tự focus thẻ đầu tiên lần đầu tải khi tab đang active và Sidebar KHÔNG giữ focus
      if (!hadData && widget.isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !widget.isActive) return;
          if (widget.isSidebarFocused?.call() ?? false) return;
          if (_firstCardFocusNode.canRequestFocus) {
            _firstCardFocusNode.requestFocus();
          }
        });
      }
    } catch (e) {
      if (mounted && gen == _loadGen) {
        setState(() {
          _isLoading = false;
          if (!_hasLoadedOnce) {
            _errorMessage = 'Không thể tải dữ liệu: $e';
          }
        });
      }
    }
  }

  void _onMatchSelected(MatchModel match, {bool forceScheduleOnly = false}) async {
    final bool isScheduleOnly = forceScheduleOnly || match.isScheduleOnly;
    if (isScheduleOnly || match.isFinishedMatch) {
      final msg = match.isFinishedMatch
          ? '🏁 Trận đã kết thúc: ${match.homeTeam} vs ${match.awayTeam}${match.score.isNotEmpty ? ' (${match.score})' : ''} • ${match.vietnamTimeLabel} (Giờ VN)'
          : '📅 Lịch thi đấu: ${match.homeTeam} vs ${match.awayTeam} lúc ${match.vietnamTimeLabel} (Giờ VN). Link phát sóng sẽ mở trước giờ bóng lăn!';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: match.isFinishedMatch ? const Color(0xFF334155) : const Color(0xFF0284C7),
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    final streams = await LoadingDialogHelper.runWithLoading(
      context,
      () => widget.apiService.getMatchStreams(match.id, source: 'xoilac'),
    );
    if (!mounted || streams == null) return;

    if (streams.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chưa có luồng phát sóng cho trận này hoặc trận chưa diễn ra.'),
          backgroundColor: Colors.amber,
        ),
      );
      return;
    }

    // Auto-play first stream (Netflix zero-friction standard)
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(
          streamUrl: streams[0].url,
          title: '${match.homeTeam} vs ${match.awayTeam}',
          subtitle: '${streams[0].title} • ${match.league}',
          headers: streams[0].headers,
          availableChannels: streams,
          isLive: true,
        ),
      ),
    );
  }

  void _openContinueWatchingMenu(WatchHistoryItem item) async {
    final favId = item.id.startsWith('anime:') ? 'anime:${_cleanAnimeSlug(item.id)}' : item.id;
    final isFav = FavoritesService.instance.isFavorite(favId) || FavoritesService.instance.isFavorite(item.id);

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
          category: item.category,
          createdAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(nowFav ? 'Đã thêm vào Danh Sách Của Tôi' : 'Đã xóa khỏi Danh Sách Của Tôi'),
          backgroundColor: nowFav ? const Color(0xFF0284C7) : Colors.grey[800],
          duration: const Duration(seconds: 2),
        ),
      );
    } else if (action == MovieAction.removeHistory) {
      WatchHistoryService.instance.clearProgress(item.id);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã xóa khỏi Tiếp tục xem'),
          backgroundColor: Colors.grey,
          duration: Duration(seconds: 2),
        ),
      );
    } else if (action == MovieAction.play) {
      _onContinueWatchingTap(item);
    }
  }

  void _openFavoritesMenu(FavoriteItem item) async {
    final cleanPrefix = 'anime:${_cleanAnimeSlug(item.id)}';
    final hasHist = WatchHistoryService.instance.getProgress(item.id) != null ||
        WatchHistoryService.instance.hasProgressForPrefix(cleanPrefix);

    final action = await MovieActionDialog.show(
      context,
      title: item.title,
      poster: item.poster,
      isFavorite: true,
      hasHistory: hasHist,
    );

    if (action == null || action == MovieAction.cancel || !mounted) return;

    if (action == MovieAction.toggleFavorite) {
      FavoritesService.instance.toggleFavorite(item);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã xóa khỏi Danh Sách Của Tôi'),
          backgroundColor: Colors.grey,
          duration: Duration(seconds: 2),
        ),
      );
    } else if (action == MovieAction.removeHistory) {
      WatchHistoryService.instance.clearProgress(item.id);
      WatchHistoryService.instance.clearProgressForPrefix(cleanPrefix);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã xóa khỏi Tiếp tục xem'),
          backgroundColor: Colors.grey,
          duration: Duration(seconds: 2),
        ),
      );
    } else if (action == MovieAction.play) {
      _onFavoriteItemTap(item);
    }
  }

  void _onContinueWatchingTap(WatchHistoryItem item) {
    final idx = _continueWatching.indexWhere((h) => h.id == item.id);
    if (idx != -1) {
      _playContinueWatchingAtIndex(idx);
    }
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
        mediaId: item.mediaId.isNotEmpty ? item.mediaId : item.id,
        mediaPoster: item.poster,
        episode: epNum,
        season: item.season,
        availableChannels: [
          StreamChannel(
            name: 'Server 1',
            title: epNum > 0 ? 'Tập $epNum' : item.title,
            url: item.streamUrl,
            headers: const {},
          ),
        ],
        initialPosition: startPos,
        isLive: false,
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
      Navigator.of(context).push(playerRoute).then((_) => _flushDirtyLocalState());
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
      Navigator.of(context).push(playerRoute);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: Color(0xFFE50914)),
            SizedBox(height: 14),
            Text(
              'Loading...',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded, color: Colors.amber, size: 48),
            const SizedBox(height: 12),
            Text(_errorMessage!, style: const TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 16),
            TvFocusableCard(
              autoFocus: true,
              onTap: _loadData,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: const Color(0xFFE50914),
                child: const Text('Thử lại', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      );
    }

    final bool isMobile = MediaQuery.sizeOf(context).width < 700;
    bool assignedPrimaryFocus = false;
    FocusNode? takePrimaryFocusNode() {
      if (!assignedPrimaryFocus) {
        assignedPrimaryFocus = true;
        return _firstCardFocusNode;
      }
      return null;
    }

    final List<Widget> sections = [const SizedBox(height: 18)];

    void addLeagueSection({
      required String title,
      required _HomeCategoryBucket bucket,
      String fallbackBadge = '📅 VÒNG TIẾP THEO • GIỜ VN',
      Color badgeColor = const Color(0xFF38BDF8),
      Widget? emptyWidget,
    }) {
      if (bucket.matches.isNotEmpty) {
        sections.addAll([
          _buildSectionTitle(
            title,
            badge: bucket.isFallbackSchedule ? fallbackBadge : null,
            badgeColor: badgeColor,
          ),
          _buildMatchesRow(
            bucket.matches,
            firstNode: takePrimaryFocusNode(),
            isMobile: isMobile,
            isFallbackSchedule: bucket.isFallbackSchedule,
          ),
          const SizedBox(height: 20),
        ]);
      } else if (emptyWidget != null) {
        sections.addAll([
          _buildSectionTitle(title),
          emptyWidget,
          const SizedBox(height: 20),
        ]);
      }
    }

    // 1. CONTINUE WATCHING (🍿 TIẾP TỤC XEM — Giữ nguyên Anime & Phim)
    if (_continueWatching.isNotEmpty) {
      sections.addAll([
        _buildSectionTitle('🍿 TIẾP TỤC XEM CHO BẠN'),
        _buildContinueWatchingRow(firstNode: takePrimaryFocusNode()),
        const SizedBox(height: 20),
      ]);
    }

    // 2. FAVORITES (❤️ DANH SÁCH YÊU THÍCH — Giữ nguyên Anime & Phim)
    if (_favorites.isNotEmpty) {
      sections.addAll([
        _buildSectionTitle('❤️ DANH SÁCH YÊU THÍCH'),
        _buildFavoritesRow(firstNode: takePrimaryFocusNode()),
        const SizedBox(height: 20),
      ]);
    }

    // 3. LIVE NOW MATCHES (🔴 ĐANG THI ĐẤU TRỰC TIẾP — đã cộng 15p nghỉ giữa giờ + bù giờ)
    if (_liveMatches.isNotEmpty) {
      sections.addAll([
        _buildSectionTitle(
          '🔴 ĐANG THI ĐẤU TRỰC TIẾP',
          badge: '${_liveMatches.length} TRẬN LIVE',
          badgeColor: const Color(0xFFE50914),
        ),
        _buildMatchesRow(_liveMatches, firstNode: takePrimaryFocusNode(), isMobile: isMobile),
        const SizedBox(height: 20),
      ]);
    }

    // 4. MANCHESTER UNITED (hôm nay có trận -> xem ngay; không có -> lịch 10 trận tương lai giờ VN)
    addLeagueSection(
      title: '🔴 MANCHESTER UNITED',
      bucket: _muBucket,
      fallbackBadge: '📅 LỊCH 10 TRẬN SẮP TỚI • GIỜ VN',
      badgeColor: const Color(0xFFEF4444),
    );

    // 5. SPOTLIGHT MATCHES (⭐ TRẬN CẦU TÂM ĐIỂM)
    if (_majorMatches.isNotEmpty) {
      sections.addAll([
        _buildSectionTitle('⭐ TRẬN CẦU TÂM ĐIỂM'),
        _buildMatchesRow(_majorMatches, firstNode: takePrimaryFocusNode(), isMobile: isMobile),
        const SizedBox(height: 20),
      ]);
    }

    // 6. VIETNAM FOOTBALL (🇻🇳 BÓNG ĐÁ VIỆT NAM & V-LEAGUE)
    addLeagueSection(
      title: '🇻🇳 BÓNG ĐÁ VIỆT NAM & V-LEAGUE',
      bucket: _vietnamBucket,
      fallbackBadge: '📅 VÒNG TIẾP THEO • GIỜ VN',
      badgeColor: const Color(0xFFEAB308),
      emptyWidget: _buildVietnamEmptyBanner(isMobile: isMobile),
    );

    // 7. PREMIER LEAGUE (🏴󠁧󠁢󠁥󠁮󠁧󠁿 NGOẠI HẠNG ANH)
    addLeagueSection(
      title: '🏴󠁧󠁢󠁥󠁮󠁧󠁿 NGOẠI HẠNG ANH (PREMIER LEAGUE)',
      bucket: _eplBucket,
    );

    // 8. UEFA CHAMPIONS LEAGUE (🏆 CÚP C1 CHÂU ÂU)
    addLeagueSection(
      title: '🏆 UEFA CHAMPIONS LEAGUE (CÚP C1)',
      bucket: _c1Bucket,
      fallbackBadge: '📅 LƯỢT ĐẤU TIẾP THEO • GIỜ VN',
      badgeColor: const Color(0xFF818CF8),
    );

    // 9. LA LIGA (🇪🇸 TÂY BAN NHA)
    addLeagueSection(
      title: '🇪🇸 LA LIGA (TÂY BAN NHA)',
      bucket: _laLigaBucket,
    );

    // 10. SERIE A (🇮🇹 ITALIA)
    addLeagueSection(
      title: '🇮🇹 SERIE A (ITALIA)',
      bucket: _serieABucket,
    );

    // 11. BUNDESLIGA (🇩🇪 ĐỨC)
    addLeagueSection(
      title: '🇩🇪 BUNDESLIGA (ĐỨC)',
      bucket: _bundesligaBucket,
    );

    // 12. OTHER MATCHES TODAY (⚽ CÁC TRẬN ĐẤU KHÁC HÔM NAY)
    if (_otherTodayMatches.isNotEmpty) {
      sections.addAll([
        _buildSectionTitle('⚽ CÁC TRẬN ĐẤU KHÁC HÔM NAY'),
        _buildMatchesRow(_otherTodayMatches, firstNode: takePrimaryFocusNode(), isMobile: isMobile),
        const SizedBox(height: 20),
      ]);
    }

    // 13. RECENTLY FINISHED MATCHES WITHIN LAST 10 HOURS (🏁 TRẬN ĐẤU ĐÃ KẾT THÚC)
    if (_recentFinishedMatches.isNotEmpty) {
      sections.addAll([
        _buildSectionTitle(
          '🏁 TRẬN ĐẤU ĐÃ KẾT THÚC',
          badge: '10 GIỜ QUA • GIỜ VN',
          badgeColor: const Color(0xFF94A3B8),
        ),
        _buildMatchesRow(_recentFinishedMatches, firstNode: takePrimaryFocusNode(), isMobile: isMobile),
        const SizedBox(height: 32),
      ]);
    } else {
      sections.add(const SizedBox(height: 24));
    }

    return RefreshIndicator(
      onRefresh: () => _loadData(forceRefresh: true),
      color: const Color(0xFFE50914),
      child: ListView.builder(
        controller: _scrollController,
        cacheExtent: 250,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: sections.length,
        itemBuilder: (_, idx) => sections[idx],
      ),
    );
  }

  // =========================================================================
  // VIETNAM EMPTY STATE BANNER (When no VN matches scheduled)
  // =========================================================================
  Widget _buildVietnamEmptyBanner({bool isMobile = false}) {
    return Container(
      margin: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 24),
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 20, vertical: isMobile ? 12 : 16),
      decoration: BoxDecoration(
        color: const Color(0xFF141414),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFDC2626).withOpacity(0.3), width: 1.0),
        gradient: LinearGradient(
          colors: [
            const Color(0xFF991B1B).withOpacity(0.18),
            const Color(0xFF141414),
          ],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFDC2626).withOpacity(0.2),
              shape: BoxShape.circle,
            ),
            child: const Text('🇻🇳', style: TextStyle(fontSize: 22)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Lịch Thi Đấu Bóng Đá Việt Nam',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Hôm nay chưa có trận diễn ra. Các trận đấu V.League 1 & 2, Cúp Quốc Gia, C1/C2 Châu Á (Nam Định, CAHN...) và ĐT Việt Nam sẽ tự động cập nhật khi có lịch phát sóng.',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.65),
                    fontSize: isMobile ? 10.5 : 11.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // SECTION TITLE
  // =========================================================================
  Widget _buildSectionTitle(String title, {String? badge, Color badgeColor = const Color(0xFF38BDF8), VoidCallback? onSeeAll}) {
    final bool isMobile = MediaQuery.of(context).size.width < 700;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        isMobile ? 14 : 24,
        12,
        isMobile ? 14 : 24,
        8,
      ),
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              style: TextStyle(
                color: Colors.white,
                fontSize: isMobile ? 13 : 14,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.5,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (badge != null && badge.isNotEmpty) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: badgeColor.withOpacity(0.16),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: badgeColor.withOpacity(0.45), width: 0.8),
              ),
              child: Text(
                badge,
                style: TextStyle(
                  color: badgeColor,
                  fontSize: isMobile ? 9 : 9.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // =========================================================================
  // CONTINUE WATCHING HORIZONTAL ROW (16:9 ratio + Netflix Red Progress Bar)
  // =========================================================================
  Widget _buildContinueWatchingRow({FocusNode? firstNode}) {
    return NetflixScrollableRow(
      height: 140,
      itemCount: _continueWatching.length,
      itemBuilder: (context, idx) {
        final item = _continueWatching[idx];
        return TvFocusableCard(
          focusNode: idx == 0 ? firstNode : null,
          onTap: () => _playContinueWatchingAtIndex(idx),
          onLongPress: () => _openContinueWatchingMenu(item),
          onSecondaryTap: () => _openContinueWatchingMenu(item),
          borderRadius: BorderRadius.circular(6),
          scale: 1.05,
          focusBorderColor: Colors.white,
          child: Container(
            width: 200,
            decoration: BoxDecoration(
              color: const Color(0xFF181818),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.white.withOpacity(0.06)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Thumbnail 16:9
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (item.poster.isNotEmpty)
                        CachedNetworkImage(
                          imageUrl: item.poster,
                          fit: BoxFit.cover,
                          memCacheWidth: 200,
                          memCacheHeight: 120,
                          errorWidget: (_, __, ___) => Container(
                            color: const Color(0xFF262626),
                            child: const Icon(Icons.movie_rounded, color: Colors.white30),
                          ),
                        )
                      else
                        Container(color: const Color(0xFF262626)),

                      // Episode Badge (Chỉ hiển thị nếu episode > 0)
                      if (item.episode > 0)
                        Positioned(
                          top: 6,
                          left: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.8),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'TẬP ${item.episode}',
                              style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),

                      // Center Play Icon
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.6),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20),
                        ),
                      ),

                      // Netflix Red Progress Bar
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

                // Info
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${item.formattedPosition} / ${item.formattedDuration}',
                        style: const TextStyle(color: Color(0xFFE50914), fontSize: 10, fontWeight: FontWeight.w600),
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
  // FAVORITES HORIZONTAL ROW (Poster Ratio)
  // =========================================================================
  Widget _buildFavoritesRow({FocusNode? firstNode}) {
    return NetflixScrollableRow(
      height: 180,
      itemCount: _favorites.length,
      itemBuilder: (context, idx) {
        final item = _favorites[idx];
        return TvFocusableCard(
          focusNode: idx == 0 ? firstNode : null,
          onTap: () => _onFavoriteItemTap(item),
          onLongPress: () => _openFavoritesMenu(item),
          onSecondaryTap: () => _openFavoritesMenu(item),
          borderRadius: BorderRadius.circular(6),
          scale: 1.05,
          focusBorderColor: Colors.white,
          child: Container(
            width: 120,
            decoration: BoxDecoration(
              color: const Color(0xFF181818),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.white.withOpacity(0.06)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (item.poster.isNotEmpty)
                        CachedNetworkImage(
                          imageUrl: item.poster,
                          fit: BoxFit.cover,
                          memCacheWidth: 150,
                          memCacheHeight: 220,
                          errorWidget: (_, __, ___) => Container(
                            color: const Color(0xFF262626),
                            child: const Icon(Icons.favorite_rounded, color: Colors.white30),
                          ),
                        )
                      else
                        Container(color: const Color(0xFF262626)),
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.7),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.favorite, color: Colors.redAccent, size: 14),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                  child: Text(
                    item.title,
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
      },
    );
  }

  void _onFavoriteItemTap(FavoriteItem item) {
    final cleanId = _cleanAnimeSlug(item.id);
    final anime = AnimeModel(
      id: cleanId,
      name: item.title,
      poster: item.poster,
      background: item.poster,
      description: '',
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AnimeDetailScreen(
          anime: anime,
          apiService: widget.apiService,
        ),
      ),
    );
  }

  // =========================================================================
  // MATCHES HORIZONTAL ROW (Netflix Card Style)
  // =========================================================================
  Widget _buildMatchesRow(
    List<MatchModel> matches, {
    FocusNode? firstNode,
    bool isMobile = false,
    bool isFallbackSchedule = false,
  }) {
    final double cardWidth = isMobile ? 195 : 250;
    final double rowHeight = isMobile ? 112 : 155;

    return NetflixScrollableRow(
      height: rowHeight,
      itemCount: matches.length,
      itemBuilder: (context, idx) {
        final match = matches[idx];
        final bool isFinished = match.isFinishedMatch;
        final bool isOngoing = !isFallbackSchedule && match.isOngoingNow;
        final bool isSchedule = (isFallbackSchedule || match.isScheduleOnly) && !isFinished && !isOngoing;
        final String displayVnTime = match.vietnamTimeLabel;

        Color leftBorderColor;
        if (isFinished) {
          leftBorderColor = const Color(0xFF475569);
        } else if (match.isVietnam) {
          leftBorderColor = const Color(0xFFEAB308);
        } else if (match.isMuFavorite) {
          leftBorderColor = const Color(0xFFDC2626);
        } else if (isOngoing) {
          leftBorderColor = const Color(0xFFE50914);
        } else if (match.isPremierLeagueOrC1) {
          leftBorderColor = const Color(0xFF38BDF8);
        } else if (isSchedule) {
          leftBorderColor = const Color(0xFF0284C7);
        } else {
          leftBorderColor = Colors.transparent;
        }

        String topBadgeText;
        Color topBadgeBg;
        Color topBadgeFg;
        if (isOngoing) {
          topBadgeText = match.score.isNotEmpty && match.score != 'VS' && match.score != '-'
              ? 'LIVE ${match.score}'
              : 'LIVE ${match.liveMinuteLabel}';
          topBadgeBg = const Color(0xFFE50914).withOpacity(0.2);
          topBadgeFg = const Color(0xFFE50914);
        } else if (isFinished) {
          topBadgeText = match.score.isNotEmpty && match.score != 'VS' && match.score != '-'
              ? 'FT ${match.score}'
              : 'HẾT GIỜ';
          topBadgeBg = const Color(0xFF334155).withOpacity(0.5);
          topBadgeFg = const Color(0xFFCBD5E1);
        } else {
          topBadgeText = displayVnTime;
          topBadgeBg = Colors.white.withOpacity(0.08);
          topBadgeFg = isSchedule ? const Color(0xFF7DD3FC) : const Color(0xFF38BDF8);
        }

        String footerText;
        Color footerColor;
        IconData footerIcon;
        Color footerIconColor;
        if (isOngoing) {
          footerText = '🔴 Đang trực tiếp';
          footerColor = const Color(0xFFE50914);
          footerIcon = Icons.play_circle_fill_rounded;
          footerIconColor = Colors.white70;
        } else if (isFinished) {
          footerText = '🏁 Kết thúc • $displayVnTime';
          footerColor = const Color(0xFF94A3B8);
          footerIcon = Icons.check_circle_outline_rounded;
          footerIconColor = Colors.white38;
        } else if (isSchedule) {
          footerText = '📅 Lịch thi đấu • Giờ VN';
          footerColor = const Color(0xFF94A3B8);
          footerIcon = Icons.calendar_today_rounded;
          footerIconColor = const Color(0xFF38BDF8);
        } else {
          footerText = 'Full HD • BLV Tiếng Việt';
          footerColor = const Color(0xFF737373);
          footerIcon = Icons.play_circle_fill_rounded;
          footerIconColor = Colors.white70;
        }

        return TvFocusableCard(
          focusNode: idx == 0 ? firstNode : null,
          onTap: () => _onMatchSelected(match, forceScheduleOnly: isSchedule),
          borderRadius: BorderRadius.circular(6),
          scale: 1.05,
          focusBorderColor: Colors.white,
          child: Container(
            width: cardWidth,
            padding: isMobile
                ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
                : const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isFinished ? const Color(0xFF14161A) : const Color(0xFF181818),
              border: Border(
                left: BorderSide(
                  color: leftBorderColor,
                  width: 3.5,
                ),
                top: BorderSide(color: Colors.white.withOpacity(0.06)),
                right: BorderSide(color: Colors.white.withOpacity(0.06)),
                bottom: BorderSide(color: Colors.white.withOpacity(0.06)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Header: League & Status
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        match.league,
                        style: TextStyle(
                          color: const Color(0xFFA3A3A3),
                          fontSize: isMobile ? 10 : 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isMobile ? 5 : 6,
                        vertical: isMobile ? 1.5 : 2,
                      ),
                      decoration: BoxDecoration(
                        color: topBadgeBg,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        topBadgeText,
                        style: TextStyle(
                          color: topBadgeFg,
                          fontSize: isMobile ? 9.5 : 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),

                // Teams
                Column(
                  children: [
                    _buildTeamRow(match.homeTeam, match.homeLogo, isMobile: isMobile),
                    SizedBox(height: isMobile ? 3 : 6),
                    _buildTeamRow(match.awayTeam, match.awayLogo, isMobile: isMobile),
                  ],
                ),

                // Footer
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        footerText,
                        style: TextStyle(
                          color: footerColor,
                          fontSize: isMobile ? 9.5 : 10,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Icon(
                      footerIcon,
                      color: footerIconColor,
                      size: isMobile ? 14 : 16,
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTeamRow(String teamName, String logoUrl, {bool isMobile = false}) {
    final double logoSize = isMobile ? 17 : 20;
    return Row(
      children: [
        if (logoUrl.isNotEmpty)
          CachedNetworkImage(
            imageUrl: logoUrl,
            width: logoSize,
            height: logoSize,
            fit: BoxFit.contain,
            memCacheWidth: 40,
            memCacheHeight: 40,
            fadeInDuration: Duration.zero,
            fadeOutDuration: Duration.zero,
            errorWidget: (_, __, ___) => Container(
              width: logoSize,
              height: logoSize,
              decoration: const BoxDecoration(color: Color(0xFF262626), shape: BoxShape.circle),
              child: Icon(Icons.shield_rounded, size: isMobile ? 10 : 12, color: Colors.white38),
            ),
          )
        else
          Container(
            width: logoSize,
            height: logoSize,
            decoration: const BoxDecoration(color: Color(0xFF262626), shape: BoxShape.circle),
            child: Icon(Icons.shield_rounded, size: isMobile ? 10 : 12, color: Colors.white38),
          ),
        SizedBox(width: isMobile ? 6 : 8),
        Expanded(
          child: Text(
            teamName,
            style: TextStyle(
              color: Colors.white,
              fontSize: isMobile ? 11.5 : 12,
              fontWeight: FontWeight.bold,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
