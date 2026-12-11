import 'package:flutter/material.dart';

/// Authentic Telegram chat theme preset combining a bundled official TWallpaper SVG
/// vector pattern, multi-color gradient canvas, glowing pattern tint, and gradient sent bubble.
@immutable
class TelegramThemePreset {
  final String id;
  final String name;
  final String emoji;
  final String patternAsset;

  // Dark mode tokens
  final Color darkCanvas;
  final List<Color> darkPatternColors;
  final List<Color> darkSentBubbleColors;
  final Color darkAccent;

  // Light mode tokens
  final List<Color> lightCanvasColors;
  final Color lightPatternColor;
  final List<Color> lightSentBubbleColors;
  final Color lightAccent;

  const TelegramThemePreset({
    required this.id,
    required this.name,
    required this.emoji,
    required this.patternAsset,
    required this.darkCanvas,
    required this.darkPatternColors,
    required this.darkSentBubbleColors,
    required this.darkAccent,
    required this.lightCanvasColors,
    required this.lightPatternColor,
    required this.lightSentBubbleColors,
    required this.lightAccent,
  });

  List<Color> sentBubbleColors(bool isDark) => isDark ? darkSentBubbleColors : lightSentBubbleColors;
  Color accentColor(bool isDark) => isDark ? darkAccent : lightAccent;
}

/// Default theme ID matching the iconic Telegram Gaming doodle theme.
const String defaultTelegramThemeId = 'games';

/// 9 authentic Telegram theme presets matching Telegram's 3x3 "Browse Themes" grid.
const List<TelegramThemePreset> telegramThemePresets = [
  TelegramThemePreset(
    id: 'classic',
    name: '经典蓝',
    emoji: '🏠',
    patternAsset: 'assets/wallpapers/animals.svg',
    darkCanvas: Color(0xFF090A0D),
    darkPatternColors: [Color(0xFF4CA9FF), Color(0xFF2B6CB0), Color(0xFF38BDF8)],
    darkSentBubbleColors: [Color(0xFF2B7CE9), Color(0xFF3DA2FF)],
    darkAccent: Color(0xFF3DA2FF),
    lightCanvasColors: [Color(0xFFDCEBF7), Color(0xFFE7F0FA), Color(0xFFD0E3F5)],
    lightPatternColor: Color(0xFF3B6E9C),
    lightSentBubbleColors: [Color(0xFF007AFF), Color(0xFF2F9BFF)],
    lightAccent: Color(0xFF007AFF),
  ),
  TelegramThemePreset(
    id: 'meadow',
    name: '电报绿',
    emoji: '🐤',
    patternAsset: 'assets/wallpapers/cats_and_dogs.svg',
    darkCanvas: Color(0xFF080B09),
    darkPatternColors: [Color(0xFF4ADE80), Color(0xFFA3E635), Color(0xFF2DD4BF)],
    darkSentBubbleColors: [Color(0xFF2E8B57), Color(0xFF56B870)],
    darkAccent: Color(0xFF4ADE80),
    lightCanvasColors: [Color(0xFFDBDDBB), Color(0xFF84B89B), Color(0xFFD5D88D)],
    lightPatternColor: Color(0xFF2B5B3F),
    lightSentBubbleColors: [Color(0xFF28965A), Color(0xFF47B872)],
    lightAccent: Color(0xFF28965A),
  ),
  TelegramThemePreset(
    id: 'arctic',
    name: '冰雪',
    emoji: '⛄',
    patternAsset: 'assets/wallpapers/snowflakes.svg',
    darkCanvas: Color(0xFF080A0F),
    darkPatternColors: [Color(0xFF60A5FA), Color(0xFF818CF8), Color(0xFF38BDF8)],
    darkSentBubbleColors: [Color(0xFF4B6CB7), Color(0xFF6E8EE6)],
    darkAccent: Color(0xFF6E9BFF),
    lightCanvasColors: [Color(0xFFD8E8F8), Color(0xFFE0E7FF), Color(0xFFCEE3F6)],
    lightPatternColor: Color(0xFF3D5A80),
    lightSentBubbleColors: [Color(0xFF3B6FD8), Color(0xFF638CEF)],
    lightAccent: Color(0xFF3B6FD8),
  ),
  TelegramThemePreset(
    id: 'aurora',
    name: '极光',
    emoji: '💎',
    patternAsset: 'assets/wallpapers/space.svg',
    darkCanvas: Color(0xFF080A0E),
    darkPatternColors: [Color(0xFF2DD4BF), Color(0xFF818CF8), Color(0xFF38BDF8)],
    darkSentBubbleColors: [Color(0xFF4A6CF7), Color(0xFF25B7C5)],
    darkAccent: Color(0xFF38BDF8),
    lightCanvasColors: [Color(0xFFCFEAF8), Color(0xFFD2F4EC), Color(0xFFDFDDFC)],
    lightPatternColor: Color(0xFF2A627A),
    lightSentBubbleColors: [Color(0xFF3B74E8), Color(0xFF1EA8B8)],
    lightAccent: Color(0xFF0EA5E9),
  ),
  TelegramThemePreset(
    id: 'academy',
    name: '数学',
    emoji: '🧑‍🏫',
    patternAsset: 'assets/wallpapers/math.svg',
    darkCanvas: Color(0xFF090B0C),
    darkPatternColors: [Color(0xFF5EEAD4), Color(0xFF38BDF8), Color(0xFFA7F3D0)],
    darkSentBubbleColors: [Color(0xFF3C7C7A), Color(0xFF4F9DA6)],
    darkAccent: Color(0xFF4FD1C5),
    lightCanvasColors: [Color(0xFFD7E8E6), Color(0xFFE4EFEA), Color(0xFFCEE2E5)],
    lightPatternColor: Color(0xFF2B5958),
    lightSentBubbleColors: [Color(0xFF2D7D7B), Color(0xFF439A97)],
    lightAccent: Color(0xFF2D7D7B),
  ),
  TelegramThemePreset(
    id: 'magic',
    name: '樱粉魔法',
    emoji: '🌷',
    patternAsset: 'assets/wallpapers/magic.svg',
    darkCanvas: Color(0xFF0C080C),
    darkPatternColors: [Color(0xFFF472B6), Color(0xFFC084FC), Color(0xFFFB923C)],
    darkSentBubbleColors: [Color(0xFF9D4EDD), Color(0xFFD95B96)],
    darkAccent: Color(0xFFF472B6),
    lightCanvasColors: [Color(0xFFFCE7F3), Color(0xFFF3E8FF), Color(0xFFFFE4E6)],
    lightPatternColor: Color(0xFF8B3A6B),
    lightSentBubbleColors: [Color(0xFF9333EA), Color(0xFFDB2777)],
    lightAccent: Color(0xFFDB2777),
  ),
  TelegramThemePreset(
    id: 'cosmic',
    name: '星际紫',
    emoji: '💜',
    patternAsset: 'assets/wallpapers/astronaut_cats.svg',
    darkCanvas: Color(0xFF0A080E),
    darkPatternColors: [Color(0xFFA78BFA), Color(0xFF60A5FA), Color(0xFFE879F9)],
    darkSentBubbleColors: [Color(0xFF6D4AFF), Color(0xFF9D5CE6)],
    darkAccent: Color(0xFFA78BFA),
    lightCanvasColors: [Color(0xFFEDE9FE), Color(0xFFE0E7FF), Color(0xFFF5D0FE)],
    lightPatternColor: Color(0xFF5B3A9E),
    lightSentBubbleColors: [Color(0xFF6D28D9), Color(0xFF9333EA)],
    lightAccent: Color(0xFF7C3AED),
  ),
  TelegramThemePreset(
    id: 'warm',
    name: '暖冬琥珀',
    emoji: '🎄',
    patternAsset: 'assets/wallpapers/christmas.svg',
    darkCanvas: Color(0xFF0C0907),
    darkPatternColors: [Color(0xFFFBBF24), Color(0xFFFB7185), Color(0xFFF59E0B)],
    darkSentBubbleColors: [Color(0xFFC86D3B), Color(0xFFE09145)],
    darkAccent: Color(0xFFF59E0B),
    lightCanvasColors: [Color(0xFFFEF3C7), Color(0xFFFFEDD5), Color(0xFFFEE2E2)],
    lightPatternColor: Color(0xFF8C4A1C),
    lightSentBubbleColors: [Color(0xFFD97706), Color(0xFFEA580C)],
    lightAccent: Color(0xFFD97706),
  ),
  TelegramThemePreset(
    id: 'games',
    name: '电玩霓虹',
    emoji: '🎮',
    patternAsset: 'assets/wallpapers/games.svg',
    darkCanvas: Color(0xFF09090C),
    darkPatternColors: [Color(0xFF60A5FA), Color(0xFFA855F7), Color(0xFFFB923C)],
    darkSentBubbleColors: [Color(0xFF7B4BFF), Color(0xFFE87A45)],
    darkAccent: Color(0xFF3390EC),
    lightCanvasColors: [Color(0xFFDFE8F6), Color(0xFFEBE4FA), Color(0xFFFCE8DC)],
    lightPatternColor: Color(0xFF3E4C6B),
    lightSentBubbleColors: [Color(0xFF5B5CE6), Color(0xFF2E8BFF)],
    lightAccent: Color(0xFF007AFF),
  ),
];

TelegramThemePreset resolveTelegramTheme(String id) {
  for (final preset in telegramThemePresets) {
    if (preset.id == id) {
      return preset;
    }
  }
  return telegramThemePresets.last;
}
