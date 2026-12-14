import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum ChatContextMenuAction {
  copyImage,
  copy,
  selectText,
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
  final canOpenFolder = checkPlatformIsDesktop() && message.isFileBased && fileExists && isDirectLocalFilePath(primaryPath);
  final isImageMessage =
      (message.type == ChatMessageType.image || message.type == ChatMessageType.imageGroup) && fileExists;
  final canShare = !message.isFileBased || fileExists;
  final hasSelectableText = !message.isFileBased && message.textContent.trim().isNotEmpty;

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
      label: message.isFileBased ? '复制路径' : '复制全文',
      color: chatTheme.primaryText,
    ),
    if (hasSelectableText)
      _MenuItemSpec(
        action: ChatContextMenuAction.selectText,
        icon: LucideIcons.textCursorInput,
        label: '部分选中',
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

/// Opens a QQ-style full-text selection sheet with the entire message text
/// **pre-selected by default**, allowing users to either copy all with one tap
/// or drag the selection handles to pick an exact substring.
Future<void> showFullTextSelectionSheet(BuildContext context, String text) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _FullTextSelectionSheet(text: text),
  );
}

class _FullTextSelectionSheet extends StatefulWidget {
  final String text;

  const _FullTextSelectionSheet({required this.text});

  @override
  State<_FullTextSelectionSheet> createState() => _FullTextSelectionSheetState();
}

class _FullTextSelectionSheetState extends State<_FullTextSelectionSheet> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.text);
    _focusNode = FocusNode();
    // Pre-select the entire text right after the sheet mounts (QQ-style default select-all).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      _selectAll();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _selectAll() {
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
  }

  Future<void> _copySelection() async {
    final sel = _controller.selection;
    final hasRange = sel.isValid && !sel.isCollapsed && sel.start >= 0 && sel.end <= _controller.text.length;
    final selectedText = hasRange ? _controller.text.substring(sel.start, sel.end) : _controller.text;
    final isAll = selectedText.length == _controller.text.length;
    await Clipboard.setData(ClipboardData(text: selectedText));
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xE622262E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text(
            isAll ? '已复制全文' : '已复制所选内容',
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          duration: const Duration(milliseconds: 1600),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.62;

    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, bottomInset + 12),
      child: ChatGlassContainer(
        borderRadius: BorderRadius.circular(22),
        boxShadow: chatTheme.floatingBarShadow,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: chatTheme.secondaryText.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Text(
                    '选择文字',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: chatTheme.primaryText,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '默认全选 · 可拖动两端微调',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: chatTheme.secondaryText,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _selectAll,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      '全选',
                      style: TextStyle(fontSize: 13, color: chatTheme.accentBlue, fontWeight: FontWeight.w500),
                    ),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: _copySelection,
                    style: FilledButton.styleFrom(
                      backgroundColor: chatTheme.accentBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    child: const Text('复制', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Divider(
                height: 1,
                thickness: ChatThemeData.hairlineBorderWidth,
                color: chatTheme.dividerColor,
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      textSelectionTheme: TextSelectionThemeData(
                        selectionColor: chatTheme.accentBlue.withValues(alpha: 0.32),
                        selectionHandleColor: chatTheme.accentBlue,
                      ),
                    ),
                    child: TextField(
                      controller: _controller,
                      focusNode: _focusNode,
                      readOnly: true,
                      showCursor: false,
                      maxLines: null,
                      enableInteractiveSelection: true,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 4),
                      ),
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.5,
                        color: chatTheme.primaryText,
                      ),
                    ),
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
