import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/config/telegram_themes.dart';
import 'package:localsend_app/provider/chat/chat_appearance_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/widget/chat/telegram_wallpaper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// 1:1 Telegram-style "浏览主题" page with 3x3 animated pattern theme cards,
/// live gradient chat preview, day/night toggle, pattern intensity slider,
/// custom photo wallpaper picker, and silent-receive preference.
class ChatThemesPage extends StatefulWidget {
  const ChatThemesPage({super.key});

  @override
  State<ChatThemesPage> createState() => _ChatThemesPageState();
}

class _ChatThemesPageState extends State<ChatThemesPage> with Refena {
  Future<void> _pickCustomWallpaper() async {
    const typeGroup = XTypeGroup(
      label: '图片',
      extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp'],
    );
    final file = await openFile(acceptedTypeGroups: const [typeGroup]);
    if (file == null || file.path.isEmpty) return;
    await ref.redux(chatAppearanceProvider).dispatchAsync(SetCustomWallpaperAction(file.path));
  }

  Future<void> _toggleDayNight(bool currentlyDark) async {
    await ref.notifier(settingsProvider).setTheme(currentlyDark ? ThemeMode.light : ThemeMode.dark);
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(chatAppearanceProvider);
    final chatTheme = ChatThemeData.of(context);
    final isDark = chatTheme.isDark;
    final activePreset = appearance.preset;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0A0C10) : const Color(0xFFF2F4F7),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: Padding(
          padding: const EdgeInsets.all(8),
          child: ChatGlassContainer(
            borderRadius: BorderRadius.circular(999),
            child: IconButton(
              padding: EdgeInsets.zero,
              icon: Icon(LucideIcons.arrowLeft, size: 19, color: chatTheme.primaryText),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
        ),
        centerTitle: true,
        title: Text(
          '浏览主题',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: chatTheme.primaryText,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: ChatGlassContainer(
              borderRadius: BorderRadius.circular(999),
              child: IconButton(
                tooltip: isDark ? '切换日间模式' : '切换夜间模式',
                icon: Icon(
                  isDark ? LucideIcons.sun : LucideIcons.moon,
                  size: 18,
                  color: chatTheme.primaryText,
                ),
                onPressed: () => unawaited(_toggleDayNight(isDark)),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          // 1. 3x3 Official Telegram Theme Grid (1:1 matching user's Telegram screenshot)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF151820) : Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: chatTheme.glassBorder, width: ChatThemeData.hairlineBorderWidth),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '选择主题',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: activePreset.accentColor(isDark),
                  ),
                ),
                const SizedBox(height: 12),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 0.78,
                  ),
                  itemCount: telegramThemePresets.length,
                  itemBuilder: (context, index) {
                    final preset = telegramThemePresets[index];
                    final isSelected = !appearance.hasValidCustomWallpaper && appearance.themeId == preset.id;
                    return _TelegramThemeCard(
                      preset: preset,
                      isDark: isDark,
                      isSelected: isSelected,
                      onTap: () {
                        unawaited(
                          ref.redux(chatAppearanceProvider).dispatchAsync(SelectTelegramThemeAction(preset.id)),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // 2. Live Telegram Preview Strip (exact preview of selected pattern & gradient bubbles!)
          ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: SizedBox(
              height: 166,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  TelegramWallpaper(
                    preset: activePreset,
                    isDark: isDark,
                    patternOpacity: appearance.patternOpacity,
                    customWallpaperPath: appearance.customWallpaperPath,
                    tileWidth: 320,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xEB1E242E) : Colors.white.withValues(alpha: 0.94),
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(18),
                                topRight: Radius.circular(18),
                                bottomRight: Radius.circular(18),
                                bottomLeft: Radius.circular(6),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '早上好！文件已静默发过去了 👋',
                                  style: TextStyle(fontSize: 13.5, color: chatTheme.primaryText),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '19:00',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: chatTheme.secondaryText,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: activePreset.sentBubbleColors(isDark),
                              ),
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(18),
                                topRight: Radius.circular(18),
                                bottomLeft: Radius.circular(18),
                                bottomRight: Radius.circular(6),
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '收到，完全不用弹窗点确认 😎',
                                  style: TextStyle(fontSize: 13.5, color: Colors.white),
                                ),
                                SizedBox(width: 8),
                                Text(
                                  '19:15 ✓✓',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: Color(0xCCFFFFFF),
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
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

          const SizedBox(height: 16),

          // 3. Customization Controls (Opacity + Local Photo Wallpaper + Silent Receive Policy)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF151820) : Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: chatTheme.glassBorder, width: ChatThemeData.hairlineBorderWidth),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '个性化壁纸与直收设置',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: activePreset.accentColor(isDark),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text('暗纹可见度', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
                    Expanded(
                      child: Slider(
                        value: appearance.patternOpacity,
                        min: 0.06,
                        max: 0.42,
                        activeColor: activePreset.accentColor(isDark),
                        onChanged: (v) {
                          unawaited(ref.redux(chatAppearanceProvider).dispatchAsync(SetPatternOpacityAction(v)));
                        },
                      ),
                    ),
                    SizedBox(
                      width: 36,
                      child: Text(
                        '${(appearance.patternOpacity * 100).round()}%',
                        textAlign: TextAlign.right,
                        style: chatTheme.tabularMetaStyle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => unawaited(_pickCustomWallpaper()),
                      icon: const Icon(LucideIcons.image, size: 16),
                      label: const Text('选择本地图片作壁纸'),
                    ),
                    if (appearance.hasValidCustomWallpaper)
                      TextButton.icon(
                        onPressed: () => unawaited(ref.redux(chatAppearanceProvider).dispatchAsync(SetCustomWallpaperAction(null))),
                        icon: const Icon(LucideIcons.x, size: 15),
                        label: const Text('恢复矢量暗纹'),
                      ),
                  ],
                ),
                const Divider(height: 24),
                Text('接收模式（个人自用建议保持“全部静默直收”）', style: TextStyle(fontSize: 12.5, color: chatTheme.secondaryText)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in ChatSilentReceiveMode.values)
                      ChoiceChip(
                        label: Text(mode.label, style: const TextStyle(fontSize: 12)),
                        selected: appearance.silentReceiveMode == mode,
                        onSelected: (_) {
                          unawaited(ref.redux(chatAppearanceProvider).dispatchAsync(SetSilentReceiveModeAction(mode)));
                        },
                      ),
                  ],
                ),
                const Divider(height: 24),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: activePreset.accentColor(isDark),
                  title: Text(
                    '后台常驻保持在线（联网即收）',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: chatTheme.primaryText),
                  ),
                  subtitle: Text(
                    '手机切到后台/锁屏时通过前台常驻服务保持 Wi-Fi 与接收端口在线（小米/澎湃 OS 建议在系统省电策略中设为“无限制”）；电脑端关闭窗口后最小化托盘即可后台常驻。',
                    style: TextStyle(fontSize: 12, color: chatTheme.secondaryText, height: 1.35),
                  ),
                  value: appearance.backgroundKeepAlive,
                  onChanged: (enabled) {
                    unawaited(ref.redux(chatAppearanceProvider).dispatchAsync(SetBackgroundKeepAliveAction(enabled)));
                  },
                ),
                const Divider(height: 16),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: activePreset.accentColor(isDark),
                  title: Text(
                    '局域网剪贴板互通（类似苹果隔空粘贴）',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: chatTheme.primaryText),
                  ),
                  subtitle: Text(
                    '电脑按 Ctrl+C 自动静默写入在线手机剪贴板；手机在任意软件选字点“传到电脑”或切回本应用时自动写入电脑剪贴板（纯局域网加密，不刷屏聊天记录）。',
                    style: TextStyle(fontSize: 12, color: chatTheme.secondaryText, height: 1.35),
                  ),
                  value: appearance.clipboardSyncEnabled,
                  onChanged: (enabled) {
                    unawaited(ref.redux(chatAppearanceProvider).dispatchAsync(SetClipboardSyncAction(enabled)));
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TelegramThemeCard extends StatelessWidget {
  final TelegramThemePreset preset;
  final bool isDark;
  final bool isSelected;
  final VoidCallback onTap;

  const _TelegramThemeCard({
    required this.preset,
    required this.isDark,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = isSelected ? preset.accentColor(isDark) : (isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.08));

    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor, width: isSelected ? 2.2 : 1.0),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              fit: StackFit.expand,
              children: [
                TelegramWallpaper(
                  preset: preset,
                  isDark: isDark,
                  patternOpacity: 0.34,
                  tileWidth: 220,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
                  child: Column(
                    children: [
                      // Mini sent gradient bubble
                      Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          width: 58,
                          height: 22,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: preset.sentBubbleColors(isDark),
                            ),
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(11),
                              topRight: Radius.circular(11),
                              bottomLeft: Radius.circular(11),
                              bottomRight: Radius.circular(3),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      // Mini received bubble
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          width: 56,
                          height: 22,
                          decoration: BoxDecoration(
                            color: isDark ? const Color(0xE6262C36) : Colors.white.withValues(alpha: 0.92),
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(11),
                              topRight: Radius.circular(11),
                              bottomRight: Radius.circular(11),
                              bottomLeft: Radius.circular(3),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(preset.emoji, style: const TextStyle(fontSize: 22)),
                      const SizedBox(height: 2),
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
