import 'dart:ui';

import 'package:flutter/material.dart';

/// macOS / iOS native glassmorphism design system for ChatPage (iMessage + Finder inspired).
///
/// Adapts automatically to light (default priority) and dark mode across Windows, macOS,
/// Linux, Android, and iOS.
@immutable
class ChatThemeData {
  final Brightness brightness;

  // Canvas & surfaces
  final Color scaffoldBackground;
  final Color glassSurface;
  final Color glassBorder;
  final Color cardBackground;
  final Color cardBorder;
  final Color cardHoverOverlay;
  final Color dividerColor;

  // iMessage bubbles
  final Color sentBubbleBackground;
  final Color sentBubbleText;
  final Color sentBubbleSubtext;
  final Color receivedBubbleBackground;
  final Color receivedBubbleText;
  final Color receivedBubbleSubtext;

  // Typography & semantic accents
  final Color primaryText;
  final Color secondaryText;
  final Color timestampText;
  final Color accentBlue;
  final Color onlineGreen;
  final Color offlineAmber;
  final Color failedRed;
  final Color expiredBackground;
  final Color expiredForeground;

  // Shadows
  final List<BoxShadow> mediaShadow;
  final List<BoxShadow> cardShadow;
  final List<BoxShadow> floatingBarShadow;

  const ChatThemeData({
    required this.brightness,
    required this.scaffoldBackground,
    required this.glassSurface,
    required this.glassBorder,
    required this.cardBackground,
    required this.cardBorder,
    required this.cardHoverOverlay,
    required this.dividerColor,
    required this.sentBubbleBackground,
    required this.sentBubbleText,
    required this.sentBubbleSubtext,
    required this.receivedBubbleBackground,
    required this.receivedBubbleText,
    required this.receivedBubbleSubtext,
    required this.primaryText,
    required this.secondaryText,
    required this.timestampText,
    required this.accentBlue,
    required this.onlineGreen,
    required this.offlineAmber,
    required this.failedRed,
    required this.expiredBackground,
    required this.expiredForeground,
    required this.mediaShadow,
    required this.cardShadow,
    required this.floatingBarShadow,
  });

  bool get isDark => brightness == Brightness.dark;

  // Shared geometry & motion tokens (sigma 14 delivers smooth frosted glass at 1/4 GPU blur cost)
  static const double glassBlurSigma = 14.0;
  static const double hairlineBorderWidth = 0.6;
  static const double bubbleRadiusLarge = 18.0;
  static const double bubbleRadiusTight = 6.0;
  static const double consecutiveMessageGap = 4.0;
  static const double groupMessageGap = 12.0;
  static const double mediaRadius = 16.0;
  static const double cardRadius = 16.0;
  static const double inputBarRadius = 24.0;
  static const double inputBarMargin = 12.0;
  static const Duration messageEnterDuration = Duration(milliseconds: 200);
  static const Curve messageEnterCurve = Curves.easeOutQuart;
  static const double messageEnterSlideY = 0.15;
  static const Duration timestampGroupThreshold = Duration(minutes: 5);

  static const ChatThemeData light = ChatThemeData(
    brightness: Brightness.light,
    scaffoldBackground: Color(0xFFF5F5F7),
    glassSurface: Color(0xB8FFFFFF), // white @ 0.72
    glassBorder: Color(0x14000000), // black @ ~0.08 (0.5px hairline)
    cardBackground: Color(0xFFFFFFFF),
    cardBorder: Color(0x14000000),
    cardHoverOverlay: Color(0x0A000000),
    dividerColor: Color(0x12000000),
    sentBubbleBackground: Color(0xFF007AFF),
    sentBubbleText: Color(0xFFFFFFFF),
    sentBubbleSubtext: Color(0xCCFFFFFF),
    receivedBubbleBackground: Color(0xFFE9E9EB),
    receivedBubbleText: Color(0xFF1D1D1F),
    receivedBubbleSubtext: Color(0xFF6E6E73),
    primaryText: Color(0xFF1D1D1F),
    secondaryText: Color(0xFF6E6E73),
    timestampText: Color(0xFF86868B),
    accentBlue: Color(0xFF007AFF),
    onlineGreen: Color(0xFF34C759),
    offlineAmber: Color(0xFFFF9500),
    failedRed: Color(0xFFFF3B30),
    expiredBackground: Color(0xFFE5E5EA),
    expiredForeground: Color(0xFF8E8E93),
    mediaShadow: [
      BoxShadow(
        color: Color(0x1A000000),
        blurRadius: 18,
        spreadRadius: -2,
        offset: Offset(0, 6),
      ),
      BoxShadow(
        color: Color(0x0D000000),
        blurRadius: 4,
        offset: Offset(0, 1),
      ),
    ],
    cardShadow: [
      BoxShadow(
        color: Color(0x12000000),
        blurRadius: 14,
        spreadRadius: -2,
        offset: Offset(0, 4),
      ),
      BoxShadow(
        color: Color(0x08000000),
        blurRadius: 3,
        offset: Offset(0, 1),
      ),
    ],
    floatingBarShadow: [
      BoxShadow(
        color: Color(0x18000000),
        blurRadius: 24,
        spreadRadius: -4,
        offset: Offset(0, 8),
      ),
    ],
  );

  static const ChatThemeData dark = ChatThemeData(
    brightness: Brightness.dark,
    scaffoldBackground: Color(0xFF1C1C1E),
    glassSurface: Color(0xBF1C1C1E), // #1C1C1E @ 0.75
    glassBorder: Color(0x1FFFFFFF), // white @ ~0.12 (0.5px hairline)
    cardBackground: Color(0xFF2C2C2E),
    cardBorder: Color(0x1FFFFFFF),
    cardHoverOverlay: Color(0x14FFFFFF),
    dividerColor: Color(0x1AFFFFFF),
    sentBubbleBackground: Color(0xFF0A84FF),
    sentBubbleText: Color(0xFFFFFFFF),
    sentBubbleSubtext: Color(0xCCFFFFFF),
    receivedBubbleBackground: Color(0xFF2C2C2E),
    receivedBubbleText: Color(0xFFF5F5F7),
    receivedBubbleSubtext: Color(0xFFAEAEB2),
    primaryText: Color(0xFFF5F5F7),
    secondaryText: Color(0xFFAEAEB2),
    timestampText: Color(0xFF86868B),
    accentBlue: Color(0xFF0A84FF),
    onlineGreen: Color(0xFF30D158),
    offlineAmber: Color(0xFFFF9F0A),
    failedRed: Color(0xFFFF453A),
    expiredBackground: Color(0xFF3A3A3C),
    expiredForeground: Color(0xFF8E8E93),
    mediaShadow: [
      BoxShadow(
        color: Color(0x55000000),
        blurRadius: 20,
        spreadRadius: -2,
        offset: Offset(0, 8),
      ),
    ],
    cardShadow: [
      BoxShadow(
        color: Color(0x40000000),
        blurRadius: 16,
        spreadRadius: -2,
        offset: Offset(0, 4),
      ),
    ],
    floatingBarShadow: [
      BoxShadow(
        color: Color(0x59000000),
        blurRadius: 28,
        spreadRadius: -4,
        offset: Offset(0, 10),
      ),
    ],
  );

  /// Resolves the appropriate macOS chat theme from [BuildContext], prioritizing light mode by default.
  static ChatThemeData of(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return brightness == Brightness.dark ? dark : light;
  }

  /// Computes iMessage-style bubble border radius:
  /// 18px outer corners with 6px pinched edge corners when grouped with consecutive
  /// messages from the same sender.
  static BorderRadius bubbleBorderRadius({
    required bool isSent,
    required bool groupedWithPrevious,
    required bool groupedWithNext,
  }) {
    const large = Radius.circular(bubbleRadiusLarge);
    const tight = Radius.circular(bubbleRadiusTight);

    if (isSent) {
      return BorderRadius.only(
        topLeft: large,
        bottomLeft: large,
        topRight: groupedWithPrevious ? tight : large,
        bottomRight: groupedWithNext ? tight : large,
      );
    }
    return BorderRadius.only(
      topRight: large,
      bottomRight: large,
      topLeft: groupedWithPrevious ? tight : large,
      bottomLeft: groupedWithNext ? tight : large,
    );
  }

  TextStyle get timestampStyle => TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w500,
    color: timestampText,
    letterSpacing: 0.1,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  TextStyle get tabularMetaStyle => TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    color: secondaryText,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

/// Reusable Telegram / iOS Liquid Glass container (`BackdropFilter` + specular top highlight rim).
/// Set [enableBlur] to `false` for secondary pills to avoid stacking excessive GPU blur passes.
class ChatGlassContainer extends StatelessWidget {
  final Widget child;
  final BorderRadius? borderRadius;
  final BoxBorder? border;
  final EdgeInsetsGeometry? padding;
  final List<BoxShadow>? boxShadow;
  final Color? colorOverride;
  final bool enableBlur;

  const ChatGlassContainer({
    required this.child,
    this.borderRadius,
    this.border,
    this.padding,
    this.boxShadow,
    this.colorOverride,
    this.enableBlur = true,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final effectiveRadius = borderRadius ?? BorderRadius.zero;
    final baseSurface = colorOverride ??
        (chatTheme.isDark
            ? (enableBlur ? const Color(0xD1161B24) : const Color(0xEB181E28))
            : (enableBlur ? const Color(0xD9FFFFFF) : const Color(0xF2FFFFFF)));
    final effectiveBorder =
        border ??
        Border.all(
          color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.14) : Colors.black.withValues(alpha: 0.08),
          width: ChatThemeData.hairlineBorderWidth,
        );

    final innerContent = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: baseSurface,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: chatTheme.isDark
              ? [
                  Colors.white.withValues(alpha: 0.08),
                  Colors.white.withValues(alpha: 0.02),
                ]
              : [
                  Colors.white.withValues(alpha: 0.38),
                  Colors.white.withValues(alpha: 0.08),
                ],
        ),
        borderRadius: effectiveRadius,
        border: effectiveBorder,
      ),
      child: child,
    );

    return Container(
      decoration: BoxDecoration(
        borderRadius: effectiveRadius,
        boxShadow: boxShadow,
      ),
      child: ClipRRect(
        borderRadius: effectiveRadius,
        child: enableBlur
            ? BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: ChatThemeData.glassBlurSigma,
                  sigmaY: ChatThemeData.glassBlurSigma,
                ),
                child: innerContent,
              )
            : innerContent,
      ),
    );
  }
}
