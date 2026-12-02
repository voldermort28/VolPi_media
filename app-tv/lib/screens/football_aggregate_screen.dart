import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../api/api_service.dart';
import '../models/match_model.dart';
import '../widgets/loading_dialog_helper.dart';
import '../widgets/tv_focusable_card.dart';
import '../widgets/netflix/netflix_scrollable_row.dart';
import '../player/video_player_screen.dart';

class FootballAggregateScreen extends StatefulWidget {
  final ApiService apiService;
  final String title;
  final bool isActive;

  const FootballAggregateScreen({
    super.key,
    required this.apiService,
    this.title = 'Tổng Hợp Bóng Đá',
    this.isActive = false,
  });

  @override
  FootballAggregateScreenState createState() => FootballAggregateScreenState();
}

class FootballAggregateScreenState extends State<FootballAggregateScreen> {
  Future<void> reloadMatches() => _loadAllMatches(forceRefresh: true);

  List<MatchModel> _gavangMatches = [];
  List<MatchModel> _veboMatches = [];
  List<MatchModel> _socoliveMatches = [];
  List<MatchModel> _filteredGavang = [];
  List<MatchModel> _filteredVebo = [];
  List<MatchModel> _filteredSocolive = [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  String? _errorMessage;
  DateTime? _lastLoadedAt;
  int _loadGen = 0;
  Timer? _liveClockTimer;

  final FocusNode _firstCardFocusNode = FocusNode();
  FocusNode get firstMatchFocusNode => _firstCardFocusNode;

  String _selectedFilterId = 'all';

  final List<Map<String, String>> _leagueFilters = const [
    {'id': 'all', 'label': 'Tất cả'},
    {'id': 'major', 'label': '⭐ Tâm Điểm & MU/VN'},
    {'id': 'live', 'label': '🔴 Đang Đá'},
    {'id': 'epl', 'label': '🏴󠁧󠁢󠁥󠁮󠁧󠁿 Ngoại Hạng Anh'},
    {'id': 'c1', 'label': '🏆 Cúp C1'},
    {'id': 'vietnam', 'label': '🇻🇳 Việt Nam'},
    {'id': 'finished', 'label': '🏁 Đã Xong'},
  ];

  @override
  void initState() {
    super.initState();
    _loadAllMatches(forceRefresh: false);
    _syncLiveClockTimer();
  }

  @override
  void didUpdateWidget(covariant FootballAggregateScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      _syncLiveClockTimer();
    }
    if (widget.isActive && !oldWidget.isActive) {
      if (_lastLoadedAt == null || DateTime.now().difference(_lastLoadedAt!).inSeconds >= 60) {
        _loadAllMatches(forceRefresh: false);
      }
    }
  }

  void _syncLiveClockTimer() {
    if (widget.isActive) {
      _liveClockTimer ??= Timer.periodic(const Duration(seconds: 60), (_) {
        if (!mounted || !widget.isActive) return;
        setState(_recomputeFiltered);
      });
    } else {
      _liveClockTimer?.cancel();
      _liveClockTimer = null;
    }
  }

  @override
  void dispose() {
    _liveClockTimer?.cancel();
    _firstCardFocusNode.dispose();
    super.dispose();
  }

  bool _matchPassesFilter(MatchModel m, String filterId) {
    if (filterId == 'all') return true;
    if (filterId == 'major') {
      return !m.isFinishedMatch &&
          (m.isFamous || m.isVietnam || m.isMuFavorite || m.isFavorite || m.isHot || m.isPremierLeagueOrC1);
    }
    return m.matchesLeagueCategory(filterId);
  }

  void _recomputeFiltered() {
    _filteredGavang = _gavangMatches.where((m) => _matchPassesFilter(m, _selectedFilterId)).toList();
    _filteredVebo = _veboMatches.where((m) => _matchPassesFilter(m, _selectedFilterId)).toList();
    _filteredSocolive = _socoliveMatches.where((m) => _matchPassesFilter(m, _selectedFilterId)).toList();
  }

  Future<void> _loadAllMatches({bool forceRefresh = true}) async {
    if (!mounted) return;
    final int gen = ++_loadGen;
    final hasCachedMatches = _gavangMatches.isNotEmpty || _veboMatches.isNotEmpty || _socoliveMatches.isNotEmpty;
    setState(() {
      if (hasCachedMatches) {
        _isRefreshing = true;
      } else {
        _isLoading = true;
      }
      _errorMessage = null;
    });

    try {
      int errorCount = 0;
      final results = await Future.wait([
        widget.apiService.getLiveMatches(forceRefresh: forceRefresh, source: 'gavang').catchError((_) {
          errorCount++;
          return <MatchModel>[];
        }),
        widget.apiService.getLiveMatches(forceRefresh: forceRefresh, source: 'vebo').catchError((_) {
          errorCount++;
          return <MatchModel>[];
        }),
        widget.apiService.getLiveMatches(forceRefresh: forceRefresh, source: 'socolive').catchError((_) {
          errorCount++;
          return <MatchModel>[];
        }),
      ]);

      if (!mounted || gen != _loadGen) return;

      final gv = results[0].where((m) => !m.isEsports).toList();
      final vb = results[1].where((m) => !m.isEsports).toList();
      final sc = results[2].where((m) => !m.isEsports).toList();

      if (!hasCachedMatches && gv.isEmpty && vb.isEmpty && sc.isEmpty && errorCount == 3) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
          _errorMessage = 'Không thể kết nối máy chủ lịch thi đấu. Vui lòng kiểm tra mạng và thử lại.';
        });
        return;
      }

      setState(() {
        _gavangMatches = gv;
        _veboMatches = vb;
        _socoliveMatches = sc;
        _recomputeFiltered();
        _lastLoadedAt = DateTime.now();
        _isLoading = false;
        _isRefreshing = false;
      });

      // Tự động focus vào thẻ trận đầu tiên cho Remote TV nếu mới tải lần đầu và đang ở tab này
      if (!hasCachedMatches && widget.isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && (_filteredGavang.isNotEmpty || _filteredVebo.isNotEmpty || _filteredSocolive.isNotEmpty)) {
            _firstCardFocusNode.requestFocus();
          }
        });
      }
    } catch (e) {
      if (mounted && gen == _loadGen) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
          if (!hasCachedMatches) {
            _errorMessage = 'Không thể tải lịch thi đấu tổng hợp: ${e.toString()}';
          }
        });
      }
    }
  }

  void _onMatchSelected(MatchModel match) async {
    if (match.isFinishedMatch) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Trận đấu này đã kết thúc.'),
          backgroundColor: Color(0xFF475569),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    final streams = await LoadingDialogHelper.runWithLoading(
      context,
      () => widget.apiService.getMatchStreams(match.id, source: match.source),
      indicatorColor: const Color(0xFF38BDF8),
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

    _playStream(match, streams[0], streams);
  }

  void _playStream(MatchModel match, StreamChannel channel, List<StreamChannel> allChannels) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(
          streamUrl: channel.url,
          title: '${match.homeTeam} vs ${match.awayTeam}',
          subtitle: '${channel.title} • ${match.league}',
          headers: channel.headers,
          availableChannels: allChannels,
          isLive: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final bool isDrawerMode = (!kIsWeb && Platform.isIOS) || screenWidth < 750;
    final bool isMobile = screenWidth < 700;

    final totalCount = _gavangMatches.length + _veboMatches.length + _socoliveMatches.length;
    final bool gvFirst = _filteredGavang.isNotEmpty;
    final bool vbFirst = !gvFirst && _filteredVebo.isNotEmpty;
    final bool scFirst = !gvFirst && !vbFirst && _filteredSocolive.isNotEmpty;

    return Column(
      children: [
        // Top Action Header
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isMobile ? 12 : 24,
            vertical: isMobile ? 8 : 12,
          ),
          child: Row(
            children: [
              Text('⚽', style: TextStyle(fontSize: isMobile ? 18 : 22)),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  widget.title,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: isMobile ? 15 : 19,
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              if (totalCount > 0)
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isMobile ? 6 : 8,
                    vertical: isMobile ? 1.5 : 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withOpacity(0.3),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF38BDF8), width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isRefreshing) ...[
                        const SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(strokeWidth: 1.5, color: Color(0xFF38BDF8)),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        '$totalCount trận',
                        style: TextStyle(
                          color: const Color(0xFF38BDF8),
                          fontSize: isMobile ? 10 : 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),

              if (!isDrawerMode) ...[
                const Spacer(),
                SizedBox(
                  height: 38,
                  child: TvFocusableCard(
                    onTap: () => _loadAllMatches(forceRefresh: true),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      color: const Color(0xFF1E293B),
                      child: const Row(
                        children: [
                          Icon(Icons.refresh_rounded, color: Color(0xFF38BDF8), size: 16),
                          SizedBox(width: 6),
                          Text(
                            'Làm Mới',
                            style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),

        // Filter Chips Bar
        SizedBox(
          height: isMobile ? 32 : 36,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 24),
            itemCount: _leagueFilters.length,
            itemBuilder: (context, idx) {
              final filter = _leagueFilters[idx];
              final isSelected = filter['id'] == _selectedFilterId;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: TvFocusableCard(
                  onTap: () {
                    setState(() {
                      _selectedFilterId = filter['id']!;
                      _recomputeFiltered();
                    });
                  },
                  borderRadius: BorderRadius.circular(16),
                  focusBorderColor: const Color(0xFF38BDF8),
                  scale: 1.05,
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isMobile ? 10 : 14,
                      vertical: isMobile ? 4 : 6,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected ? const Color(0xFF0284C7) : const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isSelected ? const Color(0xFF38BDF8) : Colors.white12,
                        width: 0.8,
                      ),
                    ),
                    child: Text(
                      filter['label']!,
                      style: TextStyle(
                        color: isSelected ? Colors.white : Colors.white70,
                        fontSize: isMobile ? 11 : 12,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        SizedBox(height: isMobile ? 8 : 12),

        // Main Content Rows
        Expanded(
          child: _isLoading
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Color(0xFF38BDF8)),
                      SizedBox(height: 14),
                      Text('Đang tổng hợp lịch đấu từ Gà Vàng, Về Bờ & Socolive...', style: TextStyle(color: Colors.white70, fontSize: 13)),
                    ],
                  ),
                )
              : _errorMessage != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.wifi_off_rounded, color: Colors.amber, size: 48),
                          const SizedBox(height: 12),
                          Text(_errorMessage!, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                          const SizedBox(height: 16),
                          TvFocusableCard(
                            autoFocus: true,
                            onTap: () => _loadAllMatches(forceRefresh: true),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              color: const Color(0xFF38BDF8),
                              child: const Text('Thử lại', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => _loadAllMatches(forceRefresh: true),
                      color: const Color(0xFF38BDF8),
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.only(bottom: isMobile ? 24 : 36),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 1. GÀ VÀNG TV ROW
                            _buildSourceCategorySection(
                              title: 'Gà Vàng TV',
                              badgeText: 'Trực tiếp HD',
                              iconEmoji: '🐓',
                              accentColor: const Color(0xFFF59E0B),
                              matches: _filteredGavang,
                              isFirstCategory: gvFirst,
                              isMobile: isMobile,
                            ),
                            const SizedBox(height: 20),

                            // 2. VỀ BỜ TV ROW
                            _buildSourceCategorySection(
                              title: 'Về Bờ TV',
                              badgeText: 'Bình luận TV',
                              iconEmoji: '⛵',
                              accentColor: const Color(0xFF0284C7),
                              matches: _filteredVebo,
                              isFirstCategory: vbFirst,
                              isMobile: isMobile,
                            ),
                            const SizedBox(height: 20),

                            // 3. SOCOLIVE TV ROW
                            _buildSourceCategorySection(
                              title: 'Socolive TV',
                              badgeText: 'Đa luồng BLV',
                              iconEmoji: '⚡',
                              accentColor: const Color(0xFF10B981),
                              matches: _filteredSocolive,
                              isFirstCategory: scFirst,
                              isMobile: isMobile,
                            ),
                          ],
                        ),
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildSourceCategorySection({
    required String title,
    required String badgeText,
    required String iconEmoji,
    required Color accentColor,
    required List<MatchModel> matches,
    required bool isFirstCategory,
    required bool isMobile,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Category Header Row
        Padding(
          padding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 24, vertical: 6),
          child: Row(
            children: [
              Text(iconEmoji, style: TextStyle(fontSize: isMobile ? 18 : 20)),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isMobile ? 14 : 16,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.3,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: accentColor.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: accentColor.withOpacity(0.5), width: 0.8),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(color: accentColor, fontSize: 10, fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '(${matches.length} trận)',
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ),
        ),

        // Horizontal Matches Row
        if (matches.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 24, vertical: 10),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF141414),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.white10),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.white38, size: 16),
                  SizedBox(width: 8),
                  Text('Không có trận đấu nào phù hợp với bộ lọc hiện tại.', style: TextStyle(color: Colors.white38, fontSize: 12)),
                ],
              ),
            ),
          )
        else
          _buildHorizontalRow(matches, isFirstCategory: isFirstCategory, isMobile: isMobile),
      ],
    );
  }

  Widget _buildHorizontalRow(List<MatchModel> matches, {required bool isFirstCategory, required bool isMobile}) {
    final double cardWidth = isMobile ? 200 : 255;
    final double rowHeight = isMobile ? 116 : 158;

    return NetflixScrollableRow(
      height: rowHeight,
      itemCount: matches.length,
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 24),
      itemBuilder: (context, idx) {
        final match = matches[idx];
        final bool isFirstMatch = isFirstCategory && idx == 0;

        Color borderColor = Colors.transparent;
        String? badgeLabel;
        Color badgeColor = Colors.transparent;

        if (match.isMuFavorite) {
          borderColor = const Color(0xFFDC2626); // MU Red
          badgeLabel = '👹 MAN UNITED';
          badgeColor = const Color(0xFFDC2626);
        } else if (match.isVietnam) {
          borderColor = const Color(0xFFEAB308); // VN Gold
          badgeLabel = '🇻🇳 VIỆT NAM';
          badgeColor = const Color(0xFFEAB308);
        } else if (match.isPremierLeagueOrC1) {
          borderColor = const Color(0xFF38BDF8); // EPL / C1 Blue
          badgeLabel = match.league.toLowerCase().contains('champions') || match.league.toLowerCase().contains('c1')
              ? '🏆 C1 CHÂU ÂU'
              : '🏴󠁧󠁢󠁥󠁮󠁧󠁿 NGOẠI HẠNG';
          badgeColor = const Color(0xFF0284C7);
        } else if (match.isHot) {
          borderColor = const Color(0xFFF59E0B);
          badgeLabel = '🔥 TRẬN HOT';
          badgeColor = const Color(0xFFD97706);
        } else if (match.isOngoingNow) {
          borderColor = const Color(0xFFE50914);
        }

        return TvFocusableCard(
          focusNode: isFirstMatch ? _firstCardFocusNode : null,
          onTap: () => _onMatchSelected(match),
          borderRadius: BorderRadius.circular(6),
          scale: 1.05,
          focusBorderColor: Colors.white,
          child: Container(
            width: cardWidth,
            padding: EdgeInsets.symmetric(
              horizontal: isMobile ? 10 : 12,
              vertical: isMobile ? 8 : 10,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFF181818),
              border: Border(
                left: BorderSide(
                  color: borderColor,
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
                // Row 1: League & Status Badges
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        match.league,
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: isMobile ? 10 : 11,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (match.isOngoingNow)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDC2626),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: const Text(
                          'LIVE',
                          style: TextStyle(color: Colors.white, fontSize: 8.5, fontWeight: FontWeight.bold),
                        ),
                      ),
                  ],
                ),

                // Row 2: Teams & Logos
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: [
                      // Home Team
                      Row(
                        children: [
                          if (match.homeLogo.isNotEmpty)
                            CachedNetworkImage(
                              imageUrl: match.homeLogo,
                              width: isMobile ? 16 : 18,
                              height: isMobile ? 16 : 18,
                              memCacheWidth: 48,
                              memCacheHeight: 48,
                              fadeInDuration: Duration.zero,
                              fadeOutDuration: Duration.zero,
                              fit: BoxFit.contain,
                              errorWidget: (_, __, ___) => const Icon(Icons.shield_outlined, size: 14, color: Colors.white30),
                            )
                          else
                            const Icon(Icons.shield_outlined, size: 14, color: Colors.white30),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              match.homeTeam,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: isMobile ? 11.5 : 12.5,
                                fontWeight: match.isMuFavorite || match.isVietnam ? FontWeight.bold : FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),

                      // Away Team
                      Row(
                        children: [
                          if (match.awayLogo.isNotEmpty)
                            CachedNetworkImage(
                              imageUrl: match.awayLogo,
                              width: isMobile ? 16 : 18,
                              height: isMobile ? 16 : 18,
                              memCacheWidth: 48,
                              memCacheHeight: 48,
                              fadeInDuration: Duration.zero,
                              fadeOutDuration: Duration.zero,
                              fit: BoxFit.contain,
                              errorWidget: (_, __, ___) => const Icon(Icons.shield_outlined, size: 14, color: Colors.white30),
                            )
                          else
                            const Icon(Icons.shield_outlined, size: 14, color: Colors.white30),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              match.awayTeam,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: isMobile ? 11.5 : 12.5,
                                fontWeight: match.isMuFavorite || match.isVietnam ? FontWeight.bold : FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Row 3: Kickoff Time & Priority Badge
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Kickoff time or Score
                    Text(
                      match.score.isNotEmpty
                          ? match.score
                          : (match.isOngoingNow
                              ? match.liveMinuteLabel
                              : (match.vietnamTimeLabel.isNotEmpty ? match.vietnamTimeLabel : match.time)),
                      style: TextStyle(
                        color: match.isOngoingNow ? const Color(0xFF38BDF8) : Colors.white60,
                        fontSize: isMobile ? 9.5 : 10.5,
                        fontWeight: match.isOngoingNow ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),

                    // Priority Badge (MU / VN / EPL / C1 / Hot)
                    if (badgeLabel != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: badgeColor.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: badgeColor, width: 0.7),
                        ),
                        child: Text(
                          badgeLabel,
                          style: TextStyle(
                            color: badgeColor,
                            fontSize: 8.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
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
}
