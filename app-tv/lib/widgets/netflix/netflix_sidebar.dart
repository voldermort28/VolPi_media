import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../tv_focusable_card.dart';

class NetflixSidebar extends StatefulWidget {
  final int selectedIndex;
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

  final List<Map<String, dynamic>> _menuItems = [
    {
      'icon': Icons.home_rounded,
      'label': 'Trang chủ',
    },
    {
      'icon': Icons.sports_soccer_rounded,
      'label': 'Xôi Lạc TV',
    },
    {
      'icon': Icons.sports_rounded,
      'label': 'Tổng Hợp Bóng Đá',
    },
    {
      'icon': Icons.auto_awesome_rounded,
      'label': 'Anime & Phim',
    },
    {
      'icon': Icons.live_tv_rounded,
      'label': 'Truyền Hình (IPTV)',
    },
    {
      'icon': Icons.music_note_rounded,
      'label': 'Nghe Nhạc',
    },
  ];

  KeyEventResult _handleSidebarItemKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (index < _menuItems.length - 1) {
        widget.focusNodes?[index + 1].requestFocus();
        return KeyEventResult.handled;
      } else if (index == _menuItems.length - 1) {
        // Move from last menu item (5) to Tìm kiếm (6)
        widget.focusNodes?[6].requestFocus();
        return KeyEventResult.handled;
      } else if (index == 6) {
        // Move from Tìm kiếm (6) to Làm mới (7)
        widget.focusNodes?[7].requestFocus();
        return KeyEventResult.handled;
      } else if (index == 7) {
        // Move from Làm mới (7) to Cập nhật (8)
        widget.focusNodes?[8].requestFocus();
        return KeyEventResult.handled;
      } else if (index == 8) {
        // Move from Cập nhật (8) to Profile (10)
        widget.focusNodes?[10].requestFocus();
        return KeyEventResult.handled;
      } else if (index >= 10) {
        return KeyEventResult.handled;
      }
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (index > 0 && index < _menuItems.length) {
        widget.focusNodes?[index - 1].requestFocus();
        return KeyEventResult.handled;
      } else if (index == 0) {
        return KeyEventResult.handled;
      } else if (index == 6) {
        widget.focusNodes?[_menuItems.length - 1].requestFocus();
        return KeyEventResult.handled;
      } else if (index == 7) {
        widget.focusNodes?[6].requestFocus();
        return KeyEventResult.handled;
      } else if (index == 8) {
        widget.focusNodes?[7].requestFocus();
        return KeyEventResult.handled;
      } else if (index == 10) {
        widget.focusNodes?[8].requestFocus();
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
    return ClipRect(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        width: _isExpanded ? width : 0,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          opacity: _isExpanded ? 1.0 : 0.0,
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
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            width: _isExpanded ? 220 : 68,
            decoration: BoxDecoration(
              color: const Color(0xFF000000).withOpacity(0.96),
              border: const Border(
                right: BorderSide(color: Color(0xFF262626), width: 1.0),
              ),
              boxShadow: _isExpanded
                  ? [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.8),
                        blurRadius: 24,
                        offset: const Offset(4, 0),
                      )
                    ]
                  : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Logo Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: Image.asset(
                          'assets/volpi_logo.png',
                          fit: BoxFit.contain,
                          cacheWidth: 72,
                          cacheHeight: 72,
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

                const SizedBox(height: 10),

                // 2. Navigation Items (Fixed Column with Spacer to avoid scrollable traversal leaking)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(
                    children: [
                      for (int idx = 0; idx < _menuItems.length; idx++) ...[
                        if (idx > 0) const SizedBox(height: 6),
                        Focus(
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
                            scale: 1.02,
                            child: Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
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
                                children: [
                                  Icon(
                                    _menuItems[idx]['icon'] as IconData,
                                    size: 22,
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
                      // Global Search Button (Index 6)
                      const SizedBox(height: 10),
                      const Divider(color: Color(0xFF262626), height: 1, thickness: 1),
                      const SizedBox(height: 10),
                      Focus(
                        onKeyEvent: (node, event) => _handleSidebarItemKey(6, event),
                        child: TvFocusableCard(
                          focusNode: (widget.focusNodes != null && 6 < widget.focusNodes!.length)
                              ? widget.focusNodes![6]
                              : null,
                          onTap: () => widget.onSearchPressed?.call(),
                          borderRadius: BorderRadius.circular(8),
                          focusBorderColor: const Color(0xFFE50914),
                          scale: 1.02,
                          child: Container(
                            height: 44,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE50914).withOpacity(0.14),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFE50914).withOpacity(0.35), width: 0.8),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.search_rounded, size: 22, color: Color(0xFFE50914)),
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

                const Spacer(),

                const Divider(color: Color(0xFF262626), height: 1, thickness: 1),

                // 3. Bottom Actions: Refresh, Update, Switch to V1, Profile
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    children: [
                      // 1. Làm mới dữ liệu
                      Focus(
                        onKeyEvent: (node, event) => _handleSidebarItemKey(7, event),
                        child: TvFocusableCard(
                          focusNode: (widget.focusNodes != null && widget.focusNodes!.length > 7)
                              ? widget.focusNodes![7]
                              : null,
                          onTap: widget.onRefresh ?? () {},
                          borderRadius: BorderRadius.circular(8),
                          focusBorderColor: const Color(0xFF38BDF8),
                          scale: 1.02,
                          child: Container(
                            height: 38,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFF38BDF8).withOpacity(0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                widget.isRefreshing
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Color(0xFF38BDF8),
                                        ),
                                      )
                                    : const Icon(
                                        Icons.refresh_rounded,
                                        size: 18,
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

                      const SizedBox(height: 6),

                      // 2. Cập nhật ứng dụng
                      Focus(
                        onKeyEvent: (node, event) => _handleSidebarItemKey(8, event),
                        child: TvFocusableCard(
                          focusNode: (widget.focusNodes != null && widget.focusNodes!.length > 8)
                              ? widget.focusNodes![8]
                              : null,
                          onTap: widget.onCheckUpdate ?? () {},
                          borderRadius: BorderRadius.circular(8),
                          focusBorderColor: const Color(0xFF38BDF8),
                          scale: 1.02,
                          child: Container(
                            height: 38,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFF38BDF8).withOpacity(0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.system_update_rounded,
                                  size: 18,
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

                      const SizedBox(height: 6),

                      // 4. Profile / Secret
                      Focus(
                        onKeyEvent: (node, event) => _handleSidebarItemKey(10, event),
                        child: TvFocusableCard(
                          focusNode: (widget.focusNodes != null && widget.focusNodes!.length > 10)
                              ? widget.focusNodes![10]
                              : null,
                          onTap: widget.onProfilePressed,
                          borderRadius: BorderRadius.circular(8),
                          focusBorderColor: Colors.white,
                          scale: 1.02,
                          child: Container(
                            height: 38,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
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
                                    child: Text(
                                      'VP',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}
