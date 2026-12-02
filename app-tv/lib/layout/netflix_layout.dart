import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api/api_service.dart';
import '../screens/football_screen.dart';
import '../screens/football_aggregate_screen.dart';
import '../screens/global_search_screen.dart';
import '../screens/iptv_screen.dart';
import '../screens/music_screen.dart';
import '../screens/netflix/netflix_anime_screen.dart';
import '../screens/netflix/netflix_home_screen.dart';
import '../screens/secret_movie_screen.dart';
import '../player/video_player_screen.dart';
import '../services/audio_player_handler.dart';
import '../services/player_settings_service.dart';
import '../services/sync_service.dart';
import '../services/update_service.dart';
import '../widgets/music_player_bottom_sheet.dart';
import '../widgets/netflix/netflix_sidebar.dart';
import '../widgets/passcode_dialog.dart';
import '../widgets/tv_focusable_card.dart';
import '../widgets/update_dialog.dart';
import '../widgets/exit_confirm_dialog.dart';

enum _AppTab {
  home,
  xoilac,
  footballAggregate,
  anime,
  iptv,
  music,
}

class NetflixLayout extends StatefulWidget {
  final ApiService apiService;

  const NetflixLayout({super.key, required this.apiService});

  /// Tín hiệu xả tab không hoạt động ngay khi Android TV cảnh báo thiếu RAM (didHaveMemoryPressure)
  static final ValueNotifier<int> memoryPressureNotifier = ValueNotifier<int>(0);

  @override
  State<NetflixLayout> createState() => _NetflixLayoutState();
}

class _NetflixLayoutState extends State<NetflixLayout> {
  // Cờ bật/tắt tab Xôi Lạc TV (tạm ẩn vì Trang chủ đã sắp xếp đầy đủ theo Category giải đấu)
  static const bool kShowXoilacTab = false;

  static const List<_AppTab> _visibleTabs = kShowXoilacTab
      ? [
          _AppTab.home,
          _AppTab.xoilac,
          _AppTab.footballAggregate,
          _AppTab.anime,
          _AppTab.iptv,
          _AppTab.music,
        ]
      : [
          _AppTab.home,
          _AppTab.footballAggregate,
          _AppTab.anime,
          _AppTab.iptv,
          _AppTab.music,
        ];

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _currentTabIndex = 0;
  // LRU danh sách các tab đang giữ trong RAM: Android TV tối đa 2 tab (giải phóng ngay tab cũ chống OOM)
  final List<int> _mountedTabOrder = [0];
  Timer? _startupSyncTimer;

  _AppTab get _currentTab => _visibleTabs[_currentTabIndex.clamp(0, _visibleTabs.length - 1)];

  static const List<Map<String, dynamic>> _cachedNavMenuItems = kShowXoilacTab
      ? [
          {'icon': Icons.home_rounded, 'label': 'Trang chủ'},
          {'icon': Icons.sports_soccer_rounded, 'label': 'Xôi Lạc TV'},
          {'icon': Icons.sports_rounded, 'label': 'Tổng Hợp Bóng Đá'},
          {'icon': Icons.auto_awesome_rounded, 'label': 'Anime & Phim'},
          {'icon': Icons.live_tv_rounded, 'label': 'Truyền Hình (IPTV)'},
          {'icon': Icons.music_note_rounded, 'label': 'Nghe Nhạc'},
        ]
      : [
          {'icon': Icons.home_rounded, 'label': 'Trang chủ'},
          {'icon': Icons.sports_rounded, 'label': 'Tổng Hợp Bóng Đá'},
          {'icon': Icons.auto_awesome_rounded, 'label': 'Anime & Phim'},
          {'icon': Icons.live_tv_rounded, 'label': 'Truyền Hình (IPTV)'},
          {'icon': Icons.music_note_rounded, 'label': 'Nghe Nhạc'},
        ];

  List<Map<String, dynamic>> get _navMenuItems => _cachedNavMenuItems;

  // Tab GlobalKeys to trigger reloads from Header bar
  final GlobalKey<NetflixHomeScreenState> _homeKey = GlobalKey<NetflixHomeScreenState>();
  final GlobalKey<FootballScreenState> _xoilacKey = GlobalKey<FootballScreenState>();
  final GlobalKey<FootballAggregateScreenState> _footballAggregateKey = GlobalKey<FootballAggregateScreenState>();
  final GlobalKey<NetflixAnimeScreenState> _animeKey = GlobalKey<NetflixAnimeScreenState>();
  final GlobalKey<IptvScreenState> _iptvKey = GlobalKey<IptvScreenState>();
  final GlobalKey<MusicScreenState> _musicKey = GlobalKey<MusicScreenState>();

  bool _isRefreshingHeader = false;

  // TV Remote navigation FocusNodes for sidebar (visible tabs + Search + Refresh + Update + Profile)
  final List<FocusNode> _sidebarFocusNodes = List.generate(_visibleTabs.length + 4, (_) => FocusNode());
  final FocusScopeNode _contentFocusScopeNode = FocusScopeNode();
  final Map<int, FocusNode> _lastContentFocusPerTab = {};

  @override
  void initState() {
    super.initState();
    NetflixLayout.memoryPressureNotifier.addListener(_onMemoryPressure);
    // Trì hoãn đồng bộ nền 2.5s sau khi màn hình chính lên hình để tránh tranh chấp CPU/RAM lúc mở app TV.
    // Không tự bật popup cập nhật khi mở app; người dùng tự kiểm tra bằng nút "Cập nhật ứng dụng".
    _startupSyncTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) {
        SyncService.init(widget.apiService.baseUrl, client: widget.apiService.client);
      }
    });
  }

  void _onMemoryPressure() {
    if (!mounted || _mountedTabOrder.length <= 1) return;
    setState(() {
      final keep = _currentTabIndex.clamp(0, _visibleTabs.length - 1);
      _mountedTabOrder
        ..clear()
        ..add(keep);
      _lastContentFocusPerTab.removeWhere((tabIdx, _) => tabIdx != keep);
    });
  }

  @override
  void dispose() {
    NetflixLayout.memoryPressureNotifier.removeListener(_onMemoryPressure);
    _startupSyncTimer?.cancel();
    for (final node in _sidebarFocusNodes) {
      node.dispose();
    }
    _contentFocusScopeNode.dispose();
    super.dispose();
  }

  Future<void> _checkOtaUpdate({bool silent = false}) async {
    try {
      final updateInfo = await UpdateService.checkForUpdate(client: widget.apiService.client);
      if (!mounted) return;
      if (updateInfo != null && updateInfo.hasUpdate) {
        UpdateDialog.show(context, updateInfo, isManual: !silent);
      } else if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ứng dụng đang ở phiên bản mới nhất!'),
            backgroundColor: Color(0xFF0284C7),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Không thể kiểm tra cập nhật: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  void _onProfileUnlocked() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SecretMovieScreen(
          apiService: widget.apiService,
          onExit: () {},
        ),
      ),
    );
  }

  void _handleProfileButton() {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => PasscodeDialog(onSuccess: _onProfileUnlocked),
    );
  }

  void _openGlobalSearch() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GlobalSearchScreen(apiService: widget.apiService),
      ),
    );
  }

  void _selectTab(int idx) {
    final int safeIdx = idx.clamp(0, _visibleTabs.length - 1);
    final int maxMounted = (!kIsWeb && Platform.isAndroid) ? 2 : 4;
    bool didEvict = false;
    setState(() {
      _currentTabIndex = safeIdx;
      _mountedTabOrder.remove(safeIdx);
      _mountedTabOrder.add(safeIdx);
      while (_mountedTabOrder.length > maxMounted) {
        final evicted = _mountedTabOrder.removeAt(0);
        _lastContentFocusPerTab.remove(evicted);
        didEvict = true;
      }
    });
    if (didEvict && !kIsWeb && Platform.isAndroid) {
      // Đợi tab cũ unmount xong ở frame kế tiếp rồi mới xả imageCache (tránh làm mất ảnh tab hiện tại)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        PaintingBinding.instance.imageCache.clear();
      });
    }
  }

  bool _isSidebarFocused() => _sidebarFocusNodes.any((n) => n.hasFocus);

  /// Chuyển focus từ sidebar sang vùng nội dung một cách xác định và mượt mà
  void _moveFocusToContent() {
    final Size screen = MediaQuery.sizeOf(context);
    const double contentLeft = 68.0;

    Rect? getNodeRect(FocusNode node) {
      final ctx = node.context;
      if (ctx == null || !ctx.mounted) return null;
      final ro = ctx.findRenderObject();
      if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
      final offset = ro.localToGlobal(Offset.zero);
      return offset & ro.size;
    }

    bool isUsable(FocusNode node) {
      final ctx = node.context;
      if (ctx == null || !ctx.mounted) return false;
      if (!node.canRequestFocus || node.skipTraversal || node is FocusScopeNode) return false;
      return getNodeRect(node) != null;
    }

    bool isOnScreen(Rect r) {
      if (r.width <= 0 || r.height <= 0) return false;
      final visible = r.intersect(Rect.fromLTWH(contentLeft, 0, screen.width - contentLeft, screen.height));
      if (visible.width <= 0 || visible.height <= 0) return false;
      return visible.width >= r.width * 0.5 && visible.height >= r.height * 0.5;
    }

    // 1. Thẻ đã focus trước đó trên cùng tab (nếu còn hiển thị trên màn hình)
    final FocusNode? lastFocused = _lastContentFocusPerTab[_currentTabIndex];
    if (lastFocused != null && isUsable(lastFocused)) {
      final r = getNodeRect(lastFocused);
      if (r != null && isOnScreen(r)) {
        lastFocused.requestFocus();
        return;
      }
    }

    // 2. Chuyển trực tiếp vào điểm đón chuẩn của Tab hiện tại
    switch (_currentTab) {
      case _AppTab.home: // Trang chủ: Thẻ nội dung đầu tiên trên Home
        final homeState = _homeKey.currentState;
        if (homeState != null && homeState.mounted) {
          final firstNode = homeState.firstCardFocusNode;
          if (firstNode.canRequestFocus && isUsable(firstNode)) {
            firstNode.requestFocus();
            return;
          }
        }
        break;

      case _AppTab.xoilac: // Xôi Lạc TV: Trận bóng đầu tiên
        final xoilacState = _xoilacKey.currentState;
        if (xoilacState != null && xoilacState.mounted) {
          final firstNode = xoilacState.firstMatchFocusNode;
          if (firstNode.canRequestFocus && isUsable(firstNode)) {
            firstNode.requestFocus();
            return;
          }
        }
        break;

      case _AppTab.footballAggregate: // Tổng Hợp Bóng Đá: Trận bóng đầu tiên
        final aggregateState = _footballAggregateKey.currentState;
        if (aggregateState != null && aggregateState.mounted) {
          final firstNode = aggregateState.firstMatchFocusNode;
          if (firstNode.canRequestFocus && isUsable(firstNode)) {
            firstNode.requestFocus();
            return;
          }
        }
        break;

      case _AppTab.anime: // Anime & Phim: Thẻ "PHÁT NGAY" trên Billboard
        final animeState = _animeKey.currentState;
        if (animeState != null && animeState.mounted) {
          final playNode = animeState.billboardPlayFocusNode;
          if (playNode.canRequestFocus && isUsable(playNode)) {
            playNode.requestFocus();
            return;
          }
        }
        break;

      case _AppTab.iptv: // Truyền hình IPTV: Kênh truyền hình đầu tiên
        final iptvState = _iptvKey.currentState;
        if (iptvState != null && iptvState.mounted) {
          final firstNode = iptvState.firstChannelCardFocusNode;
          if (firstNode.canRequestFocus && isUsable(firstNode)) {
            firstNode.requestFocus();
            return;
          }
        }
        break;

      case _AppTab.music: // Nghe Nhạc: Thẻ đầu tiên của Music
        final musicState = _musicKey.currentState;
        if (musicState != null && musicState.mounted) {
          final firstNode = musicState.firstCardFocusNode;
          if (firstNode.canRequestFocus && isUsable(firstNode)) {
            firstNode.requestFocus();
            return;
          }
        }
        break;
    }

    // 3. Fallback: Thẻ hiển thị trên cùng - bên trái nhất của vùng nội dung nhìn thấy
    FocusNode? best;
    double bestScore = double.infinity;
    for (final node in _contentFocusScopeNode.traversalDescendants) {
      if (!isUsable(node)) continue;
      if (node.descendants.any((d) => d.canRequestFocus && !d.skipTraversal)) continue;
      final r = getNodeRect(node);
      if (r == null || !isOnScreen(r)) continue;
      final double score = r.top * 2.0 + (r.left - contentLeft).clamp(0.0, double.infinity);
      if (score < bestScore) {
        bestScore = score;
        best = node;
      }
    }

    if (best != null) {
      best.requestFocus();
    } else {
      _contentFocusScopeNode.requestFocus();
    }
  }

  void _switchToOldUI() {
    PlayerSettingsService.instance.setUseNetflixUI(false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Đã chuyển về Giao diện Cũ (V1).'),
        backgroundColor: Color(0xFF0284C7),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _refreshActiveTab() async {
    if (_isRefreshingHeader) return;
    _lastContentFocusPerTab.remove(_currentTabIndex);
    setState(() {
      _isRefreshingHeader = true;
    });

    try {
      SyncService.syncFull(widget.apiService.baseUrl, client: widget.apiService.client);
      switch (_currentTab) {
        case _AppTab.home:
          await _homeKey.currentState?.refresh();
          break;
        case _AppTab.xoilac:
          await _xoilacKey.currentState?.reloadMatches();
          break;
        case _AppTab.footballAggregate:
          await _footballAggregateKey.currentState?.reloadMatches();
          break;
        case _AppTab.anime:
          await _animeKey.currentState?.refresh();
          break;
        case _AppTab.iptv:
          await _iptvKey.currentState?.refresh();
          break;
        case _AppTab.music:
          await _musicKey.currentState?.refresh();
          break;
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã cập nhật dữ liệu mới nhất!'),
            backgroundColor: Color(0xFF0284C7),
            duration: Duration(milliseconds: 1500),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi cập nhật: $e'),
            backgroundColor: Colors.redAccent,
            duration: const Duration(milliseconds: 2000),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshingHeader = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final double screenWidth = MediaQuery.sizeOf(context).width;
    // Compact mobile (iPhone & Android Phone): Top header + 1-hand Bottom Navigation Bar + Drawer
    final bool isPhoneMode = screenWidth < 700;
    final bool isDrawerMode = (!kIsWeb && Platform.isIOS) || screenWidth < 750;
    final bool isMusicTab = _currentTab == _AppTab.music;

    // Map visible tabs <-> 5 bottom nav items (Trang chủ, Bóng đá, Anime, IPTV, Nhạc)
    int bottomNavIndex() {
      switch (_currentTab) {
        case _AppTab.home:
          return 0;
        case _AppTab.xoilac:
        case _AppTab.footballAggregate:
          return 1;
        case _AppTab.anime:
          return 2;
        case _AppTab.iptv:
          return 3;
        case _AppTab.music:
          return 4;
      }
    }

    int tabIndexFor(_AppTab target) {
      final i = _visibleTabs.indexOf(target);
      return i >= 0 ? i : 0;
    }

    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) return;
        if (VideoPlayerScreen.isRecentExit()) return;

        if (isDrawerMode && (_scaffoldKey.currentState?.isDrawerOpen ?? false)) {
          Navigator.of(context).pop();
          return;
        }

        if (isMusicTab && (_musicKey.currentState?.handleBackNavigation() ?? false)) {
          return;
        }

        final sidebarHasFocus = _sidebarFocusNodes.any((n) => n.hasFocus);
        if (!sidebarHasFocus && !isDrawerMode) {
          _sidebarFocusNodes[_currentTabIndex.clamp(0, _visibleTabs.length - 1)].requestFocus();
          return;
        }

        if (_currentTabIndex != 0) {
          _selectTab(0);
          if (!isDrawerMode) {
            _sidebarFocusNodes[0].requestFocus();
          }
          return;
        }

        ExitConfirmDialog.show(context);
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: const Color(0xFF0F0F0F),
        drawer: isDrawerMode ? _buildMobileDrawer() : null,
        bottomNavigationBar: isPhoneMode
            ? Container(
                decoration: const BoxDecoration(
                  color: Color(0xFF141414),
                  border: Border(top: BorderSide(color: Color(0xFF262626), width: 1.0)),
                ),
                child: BottomNavigationBar(
                  backgroundColor: const Color(0xFF141414),
                  type: BottomNavigationBarType.fixed,
                  currentIndex: bottomNavIndex(),
                  selectedItemColor: const Color(0xFFE50914),
                  unselectedItemColor: Colors.white54,
                  selectedFontSize: 10.5,
                  unselectedFontSize: 10,
                  onTap: (navIdx) {
                    final targets = [
                      _AppTab.home,
                      kShowXoilacTab ? _AppTab.xoilac : _AppTab.footballAggregate,
                      _AppTab.anime,
                      _AppTab.iptv,
                      _AppTab.music,
                    ];
                    _selectTab(tabIndexFor(targets[navIdx]));
                  },
                  items: const [
                    BottomNavigationBarItem(icon: Icon(Icons.home_rounded, size: 22), label: 'Trang chủ'),
                    BottomNavigationBarItem(icon: Icon(Icons.sports_soccer_rounded, size: 22), label: 'Bóng đá'),
                    BottomNavigationBarItem(icon: Icon(Icons.auto_awesome_rounded, size: 22), label: 'Anime'),
                    BottomNavigationBarItem(icon: Icon(Icons.live_tv_rounded, size: 22), label: 'IPTV'),
                    BottomNavigationBarItem(icon: Icon(Icons.music_note_rounded, size: 22), label: 'Nhạc'),
                  ],
                ),
              )
            : null,
        body: SafeArea(
          child: isDrawerMode
              ? Column(
                  children: [
                    _buildMobileHeader(),
                    Expanded(
                      child: _buildIndexedTabContent(),
                    ),
                    if (!isMusicTab) _buildGlobalMiniPlayer(),
                  ],
                )
              : Stack(
                  children: [
                    // 1. Main Content Area (Offset by 68px for the collapsed rail)
                    Positioned.fill(
                      left: 68,
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: (node, event) {
                          if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                              event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                            final primary = FocusManager.instance.primaryFocus;
                            if (primary?.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
                              return KeyEventResult.ignored;
                            }
                            final moved = primary?.focusInDirection(TraversalDirection.left) ?? false;
                            if (!moved) {
                              if (primary != null) {
                                _lastContentFocusPerTab[_currentTabIndex] = primary;
                              }
                              _sidebarFocusNodes[_currentTabIndex.clamp(0, _visibleTabs.length - 1)].requestFocus();
                            }
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: Column(
                          children: [
                            Expanded(
                              child: FocusScope(
                                node: _contentFocusScopeNode,
                                child: _buildIndexedTabContent(),
                              ),
                            ),
                            if (!isMusicTab) _buildGlobalMiniPlayer(),
                          ],
                        ),
                      ),
                    ),

                    // 2. Left Rail Sidebar (Stack overlay on top - highest z-index)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: NetflixSidebar(
                        selectedIndex: _currentTabIndex,
                        menuItems: _navMenuItems,
                        focusNodes: _sidebarFocusNodes,
                        isRefreshing: _isRefreshingHeader,
                        onSearchPressed: _openGlobalSearch,
                        onRefresh: _refreshActiveTab,
                        onCheckUpdate: () => _checkOtaUpdate(silent: false),
                        onMoveToContent: _moveFocusToContent,
                        onTabSelected: _selectTab,
                        onSwitchToOldUI: _switchToOldUI,
                        onProfilePressed: _handleProfileButton,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  /// Global MiniPlayer nổi xuyên suốt mọi tab khi đang nghe nhạc nền
  Widget _buildGlobalMiniPlayer() {
    final handler = VolPiAudioHandler.instance;
    return StreamBuilder<MediaItem?>(
      stream: handler.mediaItem,
      builder: (context, mediaSnap) {
        final item = mediaSnap.data;
        if (item == null) return const SizedBox.shrink();

        return StreamBuilder<bool>(
          stream: handler.playbackState.map((s) => s.playing).distinct(),
          initialData: handler.playbackState.value.playing,
          builder: (context, stateSnap) {
            final playing = stateSnap.data ?? false;
            final dur = item.duration ?? Duration.zero;

            return Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: const BoxDecoration(
                color: Color(0xFF141414),
                border: Border(top: BorderSide(color: Color(0xFF38BDF8), width: 1.2)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(
                          child: TvFocusableCard(
                            onTap: () => MusicPlayerBottomSheet.show(context),
                            borderRadius: BorderRadius.circular(8),
                            child: Row(
                              children: [
                                Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0284C7),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Icon(Icons.music_note_rounded, color: Colors.white, size: 18),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.title,
                                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        item.artist ?? 'VolPi Music',
                                        style: const TextStyle(color: Colors.white54, fontSize: 10),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        TvFocusableCard(
                          onTap: () => playing ? handler.pause() : handler.play(),
                          borderRadius: BorderRadius.circular(18),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              color: const Color(0xFF38BDF8),
                              size: 24,
                            ),
                          ),
                        ),
                        TvFocusableCard(
                          onTap: () => handler.skipToNext(),
                          borderRadius: BorderRadius.circular(18),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.skip_next_rounded, color: Colors.white70, size: 22),
                          ),
                        ),
                        TvFocusableCard(
                          onTap: () => handler.stopAndClear(),
                          borderRadius: BorderRadius.circular(18),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.close_rounded, color: Colors.white54, size: 20),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (dur.inMilliseconds > 0 && handler.hasActivePlayer)
                    RepaintBoundary(
                      child: StreamBuilder<Duration>(
                        stream: handler.player.positionStream,
                        builder: (_, posSnap) {
                          final pos = posSnap.data ?? Duration.zero;
                          final pct = (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
                          return LinearProgressIndicator(
                            value: pct,
                            minHeight: 2,
                            backgroundColor: Colors.white12,
                            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                          );
                        },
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

  Widget _buildTabWidget(_AppTab tab, bool isActive) {
    switch (tab) {
      case _AppTab.home:
        return NetflixHomeScreen(
          key: _homeKey,
          apiService: widget.apiService,
          isActive: isActive,
          isSidebarFocused: _isSidebarFocused,
          onNavigateTab: _selectTab,
        );
      case _AppTab.xoilac:
        return FootballScreen(
          key: _xoilacKey,
          apiService: widget.apiService,
          source: 'xoilac',
          title: 'Xôi Lạc TV',
          isActive: isActive,
        );
      case _AppTab.footballAggregate:
        return FootballAggregateScreen(
          key: _footballAggregateKey,
          apiService: widget.apiService,
          title: 'Tổng Hợp Bóng Đá',
          isActive: isActive,
        );
      case _AppTab.anime:
        return NetflixAnimeScreen(
          key: _animeKey,
          apiService: widget.apiService,
          isActive: isActive,
          isSidebarFocused: _isSidebarFocused,
          onNavigateTab: _selectTab,
        );
      case _AppTab.iptv:
        return IptvScreen(
          key: _iptvKey,
          apiService: widget.apiService,
          isActive: isActive,
        );
      case _AppTab.music:
        return MusicScreen(
          key: _musicKey,
          apiService: widget.apiService,
          isActive: isActive,
        );
    }
  }

  // =========================================================================
  // SHARED INDEXED TAB CONTENT (LRU-CAPPED TO PREVENT ANDROID TV OOM)
  // =========================================================================
  Widget _buildIndexedTabContent() {
    final safeIdx = _currentTabIndex.clamp(0, _visibleTabs.length - 1);
    if (!_mountedTabOrder.contains(safeIdx)) {
      _mountedTabOrder.add(safeIdx);
    }
    return IndexedStack(
      index: safeIdx,
      children: [
        for (int i = 0; i < _visibleTabs.length; i++)
          ExcludeFocus(
            excluding: safeIdx != i,
            child: _mountedTabOrder.contains(i)
                ? _buildTabWidget(_visibleTabs[i], safeIdx == i)
                : const SizedBox.shrink(),
          ),
      ],
    );
  }

  // =========================================================================
  // MOBILE TOP BAR (HAMBURGER BUTTON + LOGO + TITLE + PROFILE)
  // =========================================================================
  Widget _buildMobileHeader() {
    final items = _navMenuItems;
    final currentTitle = _currentTabIndex < items.length
        ? items[_currentTabIndex]['label'] as String
        : 'VolPi Media';

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: Color(0xFF141414),
        border: Border(bottom: BorderSide(color: Color(0xFF262626), width: 1.0)),
      ),
      child: Row(
        children: [
          // ☰ Hamburger Button
          IconButton(
            icon: const Icon(Icons.menu_rounded, color: Colors.white, size: 24),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            onPressed: () => _scaffoldKey.currentState?.openDrawer(),
          ),
          const SizedBox(width: 8),

          // Logo
          SizedBox(
            width: 24,
            height: 24,
            child: Image.asset('assets/volpi_logo.png', fit: BoxFit.contain, cacheWidth: 64, cacheHeight: 64),
          ),
          const SizedBox(width: 8),

          // Title
          Expanded(
            child: Text(
              currentTitle,
              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),

          // 🔍 Global Search Button
          IconButton(
            icon: const Icon(Icons.search_rounded, color: Colors.white, size: 22),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            tooltip: 'Tìm kiếm toàn cục',
            onPressed: _openGlobalSearch,
          ),

          // 🔄 Làm Mới Button
          IconButton(
            icon: _isRefreshingHeader
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
                  )
                : const Icon(Icons.refresh_rounded, color: Color(0xFF38BDF8), size: 21),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            tooltip: 'Làm mới',
            onPressed: _refreshActiveTab,
          ),

          const SizedBox(width: 4),

          // Check OTA
          IconButton(
            icon: const Icon(Icons.system_update_rounded, color: Color(0xFF38BDF8), size: 20),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            tooltip: 'Kiểm tra cập nhật',
            onPressed: () => _checkOtaUpdate(silent: false),
          ),

          const SizedBox(width: 6),

          // Profile / Secret Passcode
          GestureDetector(
            onTap: _handleProfileButton,
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: const Color(0xFF0284C7),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Center(
                child: Text(
                  'VP',
                  style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // MOBILE SLIDE-OUT DRAWER
  // =========================================================================
  Widget _buildMobileDrawer() {
    final menuItems = _navMenuItems;

    return Drawer(
      backgroundColor: const Color(0xFF141414),
      width: 280,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drawer Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
              child: Row(
                children: [
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: Image.asset('assets/volpi_logo.png', fit: BoxFit.contain, cacheWidth: 72, cacheHeight: 72),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'VOLPI MEDIA',
                          style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 0.8),
                        ),
                        Text(
                          'NETFLIX CINEMA',
                          style: TextStyle(color: Color(0xFFE50914), fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const Divider(color: Color(0xFF262626), height: 1),

            const SizedBox(height: 10),

            // Navigation Items
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: menuItems.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, idx) {
                  final item = menuItems[idx];
                  final isSelected = _currentTabIndex == idx;
                  return InkWell(
                    onTap: () {
                      _selectTab(idx);
                      Navigator.of(context).pop();
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: isSelected ? const Color(0xFF262626) : Colors.transparent,
                          border: isSelected
                              ? const Border(left: BorderSide(color: Color(0xFFE50914), width: 3.5))
                              : null,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              item['icon'] as IconData,
                              size: 22,
                              color: isSelected ? const Color(0xFFE50914) : Colors.white70,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                item['label'] as String,
                                style: TextStyle(
                                  color: isSelected ? Colors.white : Colors.white70,
                                  fontSize: 14,
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            const Divider(color: Color(0xFF262626), height: 1),

            // Bottom Actions
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  // 1. Làm mới dữ liệu
                  InkWell(
                    onTap: () {
                      Navigator.of(context).pop();
                      _refreshActiveTab();
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.35)),
                      ),
                      child: Row(
                        children: [
                          _isRefreshingHeader
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF38BDF8)),
                                )
                              : const Icon(Icons.refresh_rounded, size: 18, color: Color(0xFF38BDF8)),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Làm mới dữ liệu',
                              style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // 2. Cập nhật ứng dụng
                  InkWell(
                    onTap: () {
                      Navigator.of(context).pop();
                      _checkOtaUpdate(silent: false);
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.35)),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.system_update_rounded, size: 18, color: Color(0xFF38BDF8)),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Cập nhật ứng dụng',
                              style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // Profile
                  InkWell(
                    onTap: () {
                      Navigator.of(context).pop();
                      _handleProfileButton();
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF171717),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: const Color(0xFF0284C7),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Center(
                              child: Text('VP', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Tài khoản & Phim riêng tư',
                              style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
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
}
