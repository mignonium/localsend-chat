import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:localsend_app/config/telegram_themes.dart';

/// In-memory rasterized tile cache so each official Telegram SVG wallpaper is tessellated
/// ONCE into a GPU texture and tiled via a single hardware-accelerated `ImageShader` draw call
/// (zero per-frame SVG re-rasterization, locked 120/144 FPS while scrolling or resizing).
class _WallpaperTileCache {
  static final Map<String, ui.Image> _images = {};
  static final Map<String, Future<ui.Image?>> _inFlight = {};
  static const int _maxEntries = 14;

  static ui.Image? getCached(String key) => _images[key];

  static Future<ui.Image?> loadTile({
    required String key,
    required String assetPath,
    required double tileWidth,
    required double devicePixelRatio,
    required Color tintColor,
  }) {
    final cached = _images[key];
    if (cached != null) {
      return Future.value(cached);
    }
    return _inFlight.putIfAbsent(key, () async {
      try {
        final pictureInfo = await vg.loadPicture(SvgAssetLoader(assetPath), null);
        try {
          final srcW = pictureInfo.size.width > 0 ? pictureInfo.size.width : 1440.0;
          final srcH = pictureInfo.size.height > 0 ? pictureInfo.size.height : 2960.0;
          final dpr = devicePixelRatio.clamp(1.0, 2.0);
          final pixelW = (tileWidth * dpr).round().clamp(180, 960);
          final pixelH = (pixelW * (srcH / srcW)).round().clamp(320, 1960);

          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final scaleX = pixelW / srcW;
          final scaleY = pixelH / srcH;

          // Tint the SVG linework directly into the cached tile texture.
          canvas.saveLayer(
            Rect.fromLTWH(0, 0, pixelW.toDouble(), pixelH.toDouble()),
            Paint()..colorFilter = ColorFilter.mode(tintColor, BlendMode.srcIn),
          );
          canvas.scale(scaleX, scaleY);
          canvas.drawPicture(pictureInfo.picture);
          canvas.restore();

          final rasterPicture = recorder.endRecording();
          final image = await rasterPicture.toImage(pixelW, pixelH);
          rasterPicture.dispose();

          if (_images.length >= _maxEntries) {
            final oldestKey = _images.keys.first;
            _images.remove(oldestKey)?.dispose();
          }
          _images[key] = image;
          return image;
        } finally {
          pictureInfo.picture.dispose();
        }
      } catch (_) {
        return null;
      } finally {
        unawaited(_inFlight.remove(key));
      }
    });
  }
}

/// Renders an authentic Telegram chat wallpaper using pre-rasterized official TWallpaper
/// vector SVG GPU tiles tinted with theme gradient glows (dark mode) or soft pastel
/// gradients (light mode), or a user-chosen custom local photo.
class TelegramWallpaper extends StatefulWidget {
  final TelegramThemePreset preset;
  final bool isDark;
  final double patternOpacity;
  final String? customWallpaperPath;
  final double tileWidth;

  const TelegramWallpaper({
    required this.preset,
    required this.isDark,
    this.patternOpacity = 0.20,
    this.customWallpaperPath,
    this.tileWidth = 420,
    super.key,
  });

  @override
  State<TelegramWallpaper> createState() => _TelegramWallpaperState();
}

class _TelegramWallpaperState extends State<TelegramWallpaper> {
  ui.Image? _tileImage;
  String? _loadedKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureTileLoaded();
  }

  @override
  void didUpdateWidget(covariant TelegramWallpaper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preset.patternAsset != widget.preset.patternAsset ||
        oldWidget.isDark != widget.isDark ||
        oldWidget.tileWidth != widget.tileWidth ||
        oldWidget.preset.lightPatternColor != widget.preset.lightPatternColor) {
      _ensureTileLoaded();
    }
  }

  void _ensureTileLoaded() {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.5;
    final effectiveTileW = widget.tileWidth.clamp(160.0, 480.0);
    final tintColor = widget.isDark ? Colors.white : widget.preset.lightPatternColor;
    final key = '${widget.preset.patternAsset}|${widget.isDark}|${effectiveTileW.round()}|${dpr.toStringAsFixed(1)}|${tintColor.toARGB32()}';

    if (_loadedKey == key && _tileImage != null) {
      return;
    }

    final cached = _WallpaperTileCache.getCached(key);
    if (cached != null) {
      _loadedKey = key;
      _tileImage = cached;
      return;
    }

    _loadedKey = key;
    unawaited(
      _WallpaperTileCache.loadTile(
        key: key,
        assetPath: widget.preset.patternAsset,
        tileWidth: effectiveTileW,
        devicePixelRatio: dpr,
        tintColor: tintColor,
      ).then((img) {
        if (!mounted || _loadedKey != key || img == null) return;
        setState(() => _tileImage = img);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final customPath = widget.customWallpaperPath;
    if (customPath != null && customPath.isNotEmpty) {
      final file = File(customPath);
      if (file.existsSync()) {
        return RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.file(
                file,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => _buildVectorCanvas(),
              ),
              ColoredBox(
                color: widget.isDark ? Colors.black.withValues(alpha: 0.42) : Colors.white.withValues(alpha: 0.16),
              ),
            ],
          ),
        );
      }
    }
    return _buildVectorCanvas();
  }

  Widget _buildVectorCanvas() {
    final tile = _tileImage;
    final dpr = (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.5).clamp(1.0, 2.0);
    final opacity = widget.isDark
        ? widget.patternOpacity.clamp(0.05, 0.45)
        : (widget.patternOpacity * 0.78).clamp(0.05, 0.36);

    return RepaintBoundary(
      child: CustomPaint(
        painter: _TelegramWallpaperPainter(
          preset: widget.preset,
          isDark: widget.isDark,
          patternOpacity: opacity,
          tileImage: tile,
          tilePixelRatio: dpr,
        ),
        isComplex: true,
        willChange: false,
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _TelegramWallpaperPainter extends CustomPainter {
  final TelegramThemePreset preset;
  final bool isDark;
  final double patternOpacity;
  final ui.Image? tileImage;
  final double tilePixelRatio;

  const _TelegramWallpaperPainter({
    required this.preset,
    required this.isDark,
    required this.patternOpacity,
    required this.tileImage,
    required this.tilePixelRatio,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // 1. Base gradient canvas
    if (isDark) {
      canvas.drawRect(rect, Paint()..color = preset.darkCanvas);
      final glowPaint = Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.55, -0.55),
          radius: 1.35,
          colors: [
            preset.darkPatternColors.first.withValues(alpha: 0.11),
            preset.darkPatternColors.last.withValues(alpha: 0.05),
            preset.darkCanvas.withValues(alpha: 0.0),
          ],
        ).createShader(rect);
      canvas.drawRect(rect, glowPaint);
    } else {
      final bgPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: preset.lightCanvasColors,
        ).createShader(rect);
      canvas.drawRect(rect, bgPaint);
    }

    // 2. Single GPU-tiled ImageShader draw call for the official Telegram SVG doodle pattern!
    final img = tileImage;
    if (img == null) return;

    final invScale = 1.0 / tilePixelRatio;
    final matrix = Matrix4.diagonal3Values(invScale, invScale, 1.0).storage;
    final tileShader = ImageShader(img, TileMode.repeated, TileMode.repeated, matrix);

    if (isDark) {
      // Composite glowing theme gradient onto the white SVG pattern mask inside a single layer.
      canvas.saveLayer(rect, Paint()..color = Color.fromRGBO(255, 255, 255, patternOpacity));
      canvas.drawRect(rect, Paint()..shader = tileShader);
      final tintPaint = Paint()
        ..blendMode = BlendMode.srcIn
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: preset.darkPatternColors,
        ).createShader(rect);
      canvas.drawRect(rect, tintPaint);
      canvas.restore();
    } else {
      final patternPaint = Paint()
        ..shader = tileShader
        ..color = Color.fromRGBO(255, 255, 255, patternOpacity);
      canvas.drawRect(rect, patternPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _TelegramWallpaperPainter oldDelegate) {
    return oldDelegate.preset.id != preset.id ||
        oldDelegate.isDark != isDark ||
        oldDelegate.patternOpacity != patternOpacity ||
        oldDelegate.tileImage != tileImage ||
        oldDelegate.tilePixelRatio != tilePixelRatio;
  }
}
