import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:path_provider/path_provider.dart';
import '../api/api_service.dart';
import '../models/iptv_channel_model.dart';
import '../widgets/tv_focusable_card.dart';
import '../player/video_player_screen.dart';

class IptvScreen extends StatefulWidget {
  final ApiService apiService;
  final bool isActive;

  const IptvScreen({
    super.key,
    required this.apiService,
    this.isActive = false,
  });

  @override
  IptvScreenState createState() => IptvScreenState();
}

class IptvCategoryItem {
  final String id;
  final String title;
  final IconData icon;

  const IptvCategoryItem({
    required this.id,
    required this.title,
    required this.icon,
  });
}

const List<IptvCategoryItem> kIptvCategories = [
  IptvCategoryItem(id: 'FOOTBALL', title: 'Bóng đá', icon: Icons.sports_soccer_rounded),
  IptvCategoryItem(id: 'OTHER_SPORTS', title: 'Thể thao khác', icon: Icons.sports_volleyball_rounded),
  IptvCategoryItem(id: 'FIXED_TV', title: 'Truyền hình', icon: Icons.tv_rounded),
  IptvCategoryItem(id: 'PINNED', title: 'Đã ghim', icon: Icons.star_rounded),
  IptvCategoryItem(id: 'ALL', title: 'Tất cả', icon: Icons.public_rounded),
];

class IptvScreenState extends State<IptvScreen> with WidgetsBindingObserver {
  Future<void> refresh() => _loadChannels(forceRefresh: true, triggerServerFetch: true);

  List<IptvChannelModel> _allChannels = [];
  List<IptvSourceModel> _serverSources = [];
  Set<String> _localPinnedIds = {};
  int _dataVersion = 0;
  DateTime? _lastFetchTime;
  bool _isLoading = true;
  bool _isRefreshing = false;
  String? _errorMessage;
  String _selectedCategory = 'FOOTBALL'; // Mặc định bóng đá lên đầu
  String _selectedSourceId = 'ALL';
  String _selectedGroup = 'ALL';
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchCardFocusNode = FocusNode(debugLabel: 'IptvSearchCard');
  final FocusNode _searchTextFieldFocusNode = FocusNode(debugLabel: 'IptvSearchTextField');
  final FocusNode _firstChannelCardFocusNode = FocusNode(debugLabel: 'IptvFirstChannel');
  FocusNode get firstChannelCardFocusNode => _firstChannelCardFocusNode;
  final FocusNode _refreshButtonFocusNode = FocusNode(debugLabel: 'IptvRefreshButton');
  bool _isSearchCardFocused = false;
  bool _isSearchActive = false;

  // TV Performance Caching
  String? _lastFilterKey;
  List<IptvChannelModel>? _cachedFilteredChannels;
  String? _lastGroupsKey;
  List<String>? _cachedGroups;
  int? _lastSourceChannelsCount;
  List<IptvSourceModel>? _cachedSources;
  String? _lastCatCountKey;
  Map<String, int> _cachedCategoryCounts = const {};
  String? _lastTiersKey;
  List<IptvChannelModel> _tierMajor = const [];
  List<IptvChannelModel> _tierOtherOngoing = const [];
  List<IptvChannelModel> _tierOtherUpcoming = const [];
  List<IptvChannelModel> _tierFinished = const [];
  List<IptvChannelModel> _tierVisualOrdered = const [];
  Timer? _liveClockTimer;
  int _minuteBucket = 0;
  int _loadGen = 0;
  Future<void> _savePinsQueue = Future.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _searchCardFocusNode.addListener(() {
      if (mounted) {
        setState(() {
          _isSearchCardFocused = _searchCardFocusNode.hasFocus;
        });
      }
    });

    _searchTextFieldFocusNode.addListener(() {
      if (mounted) {
        if (!_searchTextFieldFocusNode.hasFocus && _isSearchActive) {
          setState(() {
            _isSearchActive = false;
          });
        }
      }
    });

    _loadLocalPins();
    _loadChannels(forceRefresh: false);
    _syncLiveClockTimer();
  }

  void _syncLiveClockTimer() {
    if (widget.isActive) {
      _liveClockTimer ??= Timer.periodic(const Duration(seconds: 60), (_) {
        if (!mounted || !widget.isActive) return;
        setState(() {
          _minuteBucket++;
        });
      });
    } else {
      _liveClockTimer?.cancel();
      _liveClockTimer = null;
    }
  }

  Future<File> _getLocalPinsFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/iptv_local_pins.json');
  }

  Future<void> _loadLocalPins() async {
    try {
      final file = await _getLocalPinsFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        final decoded = json.decode(content);
        if (decoded is List) {
          final pins = decoded.whereType<String>().toSet();
          if (mounted) {
            setState(() {
              _localPinnedIds = pins;
              _dataVersion++;
            });
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveLocalPins() {
    final snapshot = _localPinnedIds.toList(growable: false);
    _savePinsQueue = _savePinsQueue.then((_) async {
      try {
        final file = await _getLocalPinsFile();
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(json.encode(snapshot), flush: true);
        await tmp.rename(file.path);
      } catch (_) {}
    });
    return _savePinsQueue;
  }

  bool _isChannelPinned(IptvChannelModel c) {
    return c.isPinned || _localPinnedIds.contains(c.id);
  }

  void _toggleLocalPin(IptvChannelModel channel) {
    if (channel.isPinned && !_localPinnedIds.contains(channel.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Kênh này được ghim mặc định từ máy chủ.'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    final bool nowPinned = !_localPinnedIds.contains(channel.id);
    setState(() {
      if (nowPinned) {
        _localPinnedIds.add(channel.id);
      } else {
        _localPinnedIds.remove(channel.id);
      }
      _dataVersion++;
    });
    _saveLocalPins();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(nowPinned ? 'Đã ghim kênh "${channel.displayTitle}" ⭐' : 'Đã bỏ ghim "${channel.displayTitle}"'),
        duration: const Duration(seconds: 2),
        backgroundColor: nowPinned ? const Color(0xFFD97706) : const Color(0xFF334155),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.isActive) {
      if (_lastFetchTime == null || DateTime.now().difference(_lastFetchTime!).inSeconds > 60) {
        _loadChannels(forceRefresh: true);
      }
    }
  }

  @override
  void didUpdateWidget(covariant IptvScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      _syncLiveClockTimer();
    }
    if (widget.isActive && !oldWidget.isActive) {
      if (_lastFetchTime == null || DateTime.now().difference(_lastFetchTime!).inSeconds > 60) {
        _loadChannels(forceRefresh: true);
      }
    }
  }

  @override
  void dispose() {
    _liveClockTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _searchCardFocusNode.dispose();
    _searchTextFieldFocusNode.dispose();
    _firstChannelCardFocusNode.dispose();
    _refreshButtonFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadChannels({bool forceRefresh = false, bool triggerServerFetch = false}) async {
    final int gen = ++_loadGen;
    setState(() {
      if (forceRefresh && _allChannels.isNotEmpty) {
        _isRefreshing = true;
      } else {
        _isLoading = true;
      }
      _errorMessage = null;
    });

    try {
      final channelsFuture = widget.apiService.getIptvChannels(
        forceRefresh: forceRefresh || triggerServerFetch,
      );
      final sourcesFuture = widget.apiService.getIptvSources();
      final results = await Future.wait([channelsFuture, sourcesFuture]);
      if (!mounted || gen != _loadGen) return;

      final channels = results[0] as List<IptvChannelModel>;
      final sources = results[1] as List<IptvSourceModel>;

      final bool wasEmpty = _allChannels.isEmpty;
      setState(() {
        _allChannels = channels;
        _serverSources = sources;
        _dataVersion++;
        _lastFetchTime = DateTime.now();
        _isLoading = false;
        _isRefreshing = false;
        final hasFootball = _allChannels.any((c) => c.category == 'FOOTBALL');
        if (!hasFootball && _selectedCategory == 'FOOTBALL') {
          _selectedCategory = 'ALL';
        }
      });

      // Chỉ tự động focus vào kênh đầu tiên ở lần tải đầu khi tab đang active và có ít nhất 1 kênh hiển thị
      if (wasEmpty && widget.isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.isActive &&
              _getFilteredChannels().isNotEmpty &&
              !_searchCardFocusNode.hasFocus &&
              !_searchTextFieldFocusNode.hasFocus) {
            _firstChannelCardFocusNode.requestFocus();
          }
        });
      }
    } catch (e) {
      if (mounted && gen == _loadGen) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
          _errorMessage = 'Không thể tải danh sách kênh IPTV: ${e.toString()}';
        });
      }
    }
  }

  List<IptvSourceModel> _getAvailableSources() {
    if (_lastSourceChannelsCount == _dataVersion && _cachedSources != null) {
      return _cachedSources!;
    }

    final Map<String, String> sourceNames = {};
    final Map<String, int> sourceCounts = {};
    final Map<String, bool> sourceErrors = {};

    // 1. Thêm danh sách nguồn từ máy chủ (bao gồm cả nguồn có 0 kênh do lỗi)
    for (final s in _serverSources) {
      if (s.id == 'ALL') continue;
      sourceNames[s.id] = s.name;
      sourceCounts[s.id] = s.count;
      sourceErrors[s.id] = s.isError || s.count == 0;
    }

    // 2. Gom nhóm đếm số lượng kênh thực tế hiện có trong _allChannels
    final Map<String, int> actualCounts = {};
    for (final c in _allChannels) {
      final sId = c.sourceId.isNotEmpty ? c.sourceId : 'pl-default';
      final sName = c.sourceName.isNotEmpty ? c.sourceName : 'Kênh Quốc Gia';
      sourceNames[sId] = sName;
      actualCounts[sId] = (actualCounts[sId] ?? 0) + 1;
    }

    final List<IptvSourceModel> sources = [
      IptvSourceModel(id: 'ALL', name: 'Tất Cả Các Nguồn', count: _allChannels.length),
    ];

    sourceNames.forEach((id, name) {
      final count = actualCounts[id] ?? sourceCounts[id] ?? 0;
      final isErr = (sourceErrors[id] ?? false) || count == 0;
      sources.add(IptvSourceModel(
        id: id,
        name: name,
        count: count,
        isError: isErr,
      ));
    });

    _lastSourceChannelsCount = _dataVersion;
    _cachedSources = sources;
    return sources;
  }

  int _getCategoryCount(String categoryId) {
    final key = '$_selectedSourceId|$_dataVersion';
    if (_lastCatCountKey != key) {
      final counts = <String, int>{
        'ALL': 0,
        'PINNED': 0,
        'FOOTBALL': 0,
        'OTHER_SPORTS': 0,
        'FIXED_TV': 0,
      };
      for (final c in _allChannels) {
        if (_selectedSourceId != 'ALL' && c.sourceId != _selectedSourceId) continue;
        counts['ALL'] = (counts['ALL'] ?? 0) + 1;
        if (_isChannelPinned(c)) {
          counts['PINNED'] = (counts['PINNED'] ?? 0) + 1;
        }
        if (counts.containsKey(c.category)) {
          counts[c.category] = (counts[c.category] ?? 0) + 1;
        }
      }
      _lastCatCountKey = key;
      _cachedCategoryCounts = counts;
    }
    return _cachedCategoryCounts[categoryId] ?? 0;
  }

  String _getCategoryTitle(String categoryId) {
    for (final item in kIptvCategories) {
      if (item.id == categoryId) return item.title;
    }
    return 'Bóng đá';
  }

  List<String> _getAvailableGroups() {
    final currentKey = '$_selectedSourceId|$_selectedCategory|$_dataVersion';
    if (_lastGroupsKey == currentKey && _cachedGroups != null) {
      return _cachedGroups!;
    }

    final Set<String> groups = {};
    for (final c in _allChannels) {
      if (_selectedSourceId != 'ALL' && c.sourceId != _selectedSourceId) continue;

      if (_selectedCategory == 'PINNED') {
        if (!_isChannelPinned(c)) continue;
      } else if (_selectedCategory != 'ALL') {
        if (c.category != _selectedCategory) continue;
      }

      if (c.group.isNotEmpty) {
        groups.add(c.group);
      }
    }
    final sorted = groups.toList()..sort();
    final res = ['ALL', if (_selectedCategory != 'PINNED') '⭐ Yêu Thích', ...sorted];
    _lastGroupsKey = currentKey;
    _cachedGroups = res;
    return res;
  }

  List<IptvChannelModel> _getFilteredChannels() {
    final currentKey = '$_selectedSourceId|$_selectedCategory|$_selectedGroup|$_searchQuery|$_dataVersion|$_minuteBucket';
    if (_lastFilterKey == currentKey && _cachedFilteredChannels != null) {
      return _cachedFilteredChannels!;
    }

    final list = _allChannels.where((c) {
      // 1. Source / Playlist filter
      if (_selectedSourceId != 'ALL' && c.sourceId != _selectedSourceId) {
        return false;
      }

      // 2. Category filter
      if (_selectedCategory == 'PINNED') {
        if (!_isChannelPinned(c)) return false;
      } else if (_selectedCategory != 'ALL') {
        if (c.category != _selectedCategory) return false;
      }

      // 3. Group filter
      if (_selectedGroup == '⭐ Yêu Thích') {
        if (!_isChannelPinned(c)) return false;
      } else if (_selectedGroup != 'ALL') {
        if (c.group != _selectedGroup) return false;
      }

      // 4. Search query filter
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final nameMatch = c.name.toLowerCase().contains(q) || c.cleanTitle.toLowerCase().contains(q);
        final groupMatch = c.group.toLowerCase().contains(q);
        final sourceMatch = c.sourceName.toLowerCase().contains(q);
        if (!nameMatch && !groupMatch && !sourceMatch) return false;
      }

      return true;
    }).toList();

    // 5. Smart chronological & status sorting
    list.sort((a, b) {
      // 1. Pinned channels first
      final aPinned = _isChannelPinned(a);
      final bPinned = _isChannelPinned(b);
      if (aPinned && !bPinned) return -1;
      if (!aPinned && bPinned) return 1;

      // 2. In ALL tab, FOOTBALL (1) ALWAYS first, then OTHER_SPORTS (2), then FIXED_TV (3)
      if (_selectedCategory == 'ALL') {
        const catWeight = {'FOOTBALL': 1, 'OTHER_SPORTS': 2, 'FIXED_TV': 3};
        final wA = catWeight[a.category] ?? 3;
        final wB = catWeight[b.category] ?? 3;
        if (wA != wB) return wA.compareTo(wB);
      }

      // 3. For sports matches (FOOTBALL / OTHER_SPORTS):
      // ĐẶT CÁC TRẬN ĐÃ KẾT THÚC (> 100-115' / diễn ra 2 tiếng) XUỐNG DƯỚI CÙNG!
      final bool aIsSport = a.category == 'FOOTBALL' || a.category == 'OTHER_SPORTS';
      final bool bIsSport = b.category == 'FOOTBALL' || b.category == 'OTHER_SPORTS';
      if (aIsSport && bIsSport) {
        if (!a.isFinishedMatch && b.isFinishedMatch) return -1;
        if (a.isFinishedMatch && !b.isFinishedMatch) return 1;
      }

      // 4. For FOOTBALL: Nhóm Tâm Điểm & Giải Đấu Hàng Đầu (priorityLevel 1 & 2) LÊN TRÊN HẾT
      if (a.category == 'FOOTBALL' && b.category == 'FOOTBALL') {
        if (a.priorityLevel != b.priorityLevel) {
          return a.priorityLevel.compareTo(b.priorityLevel);
        }
      }

      // 5. Trong cùng nhóm ưu tiên: Trận đang trực tiếp diễn ra (trong 90') xếp trước
      if (aIsSport && bIsSport) {
        if (a.isOngoingNow && !b.isOngoingNow) return -1;
        if (!a.isOngoingNow && b.isOngoingNow) return 1;
      }

      // 6. Within the category, Live matches first
      if (a.isLive && !b.isLive) return -1;
      if (!a.isLive && b.isLive) return 1;

      // Chronological match timestamp
      if (a.matchTimestamp > 0 && b.matchTimestamp > 0) {
        if (a.matchTimestamp != b.matchTimestamp) return a.matchTimestamp.compareTo(b.matchTimestamp);
      } else if (a.matchTimestamp > 0 && b.matchTimestamp == 0) {
        return -1;
      } else if (a.matchTimestamp == 0 && b.matchTimestamp > 0) {
        return 1;
      }

      return a.name.compareTo(b.name);
    });

    _lastFilterKey = currentKey;
    _cachedFilteredChannels = list;
    return list;
  }

  void _showSourceSelectionDialog(List<IptvSourceModel> sources) {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF334155), width: 1.5),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0284C7).withOpacity(0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.playlist_play_rounded, color: Color(0xFF38BDF8), size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Chọn Nguồn Playlist IPTV',
                  style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(dialogCtx).height * 0.65,
            ),
            child: SizedBox(
              width: 440,
              child: ListView.separated(
                itemCount: sources.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (ctx, index) {
                final source = sources[index];
                final isSelected = _selectedSourceId == source.id;
                final isDead = source.isError || (source.count == 0 && source.id != 'ALL');

                return TvFocusableCard(
                  onTap: () {
                    setState(() {
                      _selectedSourceId = source.id;
                      _selectedGroup = 'ALL';

                      // Nếu nguồn được chọn có kênh, nhưng không có kênh nào thuộc danh mục hiện tại -> tự động chuyển sang tab phù hợp
                      if (source.id != 'ALL') {
                        final sourceChannels = _allChannels.where((c) => c.sourceId == source.id).toList();
                        if (sourceChannels.isNotEmpty) {
                          final countInCurrent = sourceChannels.where((c) {
                            if (_selectedCategory == 'PINNED') return _isChannelPinned(c);
                            if (_selectedCategory == 'ALL') return true;
                            return c.category == _selectedCategory;
                          }).length;

                          if (countInCurrent == 0) {
                            final hasFixedTv = sourceChannels.any((c) => c.category == 'FIXED_TV');
                            final hasFootball = sourceChannels.any((c) => c.category == 'FOOTBALL');
                            if (hasFixedTv && !hasFootball) {
                              _selectedCategory = 'FIXED_TV';
                            } else {
                              _selectedCategory = 'ALL';
                            }
                          }
                        }
                      }
                    });
                    Navigator.of(dialogCtx).pop();

                    if (isDead) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Nguồn "${source.name}" hiện không có kênh nào hoạt động (Link lỗi 404 hoặc đã hết hạn).'),
                          backgroundColor: Colors.redAccent.shade700,
                          duration: const Duration(seconds: 4),
                        ),
                      );
                    }
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? const Color(0xFF0284C7).withOpacity(0.25)
                          : (isDead ? Colors.red.withOpacity(0.08) : const Color(0xFF0F172A)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected
                            ? const Color(0xFF38BDF8)
                            : (isDead ? Colors.redAccent.withOpacity(0.4) : const Color(0xFF334155)),
                        width: isSelected ? 1.5 : 1.0,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          isSelected
                              ? Icons.radio_button_checked_rounded
                              : (isDead ? Icons.error_outline_rounded : Icons.radio_button_off_rounded),
                          color: isSelected
                              ? const Color(0xFF38BDF8)
                              : (isDead ? Colors.redAccent : Colors.white38),
                          size: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                source.name,
                                style: TextStyle(
                                  color: isSelected ? Colors.white : (isDead ? Colors.white70 : Colors.white70),
                                  fontSize: 13,
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                ),
                              ),
                              if (isDead)
                                const Padding(
                                  padding: EdgeInsets.only(top: 2),
                                  child: Text(
                                    'Link không phản hồi (404 / Hết hạn)',
                                    style: TextStyle(color: Colors.redAccent, fontSize: 10, fontWeight: FontWeight.w500),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: isDead ? Colors.red.withOpacity(0.2) : const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: isDead ? Colors.redAccent.withOpacity(0.5) : const Color(0xFF334155),
                            ),
                          ),
                          child: Text(
                            isDead ? '0 kênh' : '${source.count} kênh',
                            style: TextStyle(
                              color: isDead ? Colors.redAccent : const Color(0xFF38BDF8),
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Đóng', style: TextStyle(color: Colors.white60)),
            ),
          ],
        );
      },
    );
  }

  void _playChannel(IptvChannelModel channel, List<IptvChannelModel> currentList) {
    if (channel.url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Kênh này hiện không có đường dẫn phát.'),
          backgroundColor: Colors.amber,
        ),
      );
      return;
    }

    final primary = channel.toStreamChannel(baseUrl: widget.apiService.baseUrl);

    // Giới hạn tối đa 60 kênh lân cận truyền vào VideoPlayerScreen để tránh OOM/đơ TV khi list có 500–2000 kênh
    const int maxPlayerChannels = 60;
    List<IptvChannelModel> nearby;
    if (currentList.length <= maxPlayerChannels) {
      nearby = currentList;
    } else {
      final sameGroup = channel.group.isNotEmpty
          ? currentList.where((c) => c.group == channel.group).toList()
          : const <IptvChannelModel>[];
      final pool = (sameGroup.length >= 6 && sameGroup.any((c) => c.id == channel.id))
          ? sameGroup
          : currentList;
      if (pool.length <= maxPlayerChannels) {
        nearby = pool;
      } else {
        final idx = pool.indexWhere((c) => c.id == channel.id);
        final center = idx < 0 ? 0 : idx;
        int start = center - (maxPlayerChannels ~/ 2);
        if (start < 0) start = 0;
        int end = start + maxPlayerChannels;
        if (end > pool.length) {
          end = pool.length;
          start = (end - maxPlayerChannels).clamp(0, pool.length);
        }
        nearby = pool.sublist(start, end);
      }
    }

    final availableChannels = nearby
        .map((c) => c.toStreamChannel(baseUrl: widget.apiService.baseUrl))
        .toList(growable: false);

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(
          streamUrl: primary.url,
          title: channel.name,
          subtitle: channel.group,
          headers: primary.headers,
          availableChannels: availableChannels,
          isLive: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(color: Color(0xFF38BDF8)),
            SizedBox(height: 16),
            Text(
              'Đang tải danh sách kênh truyền hình...',
              style: TextStyle(color: Colors.white70, fontSize: 14),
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
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 54),
              const SizedBox(height: 14),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 20),
              TvFocusableCard(
                autoFocus: true,
                onTap: () => _loadChannels(forceRefresh: true),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  color: const Color(0xFF0284C7),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.refresh_rounded, color: Colors.white, size: 18),
                      SizedBox(width: 8),
                      Text(
                        'Thử lại',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final sources = _getAvailableSources();
    final currentSource = sources.firstWhere(
      (s) => s.id == _selectedSourceId,
      orElse: () => sources.first,
    );
    final filteredChannels = _getFilteredChannels();
    final groups = _getAvailableGroups();

    return LayoutBuilder(
      builder: (context, constraints) {
        final bool showSidebar = constraints.maxWidth >= 700;
        final bool isLargeScreen = constraints.maxWidth >= 1100;
        final bool isMediumScreen = constraints.maxWidth >= 850 && constraints.maxWidth < 1100;

        int crossAxisCount = 2;
        if (isLargeScreen) {
          crossAxisCount = 4;
        } else if (isMediumScreen) {
          crossAxisCount = 3;
        }

        return Container(
          color: const Color(0xFF0F0F0F),
          child: showSidebar
              ? Row(
                  children: [
                    // LEFT SIDEBAR (Category, Source, Groups)
                    _buildLeftSidebar(sources, groups),

                    // RIGHT MAIN CONTENT (Header & Full Height Channel Grid)
                    Expanded(
                      child: _buildMainContent(filteredChannels, crossAxisCount, isLargeScreen),
                    ),
                  ],
                )
              : _buildMobileContent(sources, groups, filteredChannels, crossAxisCount),
        );
      },
    );
  }

  Widget _buildLeftSidebar(List<IptvSourceModel> sources, List<String> groups) {
    return Container(
      width: 250,
      decoration: const BoxDecoration(
        color: Color(0xFF0B1322),
        border: Border(right: BorderSide(color: Color(0xFF1E293B), width: 1.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Sidebar Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withOpacity(0.2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
                  ),
                  child: const Icon(Icons.live_tv_rounded, color: Color(0xFF38BDF8), size: 20),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'TRUYỀN HÌNH',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                      Text(
                        'IPTV & Thể Thao',
                        style: TextStyle(
                          color: Color(0xFF38BDF8),
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const Divider(color: Color(0xFF1E293B), height: 1, thickness: 1),

          // Sidebar Navigation List
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              children: [
                const Padding(
                  padding: EdgeInsets.only(left: 6, bottom: 8),
                  child: Text(
                    'MÔN THỂ THAO & PHÂN LOẠI',
                    style: TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),

                // Categories
                ...kIptvCategories.map((cat) {
                  final isSelected = _selectedCategory == cat.id;
                  final count = _getCategoryCount(cat.id);

                  Color activeColor = const Color(0xFF0284C7);
                  Color activeBorder = const Color(0xFF38BDF8);
                  Color countBadgeBg = const Color(0xFF075985);

                  if (cat.id == 'FOOTBALL') {
                    activeColor = const Color(0xFF059669);
                    activeBorder = const Color(0xFF34D399);
                    countBadgeBg = const Color(0xFF064E3B);
                  } else if (cat.id == 'OTHER_SPORTS') {
                    activeColor = const Color(0xFF7C3AED);
                    activeBorder = const Color(0xFFA78BFA);
                    countBadgeBg = const Color(0xFF4C1D95);
                  } else if (cat.id == 'PINNED') {
                    activeColor = const Color(0xFFD97706);
                    activeBorder = const Color(0xFFF59E0B);
                    countBadgeBg = const Color(0xFF78350F);
                  } else if (cat.id == 'ALL') {
                    activeColor = const Color(0xFF334155);
                    activeBorder = const Color(0xFF64748B);
                    countBadgeBg = const Color(0xFF1E293B);
                  }

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: TvFocusableCard(
                      onTap: () {
                        setState(() {
                          _selectedCategory = cat.id;
                          _selectedGroup = 'ALL';
                        });
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: isSelected ? activeColor : const Color(0xFF161E2E),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected ? activeBorder : const Color(0xFF1E293B),
                            width: isSelected ? 1.5 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              cat.icon,
                              size: 18,
                              color: isSelected ? Colors.white : Colors.white60,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                cat.title,
                                style: TextStyle(
                                  color: isSelected ? Colors.white : Colors.white70,
                                  fontSize: 12,
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: isSelected ? countBadgeBg : const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isSelected ? activeBorder.withOpacity(0.5) : const Color(0xFF334155),
                                  width: 0.6,
                                ),
                              ),
                              child: Text(
                                '$count',
                                style: TextStyle(
                                  color: isSelected ? Colors.white : Colors.white54,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),

                const SizedBox(height: 12),
                const Padding(
                  padding: EdgeInsets.only(left: 6, bottom: 8),
                  child: Text(
                    'NGUỒN PLAYLIST',
                    style: TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),

                TvFocusableCard(
                  onTap: () => _showSourceSelectionDialog(sources),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: _selectedSourceId != 'ALL'
                          ? const Color(0xFF0284C7).withOpacity(0.2)
                          : const Color(0xFF161E2E),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _selectedSourceId != 'ALL' ? const Color(0xFF38BDF8) : const Color(0xFF1E293B),
                        width: 1.0,
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.playlist_play_rounded, size: 18, color: Color(0xFF38BDF8)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            sources.firstWhere((s) => s.id == _selectedSourceId, orElse: () => sources.first).name,
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Icon(Icons.arrow_drop_down_rounded, color: Colors.white60, size: 20),
                      ],
                    ),
                  ),
                ),

                if (groups.length > 2) ...[
                  const SizedBox(height: 14),
                  const Padding(
                    padding: EdgeInsets.only(left: 6, bottom: 8),
                    child: Text(
                      'NHÓM ĐÀI / GIẢI ĐẤU',
                      style: TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 9.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  ...groups.map((group) {
                    final isSelected = _selectedGroup == group;
                    final isFav = group == '⭐ Yêu Thích';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: TvFocusableCard(
                        onTap: () {
                          setState(() {
                            _selectedGroup = group;
                          });
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? (isFav ? const Color(0xFFD97706) : const Color(0xFF0284C7))
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSelected
                                  ? (isFav ? const Color(0xFFF59E0B) : const Color(0xFF38BDF8))
                                  : Colors.transparent,
                              width: 1.0,
                            ),
                          ),
                          child: Text(
                            group == 'ALL' ? 'Tất cả nhóm' : group,
                            style: TextStyle(
                              color: isSelected ? Colors.white : Colors.white60,
                              fontSize: 11,
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMainContent(List<IptvChannelModel> filteredChannels, int crossAxisCount, bool isLargeScreen) {
    return Column(
      children: [
        // Top Toolbar
        Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0xFF1E293B), width: 1.2)),
          ),
          child: Row(
            children: [
              Text(
                _getCategoryTitle(_selectedCategory),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF0284C7).withOpacity(0.2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.5)),
                ),
                child: Text(
                  '${filteredChannels.length} / ${_allChannels.length} kênh',
                  style: const TextStyle(
                    color: Color(0xFF38BDF8),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),

              const Spacer(),

              // Search bar with TV D-Pad Protection (Browse Mode vs Input Mode)
              SizedBox(
                width: 250,
                height: 38,
                child: _isSearchActive
                    ? Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF0284C7).withOpacity(0.18),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF38BDF8), width: 2.0),
                        ),
                        child: TextField(
                          focusNode: _searchTextFieldFocusNode,
                          controller: _searchController,
                          autofocus: true,
                          textInputAction: TextInputAction.search,
                          style: const TextStyle(color: Colors.white, fontSize: 12),
                          onSubmitted: (_) {
                            setState(() {
                              _isSearchActive = false;
                            });
                            _searchTextFieldFocusNode.unfocus();
                            _firstChannelCardFocusNode.requestFocus();
                          },
                          decoration: InputDecoration(
                            hintText: 'Nhập tên kênh...',
                            hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                            prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 16),
                            suffixIcon: IconButton(
                              icon: const Icon(Icons.check_circle_rounded, color: Color(0xFF38BDF8), size: 16),
                              onPressed: () {
                                setState(() {
                                  _isSearchActive = false;
                                });
                                _searchTextFieldFocusNode.unfocus();
                                _firstChannelCardFocusNode.requestFocus();
                              },
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                          onChanged: (val) {
                            setState(() {
                              _searchQuery = val.trim();
                            });
                          },
                        ),
                      )
                    : TvFocusableCard(
                        focusNode: _searchCardFocusNode,
                        borderRadius: BorderRadius.circular(8),
                        onTap: () {
                          setState(() {
                            _isSearchActive = true;
                          });
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            _searchTextFieldFocusNode.requestFocus();
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: _isSearchCardFocused
                                ? const Color(0xFF0284C7).withOpacity(0.18)
                                : const Color(0xFF161E2E),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _isSearchCardFocused ? const Color(0xFF38BDF8) : const Color(0xFF334155),
                              width: _isSearchCardFocused ? 2.0 : 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.search_rounded,
                                color: _isSearchCardFocused ? const Color(0xFF38BDF8) : Colors.white54,
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _searchQuery.isNotEmpty ? _searchQuery : 'Tìm kiếm kênh...',
                                  style: TextStyle(
                                    color: _searchQuery.isNotEmpty ? Colors.white : Colors.white38,
                                    fontSize: 12,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (_searchQuery.isEmpty && _isSearchCardFocused)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF38BDF8).withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Text(
                                    'Bấm OK',
                                    style: TextStyle(color: Color(0xFF38BDF8), fontSize: 9, fontWeight: FontWeight.bold),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
              ),
              if (_searchQuery.isNotEmpty && !_isSearchActive) ...[
                const SizedBox(width: 6),
                TvFocusableCard(
                  onTap: () {
                    setState(() {
                      _searchController.clear();
                      _searchQuery = '';
                    });
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.redAccent.withOpacity(0.5)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.clear_rounded, color: Colors.redAccent, size: 16),
                        SizedBox(width: 4),
                        Text('Xóa lọc', style: TextStyle(color: Colors.redAccent, fontSize: 11, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 10),

              // Refresh Button
              TvFocusableCard(
                focusNode: _refreshButtonFocusNode,
                onTap: _isRefreshing
                    ? () {}
                    : () {
                        _loadChannels(forceRefresh: true, triggerServerFetch: true);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Đang làm mới danh sách kênh từ nguồn phát...'),
                            backgroundColor: Color(0xFF0284C7),
                            duration: Duration(seconds: 2),
                          ),
                        );
                      },
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _isRefreshing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF38BDF8),
                              ),
                            )
                          : const Icon(Icons.rotate_right_rounded, color: Color(0xFF38BDF8), size: 18),
                      const SizedBox(width: 6),
                      const Text(
                        'Làm mới',
                        style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        // Channels Grid (Full height!)
        Expanded(
          child: filteredChannels.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.tv_off_rounded, color: Colors.white24, size: 56),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          _searchQuery.isNotEmpty
                              ? 'Không tìm thấy kênh nào khớp với "$_searchQuery"'
                              : (_selectedSourceId != 'ALL' && _allChannels.where((c) => c.sourceId == _selectedSourceId).isEmpty)
                                  ? 'Nguồn này hiện có 0 kênh khả dụng (Link lỗi hoặc đã hết hạn).'
                                  : 'Không có kênh nào trong mục ${_getCategoryTitle(_selectedCategory)}.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white60, fontSize: 13),
                        ),
                      ),
                      if (_selectedSourceId != 'ALL') ...[
                        const SizedBox(height: 14),
                        TvFocusableCard(
                          onTap: () {
                            setState(() {
                              _selectedSourceId = 'ALL';
                              _selectedCategory = 'ALL';
                              _selectedGroup = 'ALL';
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0284C7).withOpacity(0.25),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF38BDF8)),
                            ),
                            child: const Text('Xem tất cả các nguồn', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 13, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              : _buildTieredChannelGrid(filteredChannels, crossAxisCount),
        ),
      ],
    );
  }

  Widget _buildMobileContent(List<IptvSourceModel> sources, List<String> groups, List<IptvChannelModel> filteredChannels, int crossAxisCount) {
    return Column(
      children: [
        // Mobile Top Bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0xFF1E293B), width: 1.2)),
          ),
          child: Row(
            children: [
              const Icon(Icons.live_tv_rounded, color: Color(0xFF38BDF8), size: 20),
              const SizedBox(width: 8),
              const Text(
                'Truyền Hình',
                style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              TvFocusableCard(
                onTap: () => _showSourceSelectionDialog(sources),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  color: const Color(0xFF1E293B),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.playlist_play_rounded, color: Color(0xFF38BDF8), size: 16),
                      const SizedBox(width: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(
                          _selectedSourceId == 'ALL'
                              ? 'Nguồn'
                              : sources.firstWhere((s) => s.id == _selectedSourceId, orElse: () => sources.first).name,
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        // Mobile Search Bar (để tìm kênh dễ dàng trên iPhone / Android Phone)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF1A1A1A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              children: [
                const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: const InputDecoration(
                      hintText: 'Tìm kênh VTV, K+, bóng đá...',
                      hintStyle: TextStyle(color: Colors.white38, fontSize: 12),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onChanged: (val) => setState(() => _searchQuery = val.trim()),
                  ),
                ),
                if (_searchQuery.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                    },
                    child: const Icon(Icons.close_rounded, color: Colors.white54, size: 18),
                  ),
              ],
            ),
          ),
        ),

        // Horizontal Category Tabs
        _buildCategoryPills(),
        _buildGroupPills(groups),

        // Grid
        Expanded(
          child: filteredChannels.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.tv_off_rounded, color: Colors.white24, size: 48),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          _searchQuery.isNotEmpty
                              ? 'Không tìm thấy kênh nào khớp với "$_searchQuery"'
                              : (_selectedSourceId != 'ALL' && _allChannels.where((c) => c.sourceId == _selectedSourceId).isEmpty)
                                  ? 'Nguồn này hiện có 0 kênh khả dụng (Link lỗi hoặc đã hết hạn).'
                                  : 'Không có kênh nào trong mục ${_getCategoryTitle(_selectedCategory)}.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white60, fontSize: 13),
                        ),
                      ),
                      if (_selectedSourceId != 'ALL') ...[
                        const SizedBox(height: 12),
                        TvFocusableCard(
                          onTap: () {
                            setState(() {
                              _selectedSourceId = 'ALL';
                              _selectedCategory = 'ALL';
                              _selectedGroup = 'ALL';
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0284C7).withOpacity(0.25),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF38BDF8)),
                            ),
                            child: const Text('Xem tất cả các nguồn', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              : _buildTieredChannelGrid(filteredChannels, crossAxisCount),
        ),
      ],
    );
  }

  Widget _buildCategoryPills() {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: kIptvCategories.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final cat = kIptvCategories[index];
          final isSelected = _selectedCategory == cat.id;
          final count = _getCategoryCount(cat.id);

          Color activeColor = const Color(0xFF0284C7);
          Color activeBorder = const Color(0xFF38BDF8);
          Color countBadgeBg = const Color(0xFF075985);

          if (cat.id == 'FOOTBALL') {
            activeColor = const Color(0xFF059669);
            activeBorder = const Color(0xFF34D399);
            countBadgeBg = const Color(0xFF064E3B);
          } else if (cat.id == 'OTHER_SPORTS') {
            activeColor = const Color(0xFF7C3AED);
            activeBorder = const Color(0xFFA78BFA);
            countBadgeBg = const Color(0xFF4C1D95);
          } else if (cat.id == 'PINNED') {
            activeColor = const Color(0xFFD97706);
            activeBorder = const Color(0xFFF59E0B);
            countBadgeBg = const Color(0xFF78350F);
          } else if (cat.id == 'ALL') {
            activeColor = const Color(0xFF334155);
            activeBorder = const Color(0xFF64748B);
            countBadgeBg = const Color(0xFF1E293B);
          }

          return TvFocusableCard(
            onTap: () {
              setState(() {
                _selectedCategory = cat.id;
                _selectedGroup = 'ALL';
              });
            },
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: isSelected ? activeColor : const Color(0xFF161E2E),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isSelected ? activeBorder : const Color(0xFF1E293B),
                  width: isSelected ? 1.4 : 1.0,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    cat.icon,
                    size: 16,
                    color: isSelected ? Colors.white : Colors.white60,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    cat.title,
                    style: TextStyle(
                      color: isSelected ? Colors.white : Colors.white70,
                      fontSize: 12,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: isSelected ? countBadgeBg : const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected ? activeBorder.withOpacity(0.4) : const Color(0xFF334155),
                        width: 0.6,
                      ),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        color: isSelected ? Colors.white : Colors.white54,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildGroupPills(List<String> groups) {
    if (groups.length <= 2) return const SizedBox.shrink();

    return Container(
      height: 40,
      padding: const EdgeInsets.only(bottom: 6),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: groups.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final group = groups[index];
          final isSelected = _selectedGroup == group;
          final isFav = group == '⭐ Yêu Thích';

          return TvFocusableCard(
            onTap: () {
              setState(() {
                _selectedGroup = group;
              });
            },
            borderRadius: BorderRadius.circular(6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: isSelected
                    ? (isFav ? const Color(0xFFD97706) : const Color(0xFF0284C7))
                    : const Color(0xFF1E293B).withOpacity(0.6),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: isSelected
                      ? (isFav ? const Color(0xFFF59E0B) : const Color(0xFF38BDF8))
                      : const Color(0xFF334155),
                  width: isSelected ? 1.2 : 0.8,
                ),
              ),
              child: Center(
                child: Text(
                  group == 'ALL' ? 'Tất cả nhóm' : group,
                  style: TextStyle(
                    color: isSelected ? Colors.white : Colors.white60,
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Builds a channel grid that splits FOOTBALL into Area 0 (Ongoing in 90'), Area 1 (Famous/VN), Area 2 (Other), Area 3 (Finished)
  Widget _buildTieredChannelGrid(List<IptvChannelModel> channels, int crossAxisCount) {
    final bool isFootballTab = _selectedCategory == 'FOOTBALL';

    // For non-FOOTBALL tabs, render a simple flat grid
    if (!isFootballTab) {
      return GridView.builder(
        padding: const EdgeInsets.all(14),
        addAutomaticKeepAlives: true,
        addRepaintBoundaries: true,
        cacheExtent: 350,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          mainAxisExtent: 175,
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
        ),
        itemCount: channels.length,
        itemBuilder: (context, index) {
          return _buildChannelCard(
            channels[index],
            channels,
            focusNode: index == 0 ? _firstChannelCardFocusNode : null,
          );
        },
      );
    }

    // FOOTBALL tab: Cache 4 tiers keyed by filter/minute/version so scroll/focus doesn't re-filter & re-sort every frame
    final tiersKey = '$_lastFilterKey|${channels.length}';
    if (_lastTiersKey != tiersKey) {
      final majorList = channels
          .where((c) => !c.isFinishedMatch && (c.priorityLevel <= 2 || c.isFamous || c.isVietnam || c.isHot || c.isPremierLeagueOrC1))
          .toList();
      majorList.sort((a, b) {
        // 0. Kênh ghim luôn lên đầu
        final aPinned = _isChannelPinned(a);
        final bPinned = _isChannelPinned(b);
        if (aPinned != bPinned) return aPinned ? -1 : 1;

        // 1. Ưu tiên giải Ngoại Hạng Anh & Cúp C1 lên vị trí đầu tiên trong mục tâm điểm
        final aPlC1 = a.isPremierLeagueOrC1;
        final bPlC1 = b.isPremierLeagueOrC1;
        if (aPlC1 != bPlC1) return aPlC1 ? -1 : 1;

        // 2. Bảo toàn priorityLevel (MU/VN/Tâm điểm)
        if (a.priorityLevel != b.priorityLevel) {
          return a.priorityLevel.compareTo(b.priorityLevel);
        }

        // 3. Trong cùng nhóm, ưu tiên các trận đang trực tiếp diễn ra (ongoing)
        if (a.isOngoingNow != b.isOngoingNow) {
          return a.isOngoingNow ? -1 : 1;
        }

        // 4. Sắp xếp theo mốc thời gian thi đấu (đẩy timestamp == 0 xuống cuối)
        if (a.matchTimestamp > 0 && b.matchTimestamp > 0) {
          if (a.matchTimestamp != b.matchTimestamp) return a.matchTimestamp.compareTo(b.matchTimestamp);
        } else if (a.matchTimestamp > 0 && b.matchTimestamp == 0) {
          return -1;
        } else if (a.matchTimestamp == 0 && b.matchTimestamp > 0) {
          return 1;
        }
        return a.name.compareTo(b.name);
      });

      _tierMajor = majorList;
      _tierOtherOngoing = channels
          .where((c) => c.isOngoingNow && !c.isFinishedMatch && c.priorityLevel > 2 && !c.isFamous && !c.isVietnam && !c.isHot && !c.isPremierLeagueOrC1)
          .toList();
      _tierOtherUpcoming = channels
          .where((c) => !c.isOngoingNow && !c.isFinishedMatch && c.priorityLevel > 2 && !c.isFamous && !c.isVietnam && !c.isHot && !c.isPremierLeagueOrC1)
          .toList();
      _tierFinished = channels.where((c) => c.isFinishedMatch).toList();
      _tierVisualOrdered = <IptvChannelModel>[..._tierMajor, ..._tierOtherOngoing, ..._tierOtherUpcoming, ..._tierFinished];
      _lastTiersKey = tiersKey;
    }

    final major = _tierMajor;
    final otherOngoing = _tierOtherOngoing;
    final otherUpcoming = _tierOtherUpcoming;
    final finished = _tierFinished;
    final visualOrdered = _tierVisualOrdered;

    return CustomScrollView(
      cacheExtent: 350,
      slivers: [
        // Area 1: ⭐ Tâm Điểm & Giải Đấu Hàng Đầu (Lên đầu tiên)
        if (major.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  const Text('⭐', style: TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                  Text(
                    'Tâm Điểm & Giải Đấu Hàng Đầu',
                    style: TextStyle(
                      color: Colors.amber.shade300,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.amber.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amber.withOpacity(0.4), width: 0.8),
                    ),
                    child: Text(
                      '${major.length}',
                      style: TextStyle(color: Colors.amber.shade300, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                mainAxisExtent: 175,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _buildChannelCard(
                  major[index],
                  visualOrdered,
                  focusNode: index == 0 ? _firstChannelCardFocusNode : null,
                ),
                childCount: major.length,
                addAutomaticKeepAlives: true,
                addRepaintBoundaries: true,
              ),
            ),
          ),
        ],

        // Area 2: 🔴 Đang Diễn Ra (Trong 90') - Dưới nhóm tâm điểm
        if (otherOngoing.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: const BoxDecoration(
                      color: Color(0xFFEF4444),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    '🔴 Đang Diễn Ra',
                    style: TextStyle(
                      color: Color(0xFFEF4444),
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.4), width: 0.8),
                    ),
                    child: Text(
                      '${otherOngoing.length}',
                      style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                mainAxisExtent: 175,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _buildChannelCard(
                  otherOngoing[index],
                  visualOrdered,
                  focusNode: (major.isEmpty && index == 0) ? _firstChannelCardFocusNode : null,
                ),
                childCount: otherOngoing.length,
                addAutomaticKeepAlives: true,
                addRepaintBoundaries: true,
              ),
            ),
          ),
        ],

        // Area 3: Other matches (Sắp diễn ra)
        if (otherUpcoming.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  const Text('🌐', style: TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                  const Text(
                    'Các Trận Đấu & Giải Đấu Khác',
                    style: TextStyle(
                      color: Colors.white54,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${otherUpcoming.length}',
                      style: const TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                mainAxisExtent: 175,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _buildChannelCard(
                  otherUpcoming[index],
                  visualOrdered,
                  focusNode: (major.isEmpty && otherOngoing.isEmpty && index == 0) ? _firstChannelCardFocusNode : null,
                ),
                childCount: otherUpcoming.length,
                addAutomaticKeepAlives: true,
                addRepaintBoundaries: true,
              ),
            ),
          ),
        ],

        // Area 3: Finished matches (đặt ở cuối cùng)
        if (finished.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  const Text('🏁', style: TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                  const Text(
                    'Trận Đấu Đã Kết Thúc',
                    style: TextStyle(
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.06),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${finished.length}',
                      style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                mainAxisExtent: 175,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _buildChannelCard(
                  finished[index],
                  visualOrdered,
                  focusNode: (major.isEmpty && otherOngoing.isEmpty && otherUpcoming.isEmpty && index == 0)
                      ? _firstChannelCardFocusNode
                      : null,
                ),
                childCount: finished.length,
                addAutomaticKeepAlives: true,
                addRepaintBoundaries: true,
              ),
            ),
          ),
        ],

        // Bottom padding
        const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
      ],
    );
  }

  Widget _buildChannelCard(IptvChannelModel channel, List<IptvChannelModel> currentList, {FocusNode? focusNode}) {
    final bool pinned = _isChannelPinned(channel);
    Color focusBorder = const Color(0xFF38BDF8);
    Color cardBg = const Color(0xFF161E2E);
    Color borderColor = const Color(0xFF1E293B);

    if (channel.isOngoingNow) {
      focusBorder = const Color(0xFFF43F5E);
      cardBg = const Color(0xFF3F0B18).withOpacity(0.85);
      borderColor = const Color(0xFFE11D48);
    } else if (channel.isVietnam) {
      focusBorder = const Color(0xFFFDE047);
      cardBg = const Color(0xFF500724).withOpacity(0.7);
      borderColor = const Color(0xFFDC2626);
    } else if (pinned) {
      focusBorder = const Color(0xFFF59E0B);
      cardBg = const Color(0xFF1E293B).withOpacity(0.9);
      borderColor = const Color(0xFFF59E0B).withOpacity(0.5);
    } else if (channel.isFamous) {
      focusBorder = const Color(0xFF38BDF8);
      cardBg = const Color(0xFF0F1A33);
      borderColor = const Color(0xFF3B82F6).withOpacity(0.25);
    } else if (channel.isFinishedMatch) {
      focusBorder = const Color(0xFF64748B);
      cardBg = const Color(0xFF0F172A).withOpacity(0.6);
      borderColor = const Color(0xFF1E293B);
    }

    return TvFocusableCard(
      focusNode: focusNode,
      onTap: () => _playChannel(channel, currentList),
      onLongPress: () => _toggleLocalPin(channel),
      focusBorderColor: focusBorder,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: borderColor,
            width: 1.0,
          ),
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Top Row: Badges (Pinned, Time, Live, Category)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (pinned)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withOpacity(0.2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 12),
                        SizedBox(width: 2),
                        Text(
                          'GHIM',
                          style: TextStyle(
                            color: Color(0xFFF59E0B),
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (channel.displayTime.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withOpacity(0.2),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3), width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.access_time_rounded, color: Color(0xFF38BDF8), size: 9),
                        const SizedBox(width: 3),
                        Text(
                          channel.displayTime,
                          style: const TextStyle(
                            color: Color(0xFF38BDF8),
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  const SizedBox(width: 12),

                if (channel.isOngoingNow)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withOpacity(0.25),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: const Color(0xFFEF4444), width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.circle, color: Color(0xFFEF4444), size: 6),
                        const SizedBox(width: 4),
                        Text(
                          'TRỰC TIẾP • ${channel.liveMinuteLabel}',
                          style: const TextStyle(
                            color: Color(0xFFEF4444),
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (channel.isFinishedMatch)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.06),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'HẾT GIỜ',
                      style: TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  )
                else if (channel.isLive)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.redAccent.withOpacity(0.4), width: 0.8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.circle, color: Colors.redAccent, size: 6),
                        SizedBox(width: 4),
                        Text(
                          'LIVE',
                          style: TextStyle(
                            color: Colors.redAccent,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (channel.category == 'OTHER_SPORTS')
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.purpleAccent.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Thể thao',
                      style: TextStyle(
                        color: Colors.purpleAccent,
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  )
                else if (channel.isFamous || channel.priorityLevel <= 2 || channel.isHot)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: Colors.amber.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.amber.withOpacity(0.4), width: 0.8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.star_rounded, color: Colors.amber, size: 10),
                        SizedBox(width: 2),
                        Text(
                          'TÂM ĐIỂM',
                          style: TextStyle(
                            color: Colors.amber,
                            fontSize: 8.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  const SizedBox(width: 12),
              ],
            ),

            const Spacer(),

            // Channel Logo (Optimized memory cache 64x64)
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF1E293B)),
              ),
              child: channel.logo.isNotEmpty
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: CachedNetworkImage(
                        imageUrl: channel.logo,
                        memCacheWidth: 80,
                        memCacheHeight: 80,
                        fadeInDuration: Duration.zero,
                        fadeOutDuration: Duration.zero,
                        fit: BoxFit.contain,
                        placeholder: (context, url) => const Center(
                          child: Icon(Icons.live_tv_rounded, color: Colors.white24, size: 24),
                        ),
                        errorWidget: (context, url, error) => Center(
                          child: Text(
                            channel.name.isNotEmpty ? channel.name[0].toUpperCase() : 'TV',
                            style: const TextStyle(
                              color: Color(0xFF38BDF8),
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                            ),
                          ),
                        ),
                      ),
                    )
                  : Center(
                      child: Text(
                        channel.name.isNotEmpty ? channel.name[0].toUpperCase() : 'TV',
                        style: const TextStyle(
                          color: Color(0xFF38BDF8),
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ),
            ),

            const Spacer(),

            // Channel Name (Clean title, 2 lines)
            Text(
              channel.displayTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 12,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 3),

            // Source & Group Label
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_selectedSourceId == 'ALL' && channel.sourceName.isNotEmpty) ...[
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0284C7).withOpacity(0.15),
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.3), width: 0.6),
                      ),
                      child: Text(
                        channel.sourceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF38BDF8),
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    channel.group,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white38,
                      fontSize: 10,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
