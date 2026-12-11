import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/widget/chat/chat_image_preview_page.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Renders single images and 4+ image batches (compact rounded collage grid)
/// with no bubble background, 16px rounded corners, soft diffuse shadow, and
/// Hero-animated fullscreen preview.
class ChatImageBubble extends StatelessWidget {
  final ChatMessage message;

  const ChatImageBubble({
    required this.message,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final paths = message.filePaths;
    if (paths.isEmpty) {
      return const _ExpiredImageBox(width: 210, height: 140);
    }

    if (paths.length >= imageGroupMergeThreshold) {
      return _ImageGridCollage(messageId: message.id, paths: paths);
    }

    if (paths.length > 1) {
      return _CompactRowImages(messageId: message.id, paths: paths);
    }

    return _SingleImageView(
      messageId: message.id,
      path: paths.first,
      allPaths: paths,
      index: 0,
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

    return Container(
      constraints: const BoxConstraints(
        maxWidth: 256,
        maxHeight: 320,
        minWidth: 110,
        minHeight: 90,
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
                errorBuilder: (_, _, _) => const _ExpiredImageBox(width: 220, height: 150),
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
    final tileSize = paths.length == 2 ? 124.0 : 86.0;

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

/// Compact rounded collage grid for batches of 4 or more images (2x2 for 4, 3-col for 5+).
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
    final gridWidth = crossAxisCount == 2 ? 250.0 : 264.0;
    final tileSize = (gridWidth - spacing * (crossAxisCount - 1)) / crossAxisCount;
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
              Row(
                children: [
                  for (int col = 0; col < crossAxisCount; col++) ...[
                    if (col > 0) const SizedBox(width: spacing),
                    () {
                      final idx = row * crossAxisCount + col;
                      if (idx >= visibleCount) {
                        return SizedBox(width: tileSize, height: tileSize);
                      }
                      final isLastWithOverflow = idx == maxVisible - 1 && overflowCount > 0;
                      return _GridImageTile(
                        messageId: messageId,
                        path: paths[idx],
                        allPaths: paths,
                        index: idx,
                        size: tileSize,
                        overflowCount: isLastWithOverflow ? overflowCount : 0,
                      );
                    }(),
                  ],
                ],
              ),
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
  final double size;
  final int overflowCount;

  const _GridImageTile({
    required this.messageId,
    required this.path,
    required this.allPaths,
    required this.index,
    required this.size,
    this.overflowCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final exists = isDirectLocalFilePath(path) && checkLocalPathExistsSync(path);

    return GestureDetector(
      onTap: () async => _openPreview(context, messageId, allPaths, index),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Hero(
                tag: ChatImagePreviewPage.heroTag(messageId, index),
                child: exists
                    ? Image.file(
                        File(path),
                        fit: BoxFit.cover,
                        cacheWidth: 360,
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
