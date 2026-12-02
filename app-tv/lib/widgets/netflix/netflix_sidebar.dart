import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../tv_focusable_card.dart';

class NetflixSidebar extends StatefulWidget {
  final int selectedIndex;
  final List<Map<String, dynamic>>? menuItems;
  final ValueChanged<int> onTabSelected;
  final VoidCallback onSwitchToOldUI;
  final VoidCallback onProfilePressed;
  final VoidCallback? onSearchPressed;
  final VoidCallback? onRefresh;
  final VoidCallback? onCheckUpdate;
  final bool isRefreshing;
  final List<FocusNode>? focusNodes;
  final VoidCallback? onMoveToContent;

  const NetflixSidebar({
    super.key,
    required this.selectedIndex,
    this.menuItems,
    required this.onTabSelected,
    required this.onSwitchToOldUI,
    required this.onProfilePressed,
    this.onSearchPressed,
    this.onRefresh,
    this.onCheckUpdate,
    this.isRefreshing = false,
    this.focusNodes,
    this.onMoveToContent,
  });

  @override
  State<NetflixSidebar> createState() => _NetflixSidebarState();
}

class _NetflixSidebarState extends State<NetflixSidebar> {
  bool _isExpanded = false;
  bool _hasKeyboardFocus = false;

  static const List<Map<String, dynamic>> _defaultMenuItems = [
    {'icon': Icons.home_rounded, 'label': 'Trang chủ'},
    {'icon': Icons.sports_rounded, 'label': 'Tổng Hợp Bóng Đá'},
    {'icon': Icons.auto_awesome_rounded, 'label': 'Anime & Phim'},
    {'icon': Icons.live_tv_rounded, 'label': 'Truyền Hình (IPTV)'},
    {'icon': Icons.music_note_rounded, 'label': 'Nghe Nhạc'},
  ];

  List<Map<String, dynamic>> get _menuItems => widget.menuItems ?? _defaultMenuItems;
  int get _searchIdx => _menuItems.length;
  int get _refreshIdx => _menuItems.length + 1;
  int get _updateIdx => _menuItems.length + 2;
  int get _profileIdx => _menuItems.length + 3;

  FocusNode? _nodeAt(int index) {
    final nodes = widget.focusNodes;
    if (nodes == null || index < 0 || index >= nodes.length) return null;
    return nodes[index];
  }

  KeyEventResult _handleSidebarItemKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (index < _menuItems.length - 1) {
        _nodeAt(index + 1)?.requestFocus();
        return KeyEventResult.handled;
      } else if (index == _menuItems.length - 1) {
        _nodeAt(_searchIdx)?.requestFocus();
        return KeyEventResult.handled;
      } else if (index == _searchIdx) {
        _nodeAt(_refreshIdx)?.requestFocus();
        return KeyEventResult.handled;
      } else if (index == _refreshIdx) {
        _nodeAt(_updateIdx)?.requestFocus();
        return KeyEventResult.handled;
      } else if (index == _updateIdx) {
        _nodeAt(_profileIdx)?.requestFocus();
        return KeyEventResult.handled;
      } else if (index >= _profileIdx) {
        return KeyEventResult.handled;
      }
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (index > 0 && index < _menuItems.length) {
        _nodeAt(index - 1)?.requestFocus();
        return KeyEventResult.handled;
      } else if (index == 0) {
        return KeyEventResult.handled;
      } else if (index == _searchIdx) {
        _nodeAt(_menuItems.length - 1)?.requestFocus();
        return KeyEventResult.handled;
      } else if (index == _refreshIdx) {
        _nodeAt(_searchIdx)?.requestFocus();
        return KeyEventResult.handled;
      } else if (index == _updateIdx) {
        _nodeAt(_refreshIdx)?.requestFocus();
        return KeyEventResult.handled;
      } else if (index == _profileIdx) {
        _nodeAt(_updateIdx)?.requestFocus();
        return KeyEventResult.handled;
      }
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      if (index < _menuItems.length && index != widget.selectedIndex) {
        widget.onTabSelected(index);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onMoveToContent?.call();
      });
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  Widget _buildExpandingLabel({
    required Widget child,
    double width = 146,
    double leftPadding = 12,
  }) {
    if (!_isExpanded) return const SizedBox.shrink();
    return Expanded(
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: 0,
          maxWidth: width + leftPadding,
          child: Padding(
            padding: EdgeInsets.only(left: leftPadding),
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double itemHorizPad = _isExpanded ? 12 : 8;
    final double bottomHorizPad = _isExpanded ? 10 : 7;

    Widget buildMainColumn({required bool scrollable}) {
      final children = <Widget>[
        // 1. Logo Header
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                height: 34,
                child: Image.asset(
                  'assets/volpi_logo.png',
                  fit: BoxFit.contain,
                  cacheWidth: 68,
                  cacheHeight: 68,
                ),
              ),
              _buildExpandingLabel(
                width: 142,
                leftPadding: 12,
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'VOLPI MEDIA',
                      softWrap: false,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                    Text(
                      'NETFLIX CINEMA',
                      softWrap: false,
                      style: TextStyle(
                        color: Color(0xFFE50914),
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        const Divider(color: Color(0xFF262626), height: 1, thickness: 1),
        const SizedBox(height: 6),

        // 2. Navigation Items
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(
            children: [
              for (int idx = 0; idx < _menuItems.length; idx++) ...[
                if (idx > 0) const SizedBox(height: 4),
                Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: (node, event) => _handleSidebarItemKey(idx, event),
                  child: TvFocusableCard(
                    focusNode: (widget.focusNodes != null && idx < widget.focusNodes!.length)
                        ? widget.focusNodes![idx]
                        : null,
                    onTap: () {
                      widget.onTabSelected(idx);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) widget.onMoveToContent?.call();
                      });
                    },
                    borderRadius: BorderRadius.circular(8),
                    focusBorderColor: Colors.white,
                    scale: 1.0,
                    child: Container(
                      height: 40,
                      padding: EdgeInsets.symmetric(horizontal: itemHorizPad),
                      decoration: BoxDecoration(
                        color: widget.selectedIndex == idx
                            ? const Color(0xFF262626)
                            : Colors.transparent,
                        border: widget.selectedIndex == idx
                            ? const Border(
                                left: BorderSide(
                                  color: Color(0xFFE50914),
                                  width: 3.5,
                                ),
                              )
                            : null,
                      ),
                      child: Row(
                        mainAxisAlignment: _isExpanded ? MainAxisAlignment.start : MainAxisAlignment.center,
                        children: [
                          Icon(
                            _menuItems[idx]['icon'] as IconData,
                            size: 21,
                            color: widget.selectedIndex == idx
                                ? const Color(0xFFE50914)
                                : Colors.white70,
                          ),
                          _buildExpandingLabel(
                            width: 146,
                            leftPadding: 14,
                            child: Text(
                              _menuItems[idx]['label'] as String,
                              softWrap: false,
                              style: TextStyle(
                                color: widget.selectedIndex == idx
                                    ? Colors.white
                                    : Colors.white70,
                                fontSize: 13,
                                fontWeight: widget.selectedIndex == idx
                                    ? FontWeight.bold
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              // Global Search Button
              const SizedBox(height: 6),
              const Divider(color: Color(0xFF262626), height: 1, thickness: 1),
              const SizedBox(height: 6),
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) => _handleSidebarItemKey(_searchIdx, event),
                child: TvFocusableCard(
                  focusNode: _nodeAt(_searchIdx),
                  onTap: () => widget.onSearchPressed?.call(),
                  borderRadius: BorderRadius.circular(8),
                  focusBorderColor: const Color(0xFFE50914),
                  scale: 1.0,
                  child: Container(
                    height: 40,
                    padding: EdgeInsets.symmetric(horizontal: itemHorizPad),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE50914).withOpacity(0.14),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE50914).withOpacity(0.35), width: 0.8),
                    ),
                    child: Row(
                      mainAxisAlignment: _isExpanded ? MainAxisAlignment.start : MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.search_rounded, size: 21, color: Color(0xFFE50914)),
                        _buildExpandingLabel(
                          width: 146,
                          leftPadding: 14,
                          child: const Text(
                            'Tìm kiếm',
                            softWrap: false,
                            style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        if (scrollable) const SizedBox(height: 12) else const Spacer(),

        const Divider(color: Color(0xFF262626), height: 1, thickness: 1),

        // 3. Bottom Actions: Refresh, Update, Profile
        Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            children: [
              // 1. Làm mới dữ liệu
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) => _handleSidebarItemKey(_refreshIdx, event),
                child: TvFocusableCard(
                  focusNode: _nodeAt(_refreshIdx),
                  onTap: widget.onRefresh ?? () {},
                  borderRadius: BorderRadius.circular(8),
                  focusBorderColor: const Color(0xFF38BDF8),
                  scale: 1.0,
                  child: Container(
                    height: 34,
                    padding: EdgeInsets.symmetric(horizontal: bottomHorizPad),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: const Color(0xFF38BDF8).withOpacity(0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: _isExpanded ? MainAxisAlignment.start : MainAxisAlignment.center,
                      children: [
                        widget.isRefreshing
                            ? const SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFF38BDF8),
                                ),
                              )
                            : const Icon(
                                Icons.refresh_rounded,
                                size: 17,
                                color: Color(0xFF38BDF8),
                              ),
                        _buildExpandingLabel(
                          width: 140,
                          leftPadding: 10,
                          child: const Text(
                            'Làm mới dữ liệu',
                            softWrap: false,
                            style: TextStyle(
                              color: Color(0xFF38BDF8),
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 5),

              // 2. Cập nhật ứng dụng
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) => _handleSidebarItemKey(_updateIdx, event),
                child: TvFocusableCard(
                  focusNode: _nodeAt(_updateIdx),
                  onTap: widget.onCheckUpdate ?? () {},
                  borderRadius: BorderRadius.circular(8),
                  focusBorderColor: const Color(0xFF38BDF8),
                  scale: 1.0,
                  child: Container(
                    height: 34,
                    padding: EdgeInsets.symmetric(horizontal: bottomHorizPad),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: const Color(0xFF38BDF8).withOpacity(0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: _isExpanded ? MainAxisAlignment.start : MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.system_update_rounded,
                          size: 17,
                          color: Color(0xFF38BDF8),
                        ),
                        _buildExpandingLabel(
                          width: 140,
                          leftPadding: 10,
                          child: const Text(
                            'Cập nhật ứng dụng',
                            softWrap: false,
                            style: TextStyle(
                              color: Color(0xFF38BDF8),
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 5),

              // 3. Profile / Secret
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) => _handleSidebarItemKey(_profileIdx, event),
                child: TvFocusableCard(
                  focusNode: _nodeAt(_profileIdx),
                  onTap: widget.onProfilePressed,
                  borderRadius: BorderRadius.circular(8),
                  focusBorderColor: Colors.white,
                  scale: 1.0,
                  child: Container(
                    height: 34,
                    padding: EdgeInsets.symmetric(horizontal: bottomHorizPad),
                    decoration: BoxDecoration(
                      color: const Color(0xFF171717),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisAlignment: _isExpanded ? MainAxisAlignment.start : MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: const Color(0xFF0284C7),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Center(
                            child: Text(
                              'VP',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        _buildExpandingLabel(
                          width: 140,
                          leftPadding: 10,
                          child: const Text(
                            'Tài khoản & Phim',
                            softWrap: false,
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ];

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: scrollable ? MainAxisSize.min : MainAxisSize.max,
        children: children,
      );
    }

    return FocusScope(
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (hasFocus) {
          setState(() {
            _hasKeyboardFocus = hasFocus;
            _isExpanded = hasFocus;
          });
        },
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowRight) {
            if (widget.onMoveToContent != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) widget.onMoveToContent?.call();
              });
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: MouseRegion(
          onEnter: (_) => setState(() => _isExpanded = true),
          onExit: (_) {
            if (!_hasKeyboardFocus) {
              setState(() => _isExpanded = false);
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: _isExpanded ? 220 : 68,
            decoration: BoxDecoration(
              color: const Color(0xFF000000).withOpacity(0.96),
              border: Border(
                right: BorderSide(
                  color: _isExpanded ? const Color(0xFF3F3F46) : const Color(0xFF262626),
                  width: 1.0,
                ),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxHeight < 470) {
                  return SingleChildScrollView(
                    child: buildMainColumn(scrollable: true),
                  );
                }
                return buildMainColumn(scrollable: false);
              },
            ),
          ),
        ),
      ),
    );
  }
}
