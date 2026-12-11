import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/widget/chat/chat_context_menu.dart';
import 'package:localsend_app/widget/chat/chat_file_card.dart';
import 'package:localsend_app/widget/chat/chat_image_bubble.dart';
import 'package:localsend_app/widget/chat/chat_link_card.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

/// Renders one chat message row with iMessage grouping geometry, optional 5-minute timestamp
/// header, delivery status caption, context menu, and 200ms easeOutQuart entrance animation.
class ChatMessageItem extends StatelessWidget {
  final ChatMessage message;
  final bool showTimestamp;
  final bool groupedWithPrevious;
  final bool groupedWithNext;
  final bool animateEntrance;
  final bool isHighlighted;
  final VoidCallback onTogglePin;
  final VoidCallback onToggleFavorite;
  final VoidCallback onDelete;
  final VoidCallback? onRetry;

  const ChatMessageItem({
    required this.message,
    required this.showTimestamp,
    required this.groupedWithPrevious,
    required this.groupedWithNext,
    required this.animateEntrance,
    this.isHighlighted = false,
    required this.onTogglePin,
    required this.onToggleFavorite,
    required this.onDelete,
    this.onRetry,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final isSent = message.isSent;
    final bubbleRadius = ChatThemeData.bubbleBorderRadius(
      isSent: isSent,
      groupedWithPrevious: groupedWithPrevious,
      groupedWithNext: groupedWithNext,
    );

    final topSpacing = showTimestamp
        ? 14.0
        : (groupedWithPrevious ? ChatThemeData.consecutiveMessageGap : ChatThemeData.groupMessageGap);

    final contentWidget = switch (message.type) {
      ChatMessageType.text => _TextBubble(
        message: message,
        bubbleRadius: bubbleRadius,
      ),
      ChatMessageType.link => ChatLinkCard(
        message: message,
        bubbleRadius: bubbleRadius,
      ),
      ChatMessageType.image || ChatMessageType.imageGroup => ChatImageBubble(
        message: message,
      ),
      ChatMessageType.file => ChatFileCard(
        message: message,
        onRetry: onRetry,
        onRemove: onDelete,
      ),
    };

    // File cards display status inline inside the Finder card; other types show a clean micro-caption below.
    final showExternalStatus =
        isSent &&
        message.type != ChatMessageType.file &&
        (message.status == ChatMessageStatus.pendingOffline ||
            message.status == ChatMessageStatus.sending ||
            message.status == ChatMessageStatus.failed);

    Widget row = Padding(
      padding: EdgeInsets.only(top: topSpacing, left: 16, right: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showTimestamp)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Center(
                child: Text(
                  _formatChatTimestamp(message.timestamp.toLocal()),
                  style: chatTheme.timestampStyle,
                ),
              ),
            ),
          Align(
            alignment: isSent ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              padding: isHighlighted ? const EdgeInsets.all(4) : EdgeInsets.zero,
              decoration: BoxDecoration(
                color: isHighlighted ? chatTheme.accentBlue.withValues(alpha: chatTheme.isDark ? 0.24 : 0.14) : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: isSent ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onLongPressStart: (details) => _showContextMenu(context, details.globalPosition),
                    onSecondaryTapDown: (details) => _showContextMenu(context, details.globalPosition),
                    child: contentWidget,
                  ),
                  if (showExternalStatus || message.isPinned || message.isFavorite)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
                      child: _MessageMetaRow(
                        message: message,
                        showStatus: showExternalStatus,
                        onRetry: onRetry,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (animateEntrance) {
      row = row
          .animate()
          .fadeIn(
            duration: ChatThemeData.messageEnterDuration,
            curve: ChatThemeData.messageEnterCurve,
          )
          .slideY(
            begin: ChatThemeData.messageEnterSlideY,
            end: 0,
            duration: ChatThemeData.messageEnterDuration,
            curve: ChatThemeData.messageEnterCurve,
          );
    }

    return row;
  }

  Future<void> _showContextMenu(BuildContext context, Offset globalPosition) async {
    final selected = await showChatFrostedContextMenu(
      context: context,
      globalPosition: globalPosition,
      message: message,
      canResend: onRetry != null,
    );

    if (selected == null) return;
    final primaryPath = message.primaryPath;
    switch (selected) {
      case ChatContextMenuAction.copy:
        final copyText = message.isFileBased ? message.content.join('\n') : message.textContent;
        await Clipboard.setData(ClipboardData(text: copyText));
      case ChatContextMenuAction.openFolder:
        if (primaryPath != null) {
          if (primaryPath.startsWith('content://')) {
            await openFolder(folderPath: primaryPath);
          } else {
            await openFolder(folderPath: p.dirname(primaryPath), fileName: p.basename(primaryPath));
          }
        }
      case ChatContextMenuAction.togglePin:
        onTogglePin();
      case ChatContextMenuAction.toggleFavorite:
        onToggleFavorite();
      case ChatContextMenuAction.resend:
        onRetry?.call();
      case ChatContextMenuAction.delete:
        onDelete();
    }
  }
}

class _TextBubble extends StatelessWidget {
  final ChatMessage message;
  final BorderRadius bubbleRadius;

  const _TextBubble({
    required this.message,
    required this.bubbleRadius,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final isSent = message.isSent;

    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: isSent ? chatTheme.sentBubbleBackground : chatTheme.receivedBubbleBackground,
        borderRadius: bubbleRadius,
      ),
      child: SelectableText(
        message.textContent,
        style: TextStyle(
          fontSize: 15,
          height: 1.35,
          color: isSent ? chatTheme.sentBubbleText : chatTheme.receivedBubbleText,
        ),
      ),
    );
  }
}

class _MessageMetaRow extends StatelessWidget {
  final ChatMessage message;
  final bool showStatus;
  final VoidCallback? onRetry;

  const _MessageMetaRow({
    required this.message,
    required this.showStatus,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (message.isPinned) ...[
          Icon(LucideIcons.pin, size: 11, color: chatTheme.timestampText),
          const SizedBox(width: 4),
        ],
        if (message.isFavorite) ...[
          Icon(LucideIcons.star, size: 11, color: chatTheme.offlineAmber),
          const SizedBox(width: 4),
        ],
        if (showStatus)
          switch (message.status) {
            ChatMessageStatus.pendingOffline => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.clock, size: 11, color: chatTheme.offlineAmber),
                const SizedBox(width: 3),
                Text(
                  '等待对方上线',
                  style: TextStyle(fontSize: 11, color: chatTheme.offlineAmber, fontWeight: FontWeight.w500),
                ),
              ],
            ),
            ChatMessageStatus.sending => Text(
              '发送中...',
              style: TextStyle(fontSize: 11, color: chatTheme.timestampText),
            ),
            ChatMessageStatus.failed => GestureDetector(
              onTap: onRetry,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.circleAlert, size: 11, color: chatTheme.failedRed),
                    const SizedBox(width: 3),
                    Text(
                      '发送失败 · 点击重试',
                      style: TextStyle(fontSize: 11, color: chatTheme.failedRed, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
            ),
            ChatMessageStatus.success => const SizedBox.shrink(),
          },
      ],
    );
  }
}

String _formatChatTimestamp(DateTime localTime) {
  final now = DateTime.now();
  final hh = localTime.hour.toString().padLeft(2, '0');
  final mm = localTime.minute.toString().padLeft(2, '0');
  final todayStart = DateTime(now.year, now.month, now.day);
  final msgDayStart = DateTime(localTime.year, localTime.month, localTime.day);
  final dayDiff = todayStart.difference(msgDayStart).inDays;

  if (dayDiff == 0) {
    return '$hh:$mm';
  }
  if (dayDiff == 1) {
    return '昨天 $hh:$mm';
  }
  if (localTime.year == now.year) {
    return '${localTime.month}月${localTime.day}日 $hh:$mm';
  }
  return '${localTime.year}年${localTime.month}月${localTime.day}日 $hh:$mm';
}
