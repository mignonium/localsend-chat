import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/chat_share_helper.dart';
import 'package:localsend_app/util/native/open_file.dart';
import 'package:localsend_app/util/native/open_folder.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/chat/desktop_file_drag_source.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

/// Telegram-inspired translucent file card with:
/// - Left pastel-tinted rounded file-type icon cradle (Lucide icons)
/// - Right bold filename + tabular-figure size, timestamp & status
/// - Inline slim progress indicator when sending
/// - Quick action bar ("打开" | "分享" via real native OS share sheet | "文件夹"/"复制")
/// - Gray "文件已失效" placeholder when the local file has been deleted/moved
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
    final localTime = widget.message.timestamp.toLocal();
    final timeStr = '${localTime.hour.toString().padLeft(2, '0')}:${localTime.minute.toString().padLeft(2, '0')}';

    final statusMeta = _buildStatusMeta(
      status: widget.message.status,
      fileExists: fileExists,
      chatTheme: chatTheme,
    );

    final cardBg = fileExists
        ? (chatTheme.isDark ? const Color(0xEB1E242E) : Colors.white.withValues(alpha: 0.94))
        : chatTheme.expiredBackground.withValues(alpha: chatTheme.isDark ? 0.65 : 0.78);

    return DesktopFileDragSource(
      enabled: fileExists && isDirectLocalFilePath(filePath),
      paths: filePath != null ? [filePath] : const [],
      child: GestureDetector(
        onTap: () => _handleOpenFile(context, filePath, fileName, fileExists),
        child: MouseRegion(
        cursor: fileExists ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: Container(
          constraints: const BoxConstraints(minWidth: 236, maxWidth: 312),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(ChatThemeData.cardRadius),
            border: Border.all(
              color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.10) : Colors.black.withValues(alpha: 0.07),
              width: ChatThemeData.hairlineBorderWidth,
            ),
            boxShadow: fileExists ? chatTheme.cardShadow : const [],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Left tinted icon cradle
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: iconStyle.tintBackground,
                        borderRadius: BorderRadius.circular(12),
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
                    Expanded(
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
                            children: [
                              if (sizeText.isNotEmpty) ...[
                                Text(
                                  sizeText,
                                  style: chatTheme.tabularMetaStyle.copyWith(
                                    color: fileExists ? chatTheme.secondaryText : chatTheme.expiredForeground,
                                  ),
                                ),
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
                                )
                              else
                                Text(
                                  timeStr,
                                  style: chatTheme.tabularMetaStyle.copyWith(color: chatTheme.secondaryText),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.message.status == ChatMessageStatus.sending)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      minHeight: 3,
                      backgroundColor: chatTheme.accentBlue.withValues(alpha: 0.16),
                      valueColor: AlwaysStoppedAnimation<Color>(chatTheme.accentBlue),
                    ),
                  ),
                ),
              if (fileExists && widget.message.status != ChatMessageStatus.sending) ...[
                Divider(
                  height: 1,
                  thickness: ChatThemeData.hairlineBorderWidth,
                  color: chatTheme.dividerColor,
                ),
                SizedBox(
                  height: 34,
                  child: Row(
                    children: [
                      Expanded(
                        child: _FileCardAction(
                          icon: LucideIcons.externalLink,
                          label: '打开',
                          color: chatTheme.accentBlue,
                          onTap: () => _handleOpenFile(context, filePath, fileName, fileExists),
                        ),
                      ),
                      Container(width: 0.6, height: 18, color: chatTheme.dividerColor),
                      Expanded(
                        child: _FileCardAction(
                          icon: LucideIcons.share2,
                          label: '分享',
                          color: chatTheme.primaryText,
                          onTap: () async {
                            await shareChatMessage(widget.message, context: context);
                          },
                        ),
                      ),
                      if (isDesktop && isDirectLocalFilePath(filePath)) ...[
                        Container(width: 0.6, height: 18, color: chatTheme.dividerColor),
                        Expanded(
                          child: _FileCardAction(
                            icon: LucideIcons.folderOpen,
                            label: '文件夹',
                            color: chatTheme.secondaryText,
                            onTap: () async {
                              await openFolder(
                                folderPath: p.dirname(filePath),
                                fileName: p.basename(filePath),
                              );
                            },
                          ),
                        ),
                      ] else ...[
                        Container(width: 0.6, height: 18, color: chatTheme.dividerColor),
                        Expanded(
                          child: _FileCardAction(
                            icon: _copiedFeedback ? LucideIcons.check : LucideIcons.copy,
                            label: _copiedFeedback ? '已复制' : '路径',
                            color: _copiedFeedback ? chatTheme.onlineGreen : chatTheme.secondaryText,
                            onTap: () => _copyFilePath(filePath),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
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
      onFallbackShare: () => shareChatMessage(widget.message, context: context),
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

class _FileCardAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _FileCardAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
              ),
            ],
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
  final alpha = chatTheme.isDark ? 0.22 : 0.13;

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
      label: '传输中...',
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
