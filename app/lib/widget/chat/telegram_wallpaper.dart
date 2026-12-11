import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:localsend_app/config/telegram_themes.dart';

/// Renders an authentic Telegram chat wallpaper using bundled official TWallpaper
/// vector SVG patterns tinted with theme gradient glows (dark mode) or soft pastel
/// gradients (light mode), or a user-chosen custom local photo.
class TelegramWallpaper extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final customPath = customWallpaperPath;
    if (customPath != null && customPath.isNotEmpty) {
      final file = File(customPath);
      if (file.existsSync()) {
        return Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              file,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _buildVectorWallpaper(),
            ),
            ColoredBox(
              color: isDark ? Colors.black.withValues(alpha: 0.42) : Colors.white.withValues(alpha: 0.16),
            ),
          ],
        );
      }
    }
    return _buildVectorWallpaper();
  }

  Widget _buildVectorWallpaper() {
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Base gradient canvas
          DecoratedBox(
            decoration: BoxDecoration(
              color: isDark ? preset.darkCanvas : null,
              gradient: isDark
                  ? RadialGradient(
                      center: const Alignment(-0.55, -0.55),
                      radius: 1.35,
                      colors: [
                        preset.darkPatternColors.first.withValues(alpha: 0.10),
                        preset.darkPatternColors.last.withValues(alpha: 0.05),
                        preset.darkCanvas,
                      ],
                    )
                  : LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: preset.lightCanvasColors,
                    ),
            ),
          ),
          // 2. Authentic Telegram SVG doodle pattern layer (gradient-glowing in dark mode!)
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 420.0;
              final height = constraints.maxHeight.isFinite ? constraints.maxHeight : 840.0;
              final effectiveTileWidth = tileWidth.clamp(200.0, 520.0);
              // Official TWallpaper SVGs are 1440 x 2960 (~1 : 2.055)
              final effectiveTileHeight = effectiveTileWidth * (2960.0 / 1440.0);
              final cols = (width / effectiveTileWidth).ceil().clamp(1, 5);
              final rows = (height / effectiveTileHeight).ceil().clamp(1, 4);

              final patternGrid = OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: cols * effectiveTileWidth,
                maxWidth: cols * effectiveTileWidth,
                minHeight: rows * effectiveTileHeight,
                maxHeight: rows * effectiveTileHeight,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (int r = 0; r < rows; r++)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (int c = 0; c < cols; c++)
                            SvgPicture.asset(
                              preset.patternAsset,
                              width: effectiveTileWidth,
                              height: effectiveTileHeight,
                              fit: BoxFit.cover,
                              colorFilter: ColorFilter.mode(
                                isDark ? Colors.white : preset.lightPatternColor,
                                BlendMode.srcIn,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              );

              if (isDark) {
                return Opacity(
                  opacity: patternOpacity.clamp(0.05, 0.45),
                  child: ShaderMask(
                    blendMode: BlendMode.srcIn,
                    shaderCallback: (bounds) => LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: preset.darkPatternColors,
                    ).createShader(bounds),
                    child: ClipRect(child: patternGrid),
                  ),
                );
              }

              return Opacity(
                opacity: (patternOpacity * 0.75).clamp(0.05, 0.35),
                child: ClipRect(child: patternGrid),
              );
            },
          ),
        ],
      ),
    );
  }
}
