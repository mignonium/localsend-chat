import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Returns the most natural scroll physics per platform:
/// - Windows / Linux: crisp desktop [ClampingScrollPhysics] (no awkward mouse-wheel rubber-banding)
/// - macOS / Android / iOS: native [BouncingScrollPhysics]
ScrollPhysics platformChatScrollPhysics() {
  if (checkPlatform([TargetPlatform.windows, TargetPlatform.linux])) {
    return const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }
  return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}

/// Desktop scroll ergonomics wrapper providing:
/// 1. **Middle-mouse-button auto-scroll** (click-to-toggle OR hold-and-drag) with a floating
///    Windows/browser-style circular `↕` anchor indicator and smooth vsync velocity curve.
/// 2. **Silky-smooth mouse-wheel interpolation** so discrete wheel ticks glide smoothly at 60-144Hz
///    instead of teleporting in jerky 100px steps.
///
/// Automatically becomes a zero-overhead pass-through on mobile platforms.
class DesktopSmoothScroll extends StatefulWidget {
  final ScrollController controller;
  final bool reverse;
  final Widget child;

  const DesktopSmoothScroll({
    required this.controller,
    required this.child,
    this.reverse = false,
    super.key,
  });

  @override
  State<DesktopSmoothScroll> createState() => _DesktopSmoothScrollState();
}

class _DesktopSmoothScrollState extends State<DesktopSmoothScroll> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration? _lastTickElapsed;

  // Smooth wheel state
  double? _wheelTargetOffset;

  // Middle-click auto-scroll state
  bool _autoScrollActive = false;
  Offset? _anchorLocal;
  Offset? _pointerLocal;
  DateTime? _middleDownAt;
  bool _middleButtonHeld = false;

  static const double _deadZonePx = 12.0;
  static const double _wheelMultiplier = 1.15;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _ticker.dispose();
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (_autoScrollActive && event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
      _stopAutoScroll();
      return true;
    }
    return false;
  }

  void _ensureTickerRunning() {
    if (!_ticker.isActive) {
      _lastTickElapsed = null;
      // ignore: discarded_futures
      _ticker.start();
    }
  }

  void _stopTickerIfIdle() {
    if (!_autoScrollActive && _wheelTargetOffset == null && _ticker.isActive) {
      _ticker.stop();
      _lastTickElapsed = null;
    }
  }

  void _startAutoScroll(Offset localPos) {
    _wheelTargetOffset = null;
    setState(() {
      _autoScrollActive = true;
      _anchorLocal = localPos;
      _pointerLocal = localPos;
      _middleDownAt = DateTime.now();
      _middleButtonHeld = true;
    });
    _ensureTickerRunning();
  }

  void _stopAutoScroll() {
    if (!_autoScrollActive) return;
    setState(() {
      _autoScrollActive = false;
      _anchorLocal = null;
      _pointerLocal = null;
      _middleDownAt = null;
      _middleButtonHeld = false;
    });
    _stopTickerIfIdle();
  }

  void _onTick(Duration elapsed) {
    if (!widget.controller.hasClients) {
      _wheelTargetOffset = null;
      _stopTickerIfIdle();
      return;
    }

    final dtSeconds = _lastTickElapsed == null
        ? (1.0 / 60.0)
        : ((elapsed - _lastTickElapsed!).inMicroseconds / 1000000.0).clamp(0.001, 0.05);
    _lastTickElapsed = elapsed;

    final pos = widget.controller.position;

    // 1. Middle-click continuous velocity auto-scroll
    if (_autoScrollActive && _anchorLocal != null && _pointerLocal != null) {
      final dy = _pointerLocal!.dy - _anchorLocal!.dy;
      final absDy = dy.abs();
      if (absDy > _deadZonePx) {
        final effective = absDy - _deadZonePx;
        // Smooth progressive velocity: gentle precision near anchor, fast glide further away
        final speedPxPerSec = (effective * 5.2 + math.pow(effective, 1.42) * 0.85).clamp(0.0, 4200.0);
        // On a normal list (reverse=false), moving mouse DOWN (dy > 0) increases offset.
        // On a chat list (reverse=true), moving mouse DOWN (dy > 0) decreases offset (towards bottom/newest).
        final directionSign = widget.reverse ? -dy.sign : dy.sign;
        final nextOffset = (pos.pixels + directionSign * speedPxPerSec * dtSeconds).clamp(
          pos.minScrollExtent,
          pos.maxScrollExtent,
        );
        if ((nextOffset - pos.pixels).abs() > 0.01) {
          widget.controller.jumpTo(nextOffset);
        }
      }
      return;
    }

    // 2. Smooth mouse-wheel exponential deceleration
    final target = _wheelTargetOffset;
    if (target != null) {
      final clampedTarget = target.clamp(pos.minScrollExtent, pos.maxScrollExtent);
      final diff = clampedTarget - pos.pixels;
      if (diff.abs() < 0.6) {
        if (diff.abs() > 0.01) {
          widget.controller.jumpTo(clampedTarget);
        }
        _wheelTargetOffset = null;
        _stopTickerIfIdle();
      } else {
        // Ultra-snappy frame-rate-independent smoothing (~30 rad/s -> ~40ms settle, zero sluggishness at 144-240Hz)
        final factor = 1.0 - math.exp(-30.0 * dtSeconds);
        final next = (pos.pixels + diff * factor).clamp(pos.minScrollExtent, pos.maxScrollExtent);
        widget.controller.jumpTo(next);
      }
      return;
    }

    _stopTickerIfIdle();
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (_autoScrollActive) {
      _stopAutoScroll();
    }
    if (!widget.controller.hasClients) return;

    // Only apply smooth easing to discrete mouse wheel ticks (skip precision touchpad small deltas)
    final deltaY = event.scrollDelta.dy;
    if (deltaY.abs() < 0.1) return;

    // Hold Ctrl -> leave untouched for zoom/browser shortcuts
    if (HardwareKeyboard.instance.isControlPressed) return;

    final pos = widget.controller.position;
    final signedDelta = widget.reverse ? -deltaY : deltaY;
    final baseOffset = _wheelTargetOffset ?? pos.pixels;
    final nextTarget = (baseOffset + signedDelta * _wheelMultiplier).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );

    if ((nextTarget - pos.pixels).abs() < 0.5) {
      return;
    }

    // Register resolver so Flutter's default Scrollable doesn't double-jump on the same wheel event.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      _wheelTargetOffset = nextTarget;
      _ensureTickerRunning();
    });
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_autoScrollActive) {
      // Any mouse button click exits active auto-scroll mode
      _stopAutoScroll();
      return;
    }

    if (event.buttons == kMiddleMouseButton) {
      _startAutoScroll(event.localPosition);
    } else if (_wheelTargetOffset != null) {
      // User grabbed scrollbar or tapped manually: hand control back immediately
      _wheelTargetOffset = null;
      _stopTickerIfIdle();
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (_autoScrollActive) {
      setState(() => _pointerLocal = event.localPosition);
    }
  }

  void _handlePointerHover(PointerHoverEvent event) {
    if (_autoScrollActive) {
      setState(() => _pointerLocal = event.localPosition);
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (_autoScrollActive && _middleButtonHeld) {
      _middleButtonHeld = false;
      final heldMs = _middleDownAt != null ? DateTime.now().difference(_middleDownAt!).inMilliseconds : 0;
      final movedDist = (_anchorLocal != null && _pointerLocal != null) ? (_pointerLocal! - _anchorLocal!).distance : 0.0;
      // If user held middle button and dragged (hold-to-scroll style), stop on release.
      // If user quick-clicked middle button, stay in toggle auto-scroll mode until next click/Esc!
      if (heldMs > 260 && movedDist > _deadZonePx) {
        _stopAutoScroll();
      }
    }
  }

  MouseCursor _resolveCursor() {
    if (!_autoScrollActive || _anchorLocal == null || _pointerLocal == null) {
      return MouseCursor.defer;
    }
    final dy = _pointerLocal!.dy - _anchorLocal!.dy;
    if (dy.abs() <= _deadZonePx) {
      return SystemMouseCursors.resizeUpDown;
    }
    return dy < 0 ? SystemMouseCursors.resizeUp : SystemMouseCursors.resizeDown;
  }

  @override
  Widget build(BuildContext context) {
    if (!checkPlatformIsDesktop()) {
      return widget.child;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: _handlePointerSignal,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerHover: _handlePointerHover,
      onPointerUp: _handlePointerUp,
      child: MouseRegion(
        cursor: _resolveCursor(),
        child: Stack(
          children: [
            widget.child,
            if (_autoScrollActive && _anchorLocal != null)
              Positioned(
                left: _anchorLocal!.dx - 16,
                top: _anchorLocal!.dy - 16,
                child: IgnorePointer(
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xE6222834) : const Color(0xEBFFFFFF),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isDark ? Colors.white.withValues(alpha: 0.28) : Colors.black.withValues(alpha: 0.18),
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.18),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      LucideIcons.chevronsUpDown,
                      size: 16,
                      color: isDark ? Colors.white : const Color(0xFF1D1D1F),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
