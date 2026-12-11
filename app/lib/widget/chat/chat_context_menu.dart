import 'package:flutter/material.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum ChatContextMenuAction {
  copyImage,
  copy,
  share,
  openFolder,
  togglePin,
  toggleFavorite,
  resend,
  delete,
}

/// Displays a macOS frosted-glass popover menu anchored near [globalPosition]
/// for desktop right-click and mobile long-press interactions.
Future<ChatContextMenuAction?> showChatFrostedContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required ChatMessage message,
  required bool canResend,
}) async {
  final chatTheme = ChatThemeData.of(context);
  final screenSize = MediaQuery.sizeOf(context);
  final primaryPath = message.primaryPath;
  final fileExists = primaryPath != null && checkLocalPathExistsSync(primaryPath);
  final canOpenFolder = message.isFileBased && fileExists;
  final isImageMessage =
      (message.type == ChatMessageType.image || message.type == ChatMessageType.imageGroup) && fileExists;
  final canShare = !message.isFileBased || fileExists;

  final items = <_MenuItemSpec>[
    if (isImageMessage)
      _MenuItemSpec(
        action: ChatContextMenuAction.copyImage,
        icon: LucideIcons.image,
        label: '复制图片',
        color: chatTheme.accentBlue,
      ),
    _MenuItemSpec(
      action: ChatContextMenuAction.copy,
      icon: LucideIcons.copy,
      label: message.isFileBased ? '复制路径' : '复制',
      color: chatTheme.primaryText,
    ),
    if (canShare)
      _MenuItemSpec(
        action: ChatContextMenuAction.share,
        icon: LucideIcons.share2,
        label: '分享 / 转发',
        color: chatTheme.primaryText,
      ),
    if (canOpenFolder)
      _MenuItemSpec(
        action: ChatContextMenuAction.openFolder,
        icon: LucideIcons.folderOpen,
        label: '打开所在文件夹',
        color: chatTheme.primaryText,
      ),
    _MenuItemSpec(
      action: ChatContextMenuAction.togglePin,
      icon: LucideIcons.pin,
      label: message.isPinned ? '取消置顶' : '置顶',
      color: message.isPinned ? chatTheme.accentBlue : chatTheme.primaryText,
    ),
    _MenuItemSpec(
      action: ChatContextMenuAction.toggleFavorite,
      icon: LucideIcons.star,
      label: message.isFavorite ? '取消收藏' : '收藏',
      color: message.isFavorite ? chatTheme.offlineAmber : chatTheme.primaryText,
    ),
    if (canResend)
      _MenuItemSpec(
        action: ChatContextMenuAction.resend,
        icon: LucideIcons.refreshCw,
        label: '重新发送',
        color: chatTheme.accentBlue,
      ),
    _MenuItemSpec(
      action: ChatContextMenuAction.delete,
      icon: LucideIcons.trash2,
      label: '删除记录',
      color: chatTheme.failedRed,
      isDestructive: true,
    ),
  ];

  const menuWidth = 196.0;
  const itemHeight = 38.0;
  final estimatedHeight = items.length * itemHeight + 20.0;
  const edgePadding = 12.0;

  double left = globalPosition.dx;
  if (left + menuWidth + edgePadding > screenSize.width) {
    left = screenSize.width - menuWidth - edgePadding;
  }
  if (left < edgePadding) {
    left = edgePadding;
  }

  double top = globalPosition.dy;
  if (top + estimatedHeight + edgePadding > screenSize.height) {
    top = screenSize.height - estimatedHeight - edgePadding;
  }
  if (top < edgePadding) {
    top = edgePadding;
  }

  return showGeneralDialog<ChatContextMenuAction>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: Colors.black.withValues(alpha: chatTheme.isDark ? 0.22 : 0.08),
    transitionDuration: const Duration(milliseconds: 140),
    pageBuilder: (dialogContext, _, _) {
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            width: menuWidth,
            child: Material(
              color: Colors.transparent,
              child: ChatGlassContainer(
                borderRadius: BorderRadius.circular(14),
                boxShadow: chatTheme.floatingBarShadow,
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 5),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final item in items) ...[
                      if (item.isDestructive)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          child: Divider(
                            height: 1,
                            thickness: ChatThemeData.hairlineBorderWidth,
                            color: chatTheme.dividerColor,
                          ),
                        ),
                      _FrostedMenuRow(
                        item: item,
                        onTap: () => Navigator.of(dialogContext).pop(item.action),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          alignment: Alignment.topCenter,
          child: child,
        ),
      );
    },
  );
}

class _MenuItemSpec {
  final ChatContextMenuAction action;
  final IconData icon;
  final String label;
  final Color color;
  final bool isDestructive;

  const _MenuItemSpec({
    required this.action,
    required this.icon,
    required this.label,
    required this.color,
    this.isDestructive = false,
  });
}

class _FrostedMenuRow extends StatefulWidget {
  final _MenuItemSpec item;
  final VoidCallback onTap;

  const _FrostedMenuRow({
    required this.item,
    required this.onTap,
  });

  @override
  State<_FrostedMenuRow> createState() => _FrostedMenuRowState();
}

class _FrostedMenuRowState extends State<_FrostedMenuRow> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: _hovering ? chatTheme.cardHoverOverlay : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              Icon(widget.item.icon, size: 15, color: widget.item.color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: widget.item.color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
