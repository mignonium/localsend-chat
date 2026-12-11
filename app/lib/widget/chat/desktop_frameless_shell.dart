import 'dart:async';

import 'package:flutter/material.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/watcher/window_watcher.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:window_manager/window_manager.dart';

/// Steam-inspired borderless desktop window shell for Windows.
///
/// Paired with `windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false)`:
/// - Removes the heavy native Windows title bar while preserving Windows 11 native
///   rounded corners, drop shadow, edge resizing, and Aero Snap.
/// - Lets the full-bleed Telegram wallpaper extend all the way to `y = 0`.
/// - Floats a 32px draggable top bar with sleek `—  □  ×` controls and injects
///   `32px` into `MediaQuery.padding.top` / `viewPadding.top` so every screen
///   (HomePage, ChatPage, Themes, Settings, AppBars) clears the bar automatically.
class DesktopFramelessShell extends StatefulWidget {
  final Widget child;

  /// When `true`, renders the frameless title bar even in widget tests / previews.
  final bool forceVisible;

  const DesktopFramelessShell({
    required this.child,
    this.forceVisible = false,
    super.key,
  });

  static const double titleBarHeight = 32.0;

  @override
  State<DesktopFramelessShell> createState() => _DesktopFramelessShellState();
}

class _DesktopFramelessShellState extends State<DesktopFramelessShell> with WindowListener {
  bool _isMaximized = false;

  bool get _enabled => widget.forceVisible || checkPlatform([TargetPlatform.windows]);

  @override
  void initState() {
    super.initState();
    if (_enabled && !widget.forceVisible) {
      windowManager.addListener(this);
      unawaited(_syncMaximized());
    }
  }

  @override
  void dispose() {
    if (_enabled && !widget.forceVisible) {
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  Future<void> _syncMaximized() async {
    try {
      final maximized = await windowManager.isMaximized();
      if (mounted && maximized != _isMaximized) {
        setState(() => _isMaximized = maximized);
      }
    } catch (_) {}
  }

  @override
  void onWindowMaximize() {
    if (mounted && !_isMaximized) {
      setState(() => _isMaximized = true);
    }
  }

  @override
  void onWindowUnmaximize() {
    if (mounted && _isMaximized) {
      setState(() => _isMaximized = false);
    }
  }

  Future<void> _toggleMaximize() async {
    if (widget.forceVisible) return;
    try {
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    } catch (_) {}
  }

  Future<void> _minimize() async {
    if (widget.forceVisible) return;
    try {
      await windowManager.minimize();
    } catch (_) {}
  }

  Future<void> _close() async {
    if (widget.forceVisible) return;
    await WindowWatcher.closeWindow(context);
  }

  @override
  Widget build(BuildContext context) {
    if (!_enabled) {
      return widget.child;
    }

    final mq = MediaQuery.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const barH = DesktopFramelessShell.titleBarHeight;

    final adjustedMq = mq.copyWith(
      padding: mq.padding.copyWith(top: mq.padding.top + barH),
      viewPadding: mq.viewPadding.copyWith(top: mq.viewPadding.top + barH),
    );

    return Stack(
      children: [
        // Main app content with top inset reserved for the 32px frameless bar
        MediaQuery(
          data: adjustedMq,
          child: widget.child,
        ),

        // Subtle 1px outer hairline rim (like Steam / Discord on Windows 11) so dark
        // windows stay crisply defined over dark desktop backgrounds.
        if (!_isMaximized)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.08),
                    width: 1.0,
                  ),
                ),
              ),
            ),
          ),

        // Floating 32px Steam-style translucent top bar
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: barH,
          child: Material(
            type: MaterialType.transparency,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isDark
                      ? [
                          Colors.black.withValues(alpha: 0.34),
                          Colors.black.withValues(alpha: 0.0),
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.42),
                          Colors.white.withValues(alpha: 0.0),
                        ],
                ),
              ),
              child: Row(
                children: [
                  // Draggable title region (double-click to maximize/restore)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onDoubleTap: () => unawaited(_toggleMaximize()),
                      child: widget.forceVisible
                          ? _TitleBrandLabel(isDark: isDark)
                          : DragToMoveArea(
                              child: _TitleBrandLabel(isDark: isDark),
                            ),
                    ),
                  ),
                  // Steam / Windows 11 sleek caption buttons
                  _CaptionButton(
                    tooltip: '最小化',
                    isDark: isDark,
                    onTap: () => unawaited(_minimize()),
                    icon: CustomPaint(
                      size: const Size(10, 10),
                      painter: _MinimizeIconPainter(
                        color: isDark ? Colors.white.withValues(alpha: 0.80) : Colors.black.withValues(alpha: 0.72),
                      ),
                    ),
                  ),
                  _CaptionButton(
                    tooltip: _isMaximized ? '向下还原' : '最大化',
                    isDark: isDark,
                    onTap: () => unawaited(_toggleMaximize()),
                    icon: CustomPaint(
                      size: const Size(10, 10),
                      painter: _MaximizeIconPainter(
                        isMaximized: _isMaximized,
                        color: isDark ? Colors.white.withValues(alpha: 0.80) : Colors.black.withValues(alpha: 0.72),
                      ),
                    ),
                  ),
                  _CaptionButton(
                    tooltip: '关闭',
                    isDark: isDark,
                    isClose: true,
                    onTap: () => unawaited(_close()),
                    icon: CustomPaint(
                      size: const Size(10, 10),
                      painter: _CloseIconPainter(
                        color: isDark ? Colors.white.withValues(alpha: 0.82) : Colors.black.withValues(alpha: 0.76),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TitleBrandLabel extends StatelessWidget {
  final bool isDark;

  const _TitleBrandLabel({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final fg = isDark ? Colors.white.withValues(alpha: 0.76) : Colors.black.withValues(alpha: 0.68);
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(left: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.send, size: 12, color: fg),
            const SizedBox(width: 6),
            Text(
              'LocalSend',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
                color: fg,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CaptionButton extends StatefulWidget {
  final String tooltip;
  final bool isDark;
  final bool isClose;
  final VoidCallback onTap;
  final Widget icon;

  const _CaptionButton({
    required this.tooltip,
    required this.isDark,
    required this.onTap,
    required this.icon,
    this.isClose = false,
  });

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = !_hovered
        ? Colors.transparent
        : widget.isClose
        ? const Color(0xFFE81123)
        : (widget.isDark ? Colors.white.withValues(alpha: 0.11) : Colors.black.withValues(alpha: 0.08));

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 550),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            width: 44,
            height: DesktopFramelessShell.titleBarHeight,
            color: bg,
            alignment: Alignment.center,
            child: widget.isClose && _hovered
                ? const CustomPaint(
                    size: Size(10, 10),
                    painter: _CloseIconPainter(color: Colors.white),
                  )
                : widget.icon,
          ),
        ),
      ),
    );
  }
}

class _MinimizeIconPainter extends CustomPainter {
  final Color color;

  const _MinimizeIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(0, size.height * 0.55), Offset(size.width, size.height * 0.55), paint);
  }

  @override
  bool shouldRepaint(_MinimizeIconPainter oldDelegate) => oldDelegate.color != color;
}

class _MaximizeIconPainter extends CustomPainter {
  final bool isMaximized;
  final Color color;

  const _MaximizeIconPainter({required this.isMaximized, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15;
    if (!isMaximized) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1), const Radius.circular(1.5)),
        paint,
      );
    } else {
      // Windows 11 restore double-square icon
      final front = Rect.fromLTWH(0.5, 2.5, size.width - 3, size.height - 3);
      canvas.drawRRect(RRect.fromRectAndRadius(front, const Radius.circular(1.2)), paint);
      final backPath = Path()
        ..moveTo(2.5, 2.5)
        ..lineTo(2.5, 0.5)
        ..lineTo(size.width - 0.5, 0.5)
        ..lineTo(size.width - 0.5, size.height - 2.5)
        ..lineTo(size.width - 2.5, size.height - 2.5);
      canvas.drawPath(backPath, paint);
    }
  }

  @override
  bool shouldRepaint(_MaximizeIconPainter oldDelegate) =>
      oldDelegate.isMaximized != isMaximized || oldDelegate.color != color;
}

class _CloseIconPainter extends CustomPainter {
  final Color color;

  const _CloseIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(0.5, 0.5), Offset(size.width - 0.5, size.height - 0.5), paint);
    canvas.drawLine(Offset(size.width - 0.5, 0.5), Offset(0.5, size.height - 0.5), paint);
  }

  @override
  bool shouldRepaint(_CloseIconPainter oldDelegate) => oldDelegate.color != color;
}
