import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'netflix/netflix_scrollable_row.dart';

class TvFocusableCard extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final double scale;
  final Color focusBorderColor;
  final BorderRadius borderRadius;
  final FocusNode? focusNode;
  final bool autoFocus;
  final ValueChanged<bool>? onFocusChange;
  final double? verticalScrollAlignment;

  const TvFocusableCard({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.scale = 1.0,
    this.focusBorderColor = const Color(0xFF38BDF8), // Electric Sky Blue
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
    this.focusNode,
    this.autoFocus = false,
    this.onFocusChange,
    this.verticalScrollAlignment,
  });

  static void clearLastFocusedRow(NetflixScrollableRowState row) {
    if (_TvFocusableCardState._lastFocusedRow == row) {
      _TvFocusableCardState._lastFocusedRow = null;
    }
  }

  @override
  State<TvFocusableCard> createState() => _TvFocusableCardState();
}

class _TvFocusableCardState extends State<TvFocusableCard> with AutomaticKeepAliveClientMixin {
  static NetflixScrollableRowState? _lastFocusedRow;
  late FocusNode _focusNode;
  bool _isFocused = false;
  Timer? _holdTimer;
  bool _holdFired = false;
  bool _keyDownReceived = false;

  // Chỉ giữ sống widget đang được focus để danh sách ảo hóa (virtualization) giải phóng RAM trên Android TV
  @override
  bool get wantKeepAlive => _isFocused;

  @override
  void initState() {
    super.initState();
    _focusNode = widget.focusNode ?? FocusNode();
    _isFocused = _focusNode.hasFocus;
    _focusNode.addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(TvFocusableCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusNode != oldWidget.focusNode) {
      _focusNode.removeListener(_handleFocusChange);
      if (oldWidget.focusNode == null) {
        _focusNode.dispose();
      }
      _focusNode = widget.focusNode ?? FocusNode();
      _isFocused = _focusNode.hasFocus;
      _focusNode.addListener(_handleFocusChange);
      updateKeepAlive();
    }
  }

  void _handleFocusChange() {
    if (mounted) {
      final hasFocus = _focusNode.hasFocus;
      if (!hasFocus) {
        _holdTimer?.cancel();
        _holdFired = false;
        _keyDownReceived = false;
      }
      setState(() {
        _isFocused = hasFocus;
      });
      updateKeepAlive();
      widget.onFocusChange?.call(hasFocus);

      if (hasFocus) {
        // Auto scroll viewport so the focused item is fully visible on TV screen with context margin
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_focusNode.hasFocus) return;
          final renderObj = context.findRenderObject();
          if (renderObj == null || renderObj is! RenderBox || !renderObj.attached || !renderObj.hasSize) return;

          final currentRow = context.findAncestorStateOfType<NetflixScrollableRowState>();
          final bool isSameRow = currentRow != null && _lastFocusedRow == currentRow;
          _lastFocusedRow = currentRow;

          if (currentRow != null) {
            // Thẻ nằm trong hàng ngang NetflixScrollableRow:
            // 1. Duyệt dọc (đổi hàng Lên/Xuống): gọi Scrollable.ensureVisible trên currentRow.context
            //    (RenderBox của toàn bộ hàng ngang nằm trực tiếp trong thanh cuộn dọc SingleChildScrollView).
            //    Tránh gọi ensureVisible bằng renderObj của thẻ vì thẻ nằm trong viewport ngang,
            //    khiến Flutter lấy offset trục ngang (0.0) áp vào trục dọc làm màn hình bị kéo giật lên đỉnh!
            if (!isSameRow && currentRow.mounted) {
              bool shouldScrollRow = true;
              final rowRender = currentRow.context.findRenderObject();
              if (rowRender is RenderBox && rowRender.attached && rowRender.hasSize) {
                ScrollableState? vert = Scrollable.maybeOf(currentRow.context);
                while (vert != null &&
                    vert.axisDirection != AxisDirection.down &&
                    vert.axisDirection != AxisDirection.up) {
                  vert = Scrollable.maybeOf(vert.context);
                }
                final vpBox = vert?.context.findRenderObject();
                if (vpBox is RenderBox && vpBox.attached && vpBox.hasSize) {
                  final rowTop = rowRender.localToGlobal(Offset.zero).dy;
                  final rowBottom = rowTop + rowRender.size.height;
                  final vpTop = vpBox.localToGlobal(Offset.zero).dy;
                  final vpBottom = vpTop + vpBox.size.height;
                  shouldScrollRow = rowTop < (vpTop + 36.0) || rowBottom > (vpBottom - 24.0);
                }
              }
              if (shouldScrollRow) {
                Scrollable.ensureVisible(
                  currentRow.context,
                  alignment: widget.verticalScrollAlignment ?? 0.12,
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutQuad,
                );
              }
            }

            // 2. Duyệt ngang (Trái/Phải trong cùng hàng):
            //    Chỉ cuộn thanh cuộn ngang của hàng khi thẻ thực sự bị khuất mép trái hoặc phải.
            ScrollableState? horizontalScrollable = Scrollable.maybeOf(context);
            while (horizontalScrollable != null) {
              final isHorizontal = horizontalScrollable.axisDirection == AxisDirection.left ||
                  horizontalScrollable.axisDirection == AxisDirection.right;
              if (isHorizontal) {
                final RenderBox? scrollableBox = horizontalScrollable.context.findRenderObject() as RenderBox?;
                if (scrollableBox != null && scrollableBox.attached && scrollableBox.hasSize) {
                  final double cardLeft = renderObj.localToGlobal(Offset.zero).dx;
                  final double cardRight = cardLeft + renderObj.size.width;
                  final double vpLeft = scrollableBox.localToGlobal(Offset.zero).dx;
                  final double vpRight = vpLeft + scrollableBox.size.width;

                  if (cardLeft < vpLeft || cardRight > vpRight) {
                    final double alignment = (cardLeft < vpLeft) ? 0.0 : 1.0;
                    horizontalScrollable.position.ensureVisible(
                      renderObj,
                      alignment: alignment,
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutQuad,
                    );
                  }
                }
                break;
              }
              horizontalScrollable = Scrollable.maybeOf(horizontalScrollable.context);
            }
          } else {
            // Thẻ ngoài hàng ngang (IPTV grid, dialog, profile...):
            ScrollableState? scrollable = Scrollable.maybeOf(context);
            while (scrollable != null) {
              if (scrollable.widget is PageView || scrollable.position.runtimeType.toString().contains('Page')) {
                scrollable = Scrollable.maybeOf(scrollable.context);
                continue;
              }

              final isVertical = scrollable.axisDirection == AxisDirection.down ||
                  scrollable.axisDirection == AxisDirection.up;

              if (isVertical) {
                final RenderBox? scrollableBox = scrollable.context.findRenderObject() as RenderBox?;
                if (scrollableBox != null && scrollableBox.attached && scrollableBox.hasSize) {
                  final double cardTop = renderObj.localToGlobal(Offset.zero).dy;
                  final double cardBottom = cardTop + renderObj.size.height;
                  final double vpTop = scrollableBox.localToGlobal(Offset.zero).dy;
                  final double vpBottom = vpTop + scrollableBox.size.height;

                  const double topSafetyMargin = 70.0;
                  const double bottomSafetyMargin = 40.0;

                  final bool isClippedTop = scrollable.position.pixels > 0 && cardTop < (vpTop + topSafetyMargin);
                  final bool isClippedBottom = cardBottom > (vpBottom - bottomSafetyMargin);

                  if (isClippedTop || isClippedBottom) {
                    final double alignment = isClippedTop
                        ? (widget.verticalScrollAlignment ?? 0.12)
                        : 0.85;
                    Scrollable.ensureVisible(
                      context,
                      alignment: alignment,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutQuad,
                    );
                  }
                }
              }
              scrollable = Scrollable.maybeOf(scrollable.context);
            }
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _keyDownReceived = false;
    if (widget.focusNode == null) {
      _focusNode.dispose();
    } else {
      _focusNode.removeListener(_handleFocusChange);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final Widget clippedChild = widget.borderRadius == BorderRadius.zero
        ? widget.child
        : ClipRRect(
            borderRadius: widget.borderRadius,
            child: widget.child,
          );

    Widget cardVisual = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: _isFocused
          ? BoxDecoration(
              borderRadius: widget.borderRadius,
              border: Border.all(
                color: widget.focusBorderColor,
                width: 3.5,
              ),
              color: widget.focusBorderColor.withOpacity(0.08),
            )
          : const BoxDecoration(),
      child: clippedChild,
    );

    if (widget.scale != 1.0) {
      cardVisual = AnimatedScale(
        scale: _isFocused ? widget.scale : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: cardVisual,
      );
    }

    // ListView/GridView đã tự bọc RepaintBoundary (addRepaintBoundaries: true);
    // không lồng thêm RepaintBoundary thứ 2 để tiết kiệm VRAM/offscreen texture trên Android TV cấu hình yếu.
    return Focus(
      focusNode: _focusNode,
      autofocus: widget.autoFocus,
      onKeyEvent: (node, event) {
        final isSelect = event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.gameButtonA;

        if (!isSelect) return KeyEventResult.ignored;

        // Nếu widget không đăng ký onLongPress, giữ nguyên logic bấm phát ăn ngay
        if (widget.onLongPress == null) {
          if (event is KeyDownEvent) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }

        // Xử lý giữ phím OK trên remote TV (600ms) và chặn Ghost Tap khi vừa đóng dialog
        if (event is KeyDownEvent) {
          _keyDownReceived = true;
          _holdFired = false;
          _holdTimer?.cancel();
          _holdTimer = Timer(const Duration(milliseconds: 600), () {
            if (!mounted || !_focusNode.hasFocus) return;
            _holdFired = true;
            _keyDownReceived = false;
            widget.onLongPress!();
          });
          return KeyEventResult.handled;
        }

        if (event is KeyUpEvent) {
          _holdTimer?.cancel();
          final shouldTap = _keyDownReceived && !_holdFired;
          _keyDownReceived = false;
          _holdFired = false;
          if (shouldTap) {
            // Thả phím trước 600ms sau khi chính thẻ này nhận KeyDown -> Tap thông thường
            widget.onTap();
          }
          return KeyEventResult.handled;
        }

        if (event is KeyRepeatEvent) {
          return KeyEventResult.handled;
        }

        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _focusNode.requestFocus();
            widget.onTap();
          },
          onSecondaryTap: (widget.onSecondaryTap ?? widget.onLongPress) != null
              ? () {
                  _focusNode.requestFocus();
                  (widget.onSecondaryTap ?? widget.onLongPress)!();
                }
              : null,
          onLongPress: widget.onLongPress != null
              ? () {
                  _focusNode.requestFocus();
                  widget.onLongPress!();
                }
              : null,
          child: cardVisual,
        ),
      ),
    );
  }
}
