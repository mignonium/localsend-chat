import 'package:flutter/material.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_search_helper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// macOS-inspired sliding segmented control (`全部` | `图片` | `文件` | `链接` | `收藏`).
class ChatSegmentedControl extends StatelessWidget {
  final ChatFilterTab selectedTab;
  final ValueChanged<ChatFilterTab> onChanged;

  const ChatSegmentedControl({
    required this.selectedTab,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    const tabs = ChatFilterTab.values;
    final selectedIndex = tabs.indexOf(selectedTab);
    final alignmentX = tabs.length <= 1 ? 0.0 : -1.0 + (2.0 * selectedIndex / (tabs.length - 1));

    return Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: chatTheme.glassBorder,
          width: ChatThemeData.hairlineBorderWidth,
        ),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            alignment: Alignment(alignmentX, 0),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: FractionallySizedBox(
              widthFactor: 1 / tabs.length,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: chatTheme.isDark ? const Color(0xFF3A3A3C) : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.10) : Colors.black.withValues(alpha: 0.06),
                    width: ChatThemeData.hairlineBorderWidth,
                  ),
                  boxShadow: chatTheme.isDark
                      ? const [
                          BoxShadow(
                            color: Color(0x33000000),
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ]
                      : const [
                          BoxShadow(
                            color: Color(0x14000000),
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final tab in tabs)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (tab != selectedTab) {
                        onChanged(tab);
                      }
                    },
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 160),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: tab == selectedTab ? FontWeight.w600 : FontWeight.w500,
                            color: tab == selectedTab ? chatTheme.primaryText : chatTheme.secondaryText,
                          ),
                          child: Text(tab.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Minimalist macOS Spotlight-style search bar used inside the frosted chat header.
class ChatSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final int? matchCount;
  final VoidCallback onClear;

  const ChatSearchBar({
    required this.controller,
    required this.focusNode,
    required this.onClear,
    this.matchCount,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final hasQuery = controller.text.trim().isNotEmpty;

    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: chatTheme.glassBorder,
          width: ChatThemeData.hairlineBorderWidth,
        ),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.search, size: 14, color: chatTheme.timestampText),
          const SizedBox(width: 7),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              style: TextStyle(fontSize: 13, color: chatTheme.primaryText),
              cursorColor: chatTheme.accentBlue,
              decoration: InputDecoration(
                hintText: '搜索聊天内容、文件名或链接...',
                hintStyle: TextStyle(fontSize: 13, color: chatTheme.timestampText),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                fillColor: Colors.transparent,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
          ),
          if (hasQuery && matchCount != null) ...[
            Text(
              '$matchCount 条',
              style: TextStyle(
                fontSize: 11,
                color: chatTheme.timestampText,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 6),
          ],
          if (hasQuery)
            GestureDetector(
              onTap: onClear,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: chatTheme.timestampText.withValues(alpha: 0.25),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(LucideIcons.x, size: 11, color: chatTheme.primaryText),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Minimalist frosted-glass banner displayed below the top bar when a session has pinned messages.
/// Clicking smoothly scrolls to and highlights the pinned message (cycling when multiple exist).
class ChatPinnedBanner extends StatelessWidget {
  final List<ChatMessage> pinnedMessages;
  final int activeIndex;
  final VoidCallback onTapBanner;
  final VoidCallback onUnpinActive;

  const ChatPinnedBanner({
    required this.pinnedMessages,
    required this.activeIndex,
    required this.onTapBanner,
    required this.onUnpinActive,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    if (pinnedMessages.isEmpty) {
      return const SizedBox.shrink();
    }

    final chatTheme = ChatThemeData.of(context);
    final safeIndex = activeIndex.clamp(0, pinnedMessages.length - 1);
    final activeMessage = pinnedMessages[safeIndex];
    final preview = buildPinnedMessagePreview(activeMessage);

    return ChatGlassContainer(
      border: Border(
        bottom: BorderSide(
          color: chatTheme.glassBorder,
          width: ChatThemeData.hairlineBorderWidth,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTapBanner,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: chatTheme.accentBlue.withValues(alpha: chatTheme.isDark ? 0.22 : 0.12),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      alignment: Alignment.center,
                      child: Icon(LucideIcons.pin, size: 13, color: chatTheme.accentBlue),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '置顶消息',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: chatTheme.accentBlue,
                                  height: 1.15,
                                ),
                              ),
                              if (pinnedMessages.length > 1) ...[
                                const SizedBox(width: 5),
                                Text(
                                  '${safeIndex + 1}/${pinnedMessages.length}',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: chatTheme.timestampText,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                    height: 1.15,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 1),
                          Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: chatTheme.primaryText,
                              height: 1.25,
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
          const SizedBox(width: 6),
          Tooltip(
            message: '取消置顶',
            child: InkWell(
              onTap: onUnpinActive,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Icon(LucideIcons.x, size: 14, color: chatTheme.secondaryText),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
