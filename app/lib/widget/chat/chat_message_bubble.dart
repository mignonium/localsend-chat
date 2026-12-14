import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_share_helper.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/chat/chat_context_menu.dart';
import 'package:localsend_app/widget/chat/chat_file_card.dart';
import 'package:localsend_app/widget/chat/chat_image_bubble.dart';
import 'package:localsend_app/widget/chat/chat_link_card.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

/// Renders one chat message row with Telegram gradient bubbles, inline timestamp + checkmarks,
/// centered frosted date capsule pill, context menu (copy image / native share / pin / favorite),
/// and 200ms easeOutQuart entrance animation.
class ChatMessageItem extends StatefulWidget {
  final ChatMessage message;
  final bool showTimestamp;
  final bool groupedWithPrevious;
  final bool groupedWithNext;
  final bool animateEntrance;
  final bool isHighlighted;
  final List<Color>? sentBubbleGradient;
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
    this.sentBubbleGradient,
    required this.onTogglePin,
    required this.onToggleFavorite,
    required this.onDelete,
    this.onRetry,
    super.key,
  });

  @override
  State<ChatMessageItem> createState() => _ChatMessageItemState();
}

class _ChatMessageItemState extends State<ChatMessageItem> {
  bool _menuOpen = false;

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final message = widget.message;
    final isSent = message.isSent;
    final bubbleRadius = ChatThemeData.bubbleBorderRadius(
      isSent: isSent,
      groupedWithPrevious: widget.groupedWithPrevious,
      groupedWithNext: widget.groupedWithNext,
    );

    final topSpacing = widget.showTimestamp
        ? 14.0
        : (widget.groupedWithPrevious ? ChatThemeData.consecutiveMessageGap : ChatThemeData.groupMessageGap);

    final contentWidget = switch (message.type) {
      ChatMessageType.text => _TextBubble(
        message: message,
        bubbleRadius: bubbleRadius,
        sentGradient: widget.sentBubbleGradient,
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
        onRetry: widget.onRetry,
        onRemove: widget.onDelete,
      ),
    };

    // File cards display status inline inside the card; other types show a clean micro-caption below.
    final showExternalStatus =
        isSent &&
        message.type != ChatMessageType.file &&
        (message.status == ChatMessageStatus.pendingOffline ||
            message.status == ChatMessageStatus.sending ||
            message.status == ChatMessageStatus.failed);

    final showBubbleHighlight = widget.isHighlighted || _menuOpen;

    Widget row = Padding(
      padding: EdgeInsets.only(top: topSpacing, left: 14, right: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showTimestamp)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: chatTheme.isDark ? Colors.black.withValues(alpha: 0.42) : Colors.black.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    _formatChatTimestamp(message.timestamp.toLocal()),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                      letterSpacing: 0.1,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          Align(
            alignment: isSent ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              padding: showBubbleHighlight ? const EdgeInsets.all(4) : EdgeInsets.zero,
              decoration: BoxDecoration(
                color: showBubbleHighlight
                    ? chatTheme.accentBlue.withValues(alpha: chatTheme.isDark ? 0.30 : 0.20)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: isSent ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onLongPressStart: (details) => _showContextMenu(context, details.globalPosition, haptic: true),
                    onSecondaryTapDown: (details) => _showContextMenu(context, details.globalPosition),
                    child: contentWidget,
                  ),
                  if (showExternalStatus || message.isPinned || (message.isFavorite && message.type != ChatMessageType.image && message.type != ChatMessageType.imageGroup))
                    Padding(
                      padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
                      child: _MessageMetaRow(
                        message: message,
                        showStatus: showExternalStatus,
                        onRetry: widget.onRetry,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (widget.animateEntrance) {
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

  Future<void> _showContextMenu(BuildContext context, Offset globalPosition, {bool haptic = false}) async {
    if (haptic && !checkPlatformIsDesktop()) {
      await HapticFeedback.mediumImpact();
    }
    if (!context.mounted) return;
    setState(() => _menuOpen = true);
    final selected = await showChatFrostedContextMenu(
      context: context,
      globalPosition: globalPosition,
      message: widget.message,
      canResend: widget.onRetry != null,
    );
    if (mounted) {
      setState(() => _menuOpen = false);
    }

    if (selected == null || !context.mounted) return;
    final message = widget.message;
    final primaryPath = message.primaryPath;
    switch (selected) {
      case ChatContextMenuAction.copyImage:
        if (primaryPath != null) {
          final ok = await copyChatImageToClipboard(primaryPath);
          if (context.mounted) {
            _showToast(context, ok ? '已复制图片到剪贴板' : '复制图片失败');
          }
        }
      case ChatContextMenuAction.copy:
        final copyText = message.isFileBased ? message.content.join('\n') : message.textContent;
        await Clipboard.setData(ClipboardData(text: copyText));
        if (context.mounted) {
          _showToast(context, message.isFileBased ? '已复制文件路径' : '已复制全文');
        }
      case ChatContextMenuAction.selectText:
        if (!message.isFileBased && message.textContent.isNotEmpty) {
          await showFullTextSelectionSheet(context, message.textContent);
        }
      case ChatContextMenuAction.share:
        await shareChatMessage(message, context: context);
      case ChatContextMenuAction.openFolder:
        if (primaryPath != null) {
          if (primaryPath.startsWith('content://')) {
            await openFolder(folderPath: primaryPath);
          } else {
            await openFolder(folderPath: p.dirname(primaryPath), fileName: p.basename(primaryPath));
          }
        }
      case ChatContextMenuAction.togglePin:
        widget.onTogglePin();
      case ChatContextMenuAction.toggleFavorite:
        widget.onToggleFavorite();
      case ChatContextMenuAction.resend:
        widget.onRetry?.call();
      case ChatContextMenuAction.delete:
        widget.onDelete();
    }
  }

  void _showToast(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xE622262E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13)),
          duration: const Duration(milliseconds: 1600),
        ),
      );
  }
}

class _TextBubble extends StatelessWidget {
  final ChatMessage message;
  final BorderRadius bubbleRadius;
  final List<Color>? sentGradient;

  const _TextBubble({
    required this.message,
    required this.bubbleRadius,
    this.sentGradient,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final isSent = message.isSent;
    final localTime = message.timestamp.toLocal();
    final timeStr = '${localTime.hour.toString().padLeft(2, '0')}:${localTime.minute.toString().padLeft(2, '0')}';

    final BoxDecoration decoration;
    if (isSent) {
      final colors = sentGradient != null && sentGradient!.length >= 2
          ? sentGradient!
          : [chatTheme.sentBubbleBackground, chatTheme.sentBubbleBackground];
      decoration = BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: bubbleRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: chatTheme.isDark ? 0.28 : 0.12),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      );
    } else {
      decoration = BoxDecoration(
        color: chatTheme.isDark ? const Color(0xEB1E242E) : Colors.white.withValues(alpha: 0.94),
        borderRadius: bubbleRadius,
        border: Border.all(
          color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
          width: 0.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: chatTheme.isDark ? 0.24 : 0.08),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      );
    }

    final timeColor = isSent
        ? Colors.white.withValues(alpha: 0.78)
        : (chatTheme.isDark ? Colors.white.withValues(alpha: 0.52) : const Color(0xFF707882));

    return Container(
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.fromLTRB(13, 8, 11, 7),
      decoration: decoration,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1.0,
            child: checkPlatformIsDesktop()
                ? SelectableText(
                    message.textContent,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.36,
                      color: isSent ? Colors.white : chatTheme.receivedBubbleText,
                    ),
                  )
                // On mobile/tablet (Android & iPadOS), render plain Text so long-pressing anywhere on the
                // bubble highlights the entire message and opens our QQ-style frosted action menu
                // (with "复制全文" and "部分选中" pre-selected all) instead of single-word system selection.
                : Text(
                    message.textContent,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.36,
                      color: isSent ? Colors.white : chatTheme.receivedBubbleText,
                    ),
                  ),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                timeStr,
                style: TextStyle(
                  fontSize: 10.5,
                  color: timeColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (isSent) ...[
                const SizedBox(width: 3),
                Icon(
                  switch (message.status) {
                    ChatMessageStatus.success => LucideIcons.checkCheck,
                    ChatMessageStatus.sending => LucideIcons.check,
                    ChatMessageStatus.pendingOffline => LucideIcons.clock,
                    ChatMessageStatus.failed => LucideIcons.circleAlert,
                  },
                  size: 12,
                  color: message.status == ChatMessageStatus.failed ? const Color(0xFFFFD1CE) : timeColor,
                ),
              ],
            ],
          ),
        ],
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: chatTheme.isDark ? Colors.black.withValues(alpha: 0.36) : Colors.white.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (message.isPinned) ...[
            Icon(LucideIcons.pin, size: 11, color: chatTheme.accentBlue),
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
                style: TextStyle(fontSize: 11, color: chatTheme.secondaryText),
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
      ),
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
    return '今天 $hh:$mm';
  }
  if (dayDiff == 1) {
    return '昨天 $hh:$mm';
  }
  if (localTime.year == now.year) {
    return '${localTime.month}月${localTime.day}日 $hh:$mm';
  }
  return '${localTime.year}年${localTime.month}月${localTime.day}日 $hh:$mm';
}
