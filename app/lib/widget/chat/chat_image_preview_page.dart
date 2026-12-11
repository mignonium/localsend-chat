import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

/// Fullscreen Hero-animated photo viewer supporting single images and multi-image swipe galleries.
class ChatImagePreviewPage extends StatefulWidget {
  final String messageId;
  final List<String> imagePaths;
  final int initialIndex;

  const ChatImagePreviewPage({
    required this.messageId,
    required this.imagePaths,
    this.initialIndex = 0,
    super.key,
  });

  static String heroTag(String messageId, int index) => 'chat-image-$messageId-$index';

  @override
  State<ChatImagePreviewPage> createState() => _ChatImagePreviewPageState();
}

class _ChatImagePreviewPageState extends State<ChatImagePreviewPage> {
  late final PageController _pageController;
  late int _currentIndex;
  bool _showChrome = true;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, widget.imagePaths.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentPath = widget.imagePaths[_currentIndex];
    final currentFileName = currentPath.fileName;
    final topPadding = MediaQuery.viewPaddingOf(context).top;
    final canRevealInFolder = checkPlatformIsDesktop() && isDirectLocalFilePath(currentPath) && checkLocalPathExistsSync(currentPath);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () async {
          if (_currentIndex > 0) {
            await _pageController.previousPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOutQuart);
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowRight): () async {
          if (_currentIndex < widget.imagePaths.length - 1) {
            await _pageController.nextPage(duration: const Duration(milliseconds: 220), curve: Curves.easeOutQuart);
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              GestureDetector(
                onTap: () => setState(() => _showChrome = !_showChrome),
                child: PageView.builder(
                  controller: _pageController,
                  physics: const BouncingScrollPhysics(),
                  itemCount: widget.imagePaths.length,
                  onPageChanged: (index) => setState(() => _currentIndex = index),
                  itemBuilder: (context, index) {
                    final path = widget.imagePaths[index];
                    final exists = isDirectLocalFilePath(path) && checkLocalPathExistsSync(path);
                    return Center(
                      child: Hero(
                        tag: ChatImagePreviewPage.heroTag(widget.messageId, index),
                        child: exists
                            ? InteractiveViewer(
                                minScale: 0.8,
                                maxScale: 4.5,
                                child: Image.file(
                                  File(path),
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => const _MissingFullscreenImage(),
                                ),
                              )
                            : const _MissingFullscreenImage(),
                      ),
                    );
                  },
                ),
              ),
              AnimatedOpacity(
                opacity: _showChrome ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: IgnorePointer(
                  ignoring: !_showChrome,
                  child: ChatGlassContainer(
                    colorOverride: const Color(0xA61C1C1E),
                    border: const Border(
                      bottom: BorderSide(color: Color(0x26FFFFFF), width: ChatThemeData.hairlineBorderWidth),
                    ),
                    padding: EdgeInsets.fromLTRB(12, topPadding + 8, 12, 10),
                    child: Row(
                      children: [
                        _PreviewIconButton(
                          icon: LucideIcons.x,
                          tooltip: '关闭',
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentFileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (widget.imagePaths.length > 1)
                                Text(
                                  '${_currentIndex + 1} / ${widget.imagePaths.length}',
                                  style: const TextStyle(
                                    color: Color(0xB3FFFFFF),
                                    fontSize: 11,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (canRevealInFolder)
                          _PreviewIconButton(
                            icon: LucideIcons.folderOpen,
                            tooltip: '打开文件夹',
                            onPressed: () async {
                              await openFolder(
                                folderPath: p.dirname(currentPath),
                                fileName: p.basename(currentPath),
                              );
                            },
                          ),
                      ],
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

class _PreviewIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _PreviewIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.12),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 18, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _MissingFullscreenImage extends StatelessWidget {
  const _MissingFullscreenImage();

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(LucideIcons.imageOff, size: 48, color: Color(0xFF8E8E93)),
        SizedBox(height: 10),
        Text(
          '图片文件已失效或被移动',
          style: TextStyle(color: Color(0xFF8E8E93), fontSize: 14),
        ),
      ],
    );
  }
}
