import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/native/open_file.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

/// Finder-inspired macOS file card:
/// - White / `#2C2C2E` surface, 16px radius, 0.5px hairline border, light shadow
/// - Left pastel-tinted rounded file-type icon cradle (Lucide icons)
/// - Right bold filename + tabular-figure size & delivery status (including offline pending)
/// - Gray "文件已失效" placeholder when the local file has been deleted/moved
/// - Desktop hover fade-in quick actions ("打开文件夹" & "复制")
class ChatFileCard extends StatefulWidget {
  final ChatMessage message;
  final VoidCallback? onRetry;
  final VoidCallback? onRemove;

  const ChatFileCard({
    required this.message,
    this.onRetry,
    this.onRemove,
    super.key,
  });

  @override
  State<ChatFileCard> createState() => _ChatFileCardState();
}

class _ChatFileCardState extends State<ChatFileCard> {
  bool _isHovering = false;
  bool _copiedFeedback = false;

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final filePath = widget.message.primaryPath;
    final fileExists = filePath != null && checkLocalPathExistsSync(filePath);
    final fileName = (widget.message.fileName != null && widget.message.fileName!.isNotEmpty)
        ? widget.message.fileName!
        : (filePath?.fileName ?? '未命名文件');
    final sizeText = formatChatFileSize(widget.message.fileSize);
    final iconStyle = _resolveFileIconStyle(fileName, fileExists: fileExists, chatTheme: chatTheme);
    final isDesktop = checkPlatformIsDesktop();

    final statusMeta = _buildStatusMeta(
      status: widget.message.status,
      fileExists: fileExists,
      chatTheme: chatTheme,
    );

    return MouseRegion(
      cursor: fileExists ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) {
        if (isDesktop && !_isHovering) {
          setState(() => _isHovering = true);
        }
      },
      onExit: (_) {
        if (_isHovering) {
          setState(() => _isHovering = false);
        }
      },
      child: GestureDetector(
        onTap: () => _handleOpenFile(context, filePath, fileName, fileExists),
        child: Container(
          constraints: const BoxConstraints(minWidth: 224, maxWidth: 304),
          decoration: BoxDecoration(
            color: fileExists ? chatTheme.cardBackground : chatTheme.expiredBackground.withValues(alpha: chatTheme.isDark ? 0.65 : 0.72),
            borderRadius: BorderRadius.circular(ChatThemeData.cardRadius),
            border: Border.all(
              color: chatTheme.cardBorder,
              width: ChatThemeData.hairlineBorderWidth,
            ),
            boxShadow: fileExists ? chatTheme.cardShadow : const [],
          ),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Left tinted icon cradle
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: iconStyle.tintBackground,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        iconStyle.icon,
                        size: 22,
                        color: iconStyle.iconColor,
                      ),
                    ),
                    const SizedBox(width: 11),
                    // Right file metadata
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: fileExists ? chatTheme.primaryText : chatTheme.expiredForeground,
                              decoration: fileExists ? null : TextDecoration.lineThrough,
                              decorationColor: chatTheme.expiredForeground,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (sizeText.isNotEmpty) ...[
                                Text(
                                  sizeText,
                                  style: chatTheme.tabularMetaStyle.copyWith(
                                    color: fileExists ? chatTheme.secondaryText : chatTheme.expiredForeground,
                                  ),
                                ),
                                if (statusMeta != null)
                                  Text(
                                    ' · ',
                                    style: chatTheme.tabularMetaStyle.copyWith(color: chatTheme.secondaryText),
                                  ),
                              ],
                              if (statusMeta != null)
                                Flexible(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (statusMeta.icon != null) ...[
                                        Icon(statusMeta.icon, size: 12, color: statusMeta.color),
                                        const SizedBox(width: 3),
                                      ],
                                      Flexible(
                                        child: Text(
                                          statusMeta.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: chatTheme.tabularMetaStyle.copyWith(
                                            color: statusMeta.color,
                                            fontWeight: statusMeta.emphasized ? FontWeight.w500 : FontWeight.w400,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // Desktop hover quick actions ("打开文件夹" & "复制")
              if (isDesktop && fileExists)
                Positioned(
                  top: 6,
                  right: 6,
                  child: AnimatedOpacity(
                    opacity: _isHovering ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    child: IgnorePointer(
                      ignoring: !_isHovering,
                      child: ChatGlassContainer(
                        borderRadius: BorderRadius.circular(10),
                        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isDirectLocalFilePath(filePath))
                              _HoverActionButton(
                                icon: LucideIcons.folderOpen,
                                tooltip: '打开文件夹',
                                onTap: () async {
                                  await openFolder(
                                    folderPath: p.dirname(filePath),
                                    fileName: p.basename(filePath),
                                  );
                                },
                              ),
                            _HoverActionButton(
                              icon: _copiedFeedback ? LucideIcons.check : LucideIcons.copy,
                              tooltip: _copiedFeedback ? '已复制路径' : '复制路径',
                              iconColor: _copiedFeedback ? chatTheme.onlineGreen : null,
                              onTap: () async => _copyFilePath(filePath),
                            ),
                          ],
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

  Future<void> _handleOpenFile(BuildContext context, String? filePath, String fileName, bool fileExists) async {
    if (!fileExists || filePath == null) {
      if (widget.message.status == ChatMessageStatus.failed && widget.onRetry != null) {
        widget.onRetry!();
      }
      return;
    }
    if (widget.message.status == ChatMessageStatus.failed && widget.onRetry != null) {
      widget.onRetry!();
      return;
    }
    await openFile(
      context,
      fileName.guessFileType(),
      filePath,
      onDeleteTap: widget.onRemove,
    );
  }

  Future<void> _copyFilePath(String filePath) async {
    await Clipboard.setData(ClipboardData(text: filePath));
    if (!mounted) return;
    setState(() => _copiedFeedback = true);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    setState(() => _copiedFeedback = false);
  }
}

class _HoverActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? iconColor;

  const _HoverActionButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Icon(
              icon,
              size: 14,
              color: iconColor ?? chatTheme.primaryText,
            ),
          ),
        ),
      ),
    );
  }
}

class _FileIconStyle {
  final IconData icon;
  final Color iconColor;
  final Color tintBackground;

  const _FileIconStyle({
    required this.icon,
    required this.iconColor,
    required this.tintBackground,
  });
}

_FileIconStyle _resolveFileIconStyle(
  String fileName, {
  required bool fileExists,
  required ChatThemeData chatTheme,
}) {
  if (!fileExists) {
    return _FileIconStyle(
      icon: LucideIcons.fileX,
      iconColor: chatTheme.expiredForeground,
      tintBackground: chatTheme.expiredForeground.withValues(alpha: 0.14),
    );
  }

  final ext = fileName.extension;
  final alpha = chatTheme.isDark ? 0.20 : 0.12;

  switch (ext) {
    case 'pdf':
      const color = Color(0xFFFF3B30);
      return _FileIconStyle(icon: LucideIcons.fileText, iconColor: color, tintBackground: color.withValues(alpha: alpha));
    case 'mp4':
    case 'mov':
    case 'mkv':
    case 'avi':
    case 'webm':
      const color = Color(0xFFAF52DE);
      return _FileIconStyle(icon: LucideIcons.film, iconColor: color, tintBackground: color.withValues(alpha: alpha));
    case 'mp3':
    case 'wav':
    case 'flac':
    case 'aac':
    case 'm4a':
    case 'ogg':
      const color = Color(0xFFFF2D55);
      return _FileIconStyle(icon: LucideIcons.music, iconColor: color, tintBackground: color.withValues(alpha: alpha));
    case 'zip':
    case 'rar':
    case '7z':
    case 'tar':
    case 'gz':
    case 'dmg':
      const color = Color(0xFFFF9500);
      return _FileIconStyle(icon: LucideIcons.fileArchive, iconColor: color, tintBackground: color.withValues(alpha: alpha));
    case 'apk':
    case 'ipa':
    case 'exe':
    case 'msi':
      const color = Color(0xFF34C759);
      return _FileIconStyle(icon: LucideIcons.package, iconColor: color, tintBackground: color.withValues(alpha: alpha));
    case 'dart':
    case 'rs':
    case 'py':
    case 'js':
    case 'ts':
    case 'json':
    case 'yaml':
    case 'yml':
    case 'html':
    case 'css':
    case 'cpp':
    case 'c':
    case 'h':
    case 'java':
    case 'kt':
    case 'swift':
      const color = Color(0xFF00C7BE);
      return _FileIconStyle(icon: LucideIcons.fileCode, iconColor: color, tintBackground: color.withValues(alpha: alpha));
    case 'txt':
    case 'md':
    case 'doc':
    case 'docx':
    case 'rtf':
    case 'csv':
    case 'xls':
    case 'xlsx':
    case 'ppt':
    case 'pptx':
      const color = Color(0xFF007AFF);
      return _FileIconStyle(icon: LucideIcons.fileText, iconColor: color, tintBackground: color.withValues(alpha: alpha));
    case 'jpg':
    case 'jpeg':
    case 'png':
    case 'gif':
    case 'webp':
    case 'svg':
    case 'heic':
      const color = Color(0xFF32ADE6);
      return _FileIconStyle(icon: LucideIcons.image, iconColor: color, tintBackground: color.withValues(alpha: alpha));
    default:
      final color = chatTheme.accentBlue;
      return _FileIconStyle(icon: LucideIcons.file, iconColor: color, tintBackground: color.withValues(alpha: alpha));
  }
}

class _StatusMeta {
  final String label;
  final Color color;
  final IconData? icon;
  final bool emphasized;

  const _StatusMeta({
    required this.label,
    required this.color,
    this.icon,
    this.emphasized = false,
  });
}

_StatusMeta? _buildStatusMeta({
  required ChatMessageStatus status,
  required bool fileExists,
  required ChatThemeData chatTheme,
}) {
  if (!fileExists) {
    return _StatusMeta(
      label: '文件已失效',
      color: chatTheme.expiredForeground,
      emphasized: true,
    );
  }
  return switch (status) {
    ChatMessageStatus.pendingOffline => _StatusMeta(
      label: '等待对方上线',
      color: chatTheme.offlineAmber,
      icon: LucideIcons.clock,
      emphasized: true,
    ),
    ChatMessageStatus.sending => _StatusMeta(
      label: '传输中',
      color: chatTheme.accentBlue,
    ),
    ChatMessageStatus.failed => _StatusMeta(
      label: '发送失败 · 重试',
      color: chatTheme.failedRed,
      icon: LucideIcons.circleAlert,
      emphasized: true,
    ),
    ChatMessageStatus.success => null,
  };
}
