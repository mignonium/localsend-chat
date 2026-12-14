import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/chat_share_helper.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/chat/chat_image_preview_page.dart';
import 'package:localsend_app/widget/chat/desktop_file_drag_source.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Telegram-style borderless image / multi-image collage bubble with:
/// - 16px rounded corners + soft diffuse shadow
/// - Bottom-right translucent dark timestamp + delivery checkmark pill ON TOP of the image
/// - Desktop hover quick-action glass pill ("复制图片" & "分享")
/// - Hero-animated fullscreen preview
class ChatImageBubble extends StatefulWidget {
  final ChatMessage message;

  const ChatImageBubble({
    required this.message,
    super.key,
  });

  @override
  State<ChatImageBubble> createState() => _ChatImageBubbleState();
}

class _ChatImageBubbleState extends State<ChatImageBubble> {
  bool _hovering = false;
  bool _copiedFeedback = false;

  Future<void> _handleCopyImage(String path) async {
    final ok = await copyChatImageToClipboard(path);
    if (!mounted) return;
    if (ok) {
      setState(() => _copiedFeedback = true);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            backgroundColor: const Color(0xE622262E),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            content: const Text('已复制图片到剪贴板', style: TextStyle(color: Colors.white, fontSize: 13)),
            duration: const Duration(milliseconds: 1600),
          ),
        );
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (mounted) {
        setState(() => _copiedFeedback = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final paths = widget.message.filePaths;
    if (paths.isEmpty) {
      return const _ExpiredImageBox(width: 210, height: 140);
    }

    final Widget mediaContent;
    if (paths.length >= imageGroupMergeThreshold) {
      mediaContent = _ImageGridCollage(messageId: widget.message.id, paths: paths);
    } else if (paths.length > 1) {
      mediaContent = _CompactRowImages(messageId: widget.message.id, paths: paths);
    } else {
      mediaContent = _SingleImageView(
        messageId: widget.message.id,
        path: paths.first,
        allPaths: paths,
        index: 0,
      );
    }

    final primaryPath = paths.first;
    final primaryExists = checkLocalPathExistsSync(primaryPath);
    final isDesktop = checkPlatformIsDesktop();

    return MouseRegion(
      onEnter: (_) {
        if (isDesktop && !_hovering) setState(() => _hovering = true);
      },
      onExit: (_) {
        if (_hovering) setState(() => _hovering = false);
      },
      child: Stack(
        children: [
          mediaContent,
          // Bottom-right Telegram frosted time + checkmark badge over the image
          Positioned(
            right: 8,
            bottom: 8,
            child: IgnorePointer(
              child: _ImageTimeBadge(message: widget.message),
            ),
          ),
          // Desktop hover quick actions ("复制图片" & "分享")
          if (isDesktop && primaryExists)
            Positioned(
              top: 8,
              right: 8,
              child: AnimatedOpacity(
                opacity: _hovering ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 150),
                child: IgnorePointer(
                  ignoring: !_hovering,
                  child: ChatGlassContainer(
                    enableBlur: false,
                    colorOverride: const Color(0xCC141820),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.6),
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _MiniImageActionButton(
                          icon: _copiedFeedback ? LucideIcons.check : LucideIcons.copy,
                          tooltip: _copiedFeedback ? '已复制图片' : '复制图片',
                          color: _copiedFeedback ? const Color(0xFF30D158) : Colors.white,
                          onTap: () => _handleCopyImage(primaryPath),
                        ),
                        _MiniImageActionButton(
                          icon: LucideIcons.share2,
                          tooltip: '分享',
                          color: Colors.white,
                          onTap: () => shareChatMessage(widget.message, context: context),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ImageTimeBadge extends StatelessWidget {
  final ChatMessage message;

  const _ImageTimeBadge({required this.message});

  @override
  Widget build(BuildContext context) {
    final local = message.timestamp.toLocal();
    final timeStr = '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.54),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (message.isFavorite) ...[
            const Icon(LucideIcons.star, size: 10, color: Color(0xFFFFD60A)),
            const SizedBox(width: 3),
          ],
          Text(
            timeStr,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          if (message.isSent) ...[
            const SizedBox(width: 3),
            Icon(
              switch (message.status) {
                ChatMessageStatus.success => LucideIcons.checkCheck,
                ChatMessageStatus.sending => LucideIcons.check,
                ChatMessageStatus.pendingOffline => LucideIcons.clock,
                ChatMessageStatus.failed => LucideIcons.circleAlert,
              },
              size: 12,
              color: message.status == ChatMessageStatus.failed
                  ? const Color(0xFFFF6961)
                  : (message.status == ChatMessageStatus.pendingOffline ? const Color(0xFFFFB340) : Colors.white),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniImageActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onTap;

  const _MiniImageActionButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(icon, size: 14, color: color),
          ),
        ),
      ),
    );
  }
}

class _SingleImageView extends StatelessWidget {
  final String messageId;
  final String path;
  final List<String> allPaths;
  final int index;

  const _SingleImageView({
    required this.messageId,
    required this.path,
    required this.allPaths,
    required this.index,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final isDirect = isDirectLocalFilePath(path);
    final exists = isDirect && checkLocalPathExistsSync(path);

    if (!exists) {
      return const _ExpiredImageBox(width: 220, height: 150);
    }

    return DesktopFileDragSource(
      enabled: exists,
      paths: [path],
      child: Container(
        constraints: const BoxConstraints(
          maxWidth: 264,
          maxHeight: 330,
          minWidth: 118,
          minHeight: 96,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(ChatThemeData.mediaRadius),
          boxShadow: chatTheme.mediaShadow,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(ChatThemeData.mediaRadius),
          child: GestureDetector(
            onTap: () async => _openPreview(context, messageId, allPaths, index),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Hero(
                tag: ChatImagePreviewPage.heroTag(messageId, index),
                child: Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  cacheWidth: 640,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const _ExpiredImageBox(width: 220, height: 150),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactRowImages extends StatelessWidget {
  final String messageId;
  final List<String> paths;

  const _CompactRowImages({
    required this.messageId,
    required this.paths,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    const spacing = 3.0;
    final tileSize = paths.length == 2 ? 128.0 : 88.0;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(ChatThemeData.mediaRadius),
        boxShadow: chatTheme.mediaShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(ChatThemeData.mediaRadius),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < paths.length; i++) ...[
              if (i > 0) const SizedBox(width: spacing),
              _GridImageTile(
                messageId: messageId,
                path: paths[i],
                allPaths: paths,
                index: i,
                size: tileSize,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Compact rounded collage grid for batches of 4 or more images (2x2 for 4, 3-col mosaic for 5+).
/// Automatically stretches trailing rows (e.g. 5 images = 3 + 2 wide tiles) so there is never an empty gap.
class _ImageGridCollage extends StatelessWidget {
  final String messageId;
  final List<String> paths;

  const _ImageGridCollage({
    required this.messageId,
    required this.paths,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final crossAxisCount = paths.length == 4 ? 2 : 3;
    const spacing = 3.0;
    const maxVisible = 9;
    final visibleCount = paths.length > maxVisible ? maxVisible : paths.length;
    final overflowCount = paths.length - maxVisible;
    final gridWidth = crossAxisCount == 2 ? 256.0 : 276.0;
    final baseTileHeight = (gridWidth - spacing * (crossAxisCount - 1)) / crossAxisCount;
    final rows = (visibleCount / crossAxisCount).ceil();

    return Container(
      width: gridWidth,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(ChatThemeData.mediaRadius),
        boxShadow: chatTheme.mediaShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(ChatThemeData.mediaRadius),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int row = 0; row < rows; row++) ...[
              if (row > 0) const SizedBox(height: spacing),
              () {
                final startIdx = row * crossAxisCount;
                final remaining = visibleCount - startIdx;
                final colsInRow = remaining >= crossAxisCount ? crossAxisCount : remaining;
                final tileWidth = (gridWidth - spacing * (colsInRow - 1)) / colsInRow;
                final tileHeight = colsInRow == 1 ? baseTileHeight * 1.22 : (colsInRow == 2 && crossAxisCount == 3 ? baseTileHeight * 1.12 : baseTileHeight);
                return Row(
                  children: [
                    for (int col = 0; col < colsInRow; col++) ...[
                      if (col > 0) const SizedBox(width: spacing),
                      () {
                        final idx = startIdx + col;
                        final isLastWithOverflow = idx == maxVisible - 1 && overflowCount > 0;
                        return _GridImageTile(
                          messageId: messageId,
                          path: paths[idx],
                          allPaths: paths,
                          index: idx,
                          width: tileWidth,
                          height: tileHeight,
                          overflowCount: isLastWithOverflow ? overflowCount : 0,
                        );
                      }(),
                    ],
                  ],
                );
              }(),
            ],
          ],
        ),
      ),
    );
  }
}

class _GridImageTile extends StatelessWidget {
  final String messageId;
  final String path;
  final List<String> allPaths;
  final int index;
  final double width;
  final double height;
  final int overflowCount;

  const _GridImageTile({
    required this.messageId,
    required this.path,
    required this.allPaths,
    required this.index,
    double? size,
    double? width,
    double? height,
    this.overflowCount = 0,
  }) : width = width ?? size ?? 90,
       height = height ?? size ?? 90;

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final exists = isDirectLocalFilePath(path) && checkLocalPathExistsSync(path);

    return DesktopFileDragSource(
      enabled: exists,
      paths: [path],
      child: GestureDetector(
        onTap: () async => _openPreview(context, messageId, allPaths, index),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Hero(
                  tag: ChatImagePreviewPage.heroTag(messageId, index),
                  child: exists
                      ? Image.file(
                          File(path),
                          fit: BoxFit.cover,
                          cacheWidth: 420,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => Container(
                            color: chatTheme.expiredBackground,
                            alignment: Alignment.center,
                            child: Icon(LucideIcons.imageOff, size: 22, color: chatTheme.expiredForeground),
                          ),
                        )
                      : Container(
                          color: chatTheme.expiredBackground,
                          alignment: Alignment.center,
                          child: Icon(LucideIcons.imageOff, size: 22, color: chatTheme.expiredForeground),
                        ),
                ),
                if (overflowCount > 0)
                  Container(
                    color: Colors.black.withValues(alpha: 0.48),
                    alignment: Alignment.center,
                    child: Text(
                      '+$overflowCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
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

class _ExpiredImageBox extends StatelessWidget {
  final double width;
  final double height;

  const _ExpiredImageBox({
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: chatTheme.expiredBackground,
        borderRadius: BorderRadius.circular(ChatThemeData.mediaRadius),
        border: Border.all(color: chatTheme.cardBorder, width: ChatThemeData.hairlineBorderWidth),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(LucideIcons.imageOff, size: 26, color: chatTheme.expiredForeground),
          const SizedBox(height: 6),
          Text(
            '图片文件已失效',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: chatTheme.expiredForeground,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _openPreview(BuildContext context, String messageId, List<String> paths, int initialIndex) async {
  await Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, _, _) => ChatImagePreviewPage(
        messageId: messageId,
        imagePaths: paths,
        initialIndex: initialIndex,
      ),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    ),
  );
}
