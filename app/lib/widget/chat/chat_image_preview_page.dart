import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/chat_share_helper.dart';
import 'package:localsend_app/util/native/channel/ios_channel.dart' as ios_channel;
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/chat/chat_local_image.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

/// Fullscreen Hero-animated Telegram photo viewer supporting single images and multi-image swipe
/// galleries, with one-tap "复制图片" (true image clipboard), real native OS "分享", and "打开文件夹".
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
  bool _copiedFeedback = false;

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

  Future<void> _copyCurrentImage(String path) async {
    final ok = await copyChatImageToClipboard(path);
    if (!mounted) return;
    if (ok) {
      setState(() => _copiedFeedback = true);
      _showToast('已复制图片到剪贴板');
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      if (mounted) {
        setState(() => _copiedFeedback = false);
      }
    } else {
      _showToast('复制图片失败，文件可能已移动');
    }
  }

  Future<void> _shareCurrentImage(String path) async {
    final msg = ChatMessage(
      id: widget.messageId,
      peerFingerprint: 'preview',
      direction: ChatDirection.received,
      type: ChatMessageType.image,
      content: [path],
      fileName: path.fileName,
      timestamp: DateTime.now().toUtc(),
      status: ChatMessageStatus.success,
    );
    final ok = await shareChatMessage(msg, context: context);
    if (!ok && mounted) {
      _showToast('无法调起系统分享');
    }
  }

  Future<void> _saveCurrentImageToPhotos(String path) async {
    final ok = await ios_channel.saveImageToPhotosIos(path);
    if (!mounted) return;
    _showToast(ok ? '已保存到系统相册' : '保存相册失败，请检查相册权限');
  }

  void _showToast(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xE622262E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          content: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13)),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final currentPath = widget.imagePaths[_currentIndex];
    final currentFileName = currentPath.fileName;
    final topPadding = MediaQuery.viewPaddingOf(context).top;
    final bottomPadding = MediaQuery.viewPaddingOf(context).bottom;
    final fileExists = checkLocalPathExistsSync(currentPath);
    final canRevealInFolder = checkPlatformIsDesktop() && isDirectLocalFilePath(currentPath) && fileExists;
    final canSaveToIosPhotos = checkPlatform([TargetPlatform.iOS]) && isDirectLocalFilePath(currentPath) && fileExists;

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
                  onPageChanged: (index) => setState(() {
                    _currentIndex = index;
                    _copiedFeedback = false;
                  }),
                  itemBuilder: (context, index) {
                    final path = widget.imagePaths[index];
                    final exists = checkLocalPathExistsSync(path);
                    return Center(
                      child: Hero(
                        tag: ChatImagePreviewPage.heroTag(widget.messageId, index),
                        child: exists
                            ? InteractiveViewer(
                                minScale: 0.8,
                                maxScale: 4.5,
                                child: ChatLocalImage(
                                  path: path,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_) => const _MissingFullscreenImage(),
                                ),
                              )
                            : const _MissingFullscreenImage(),
                      ),
                    );
                  },
                ),
              ),
              // Top bar
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AnimatedOpacity(
                  opacity: _showChrome ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: IgnorePointer(
                    ignoring: !_showChrome,
                    child: ChatGlassContainer(
                      colorOverride: const Color(0xA6141820),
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
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Bottom floating Telegram Liquid Glass action pill ("复制图片" | "分享" | "文件夹")
              if (fileExists)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: bottomPadding + 20,
                  child: AnimatedOpacity(
                    opacity: _showChrome ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: IgnorePointer(
                      ignoring: !_showChrome,
                      child: Center(
                        child: ChatGlassContainer(
                          colorOverride: const Color(0xB8181D26),
                          borderRadius: BorderRadius.circular(26),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.6),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _PreviewPillAction(
                                icon: _copiedFeedback ? LucideIcons.check : LucideIcons.copy,
                                label: _copiedFeedback ? '已复制' : '复制图片',
                                highlightColor: _copiedFeedback ? const Color(0xFF30D158) : null,
                                onTap: () => _copyCurrentImage(currentPath),
                              ),
                              const SizedBox(width: 4),
                              _PreviewPillAction(
                                icon: LucideIcons.share2,
                                label: '分享',
                                onTap: () => _shareCurrentImage(currentPath),
                              ),
                              if (canSaveToIosPhotos) ...[
                                const SizedBox(width: 4),
                                _PreviewPillAction(
                                  icon: LucideIcons.download,
                                  label: '存相册',
                                  onTap: () => _saveCurrentImageToPhotos(currentPath),
                                ),
                              ],
                              if (canRevealInFolder) ...[
                                const SizedBox(width: 4),
                                _PreviewPillAction(
                                  icon: LucideIcons.folderOpen,
                                  label: '打开文件夹',
                                  onTap: () async {
                                    await openFolder(
                                      folderPath: p.dirname(currentPath),
                                      fileName: p.basename(currentPath),
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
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

class _PreviewPillAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? highlightColor;
  final VoidCallback onTap;

  const _PreviewPillAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlightColor,
  });

  @override
  Widget build(BuildContext context) {
    final fg = highlightColor ?? Colors.white;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w500),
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
