import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/util/chat_clipboard_helper.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// macOS frosted-glass confirmation & preview dialog shown when the user presses
/// `Ctrl+V` / `Cmd+V` while the clipboard contains a screenshot image or local files.
///
/// Supports pressing `Enter` to send immediately or `Esc` to cancel.
Future<bool?> showClipboardPastePreviewDialog({
  required BuildContext context,
  required ChatClipboardPayload payload,
  required String targetTitle,
  required bool isSelf,
}) {
  final chatTheme = ChatThemeData.of(context);

  return showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭粘贴预览',
    barrierColor: Colors.black.withValues(alpha: chatTheme.isDark ? 0.45 : 0.24),
    transitionDuration: const Duration(milliseconds: 170),
    pageBuilder: (dialogContext, _, _) {
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter): () => Navigator.of(dialogContext).pop(true),
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(dialogContext).pop(false),
        },
        child: Focus(
          autofocus: true,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Material(
                  color: Colors.transparent,
                  child: ChatGlassContainer(
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: chatTheme.floatingBarShadow,
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: chatTheme.accentBlue.withValues(alpha: chatTheme.isDark ? 0.22 : 0.13),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                payload.hasImage ? LucideIcons.image : LucideIcons.paperclip,
                                size: 18,
                                color: chatTheme.accentBlue,
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    payload.hasImage ? '发送剪贴板截图' : '发送剪贴板文件 (${payload.filePaths.length})',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: chatTheme.primaryText,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    isSelf ? '保存到 $targetTitle' : '发送给 $targetTitle',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: chatTheme.secondaryText),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (payload.hasImage) ...[
                          Container(
                            constraints: const BoxConstraints(maxHeight: 220),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: chatTheme.cardBorder, width: ChatThemeData.hairlineBorderWidth),
                              boxShadow: chatTheme.mediaShadow,
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.memory(
                                payload.imageBytes!,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${payload.imageFileName ?? 'screenshot.png'} · ${formatChatFileSize(payload.imageBytes!.length)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: chatTheme.tabularMetaStyle,
                          ),
                        ] else if (payload.hasFiles) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                            decoration: BoxDecoration(
                              color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: chatTheme.glassBorder, width: ChatThemeData.hairlineBorderWidth),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (int i = 0; i < payload.filePaths.take(5).length; i++) ...[
                                  if (i > 0) const SizedBox(height: 6),
                                  _ClipboardFileRow(filePath: payload.filePaths[i]),
                                ],
                                if (payload.filePaths.length > 5) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    '以及另外 ${payload.filePaths.length - 5} 个文件...',
                                    style: chatTheme.tabularMetaStyle,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.of(dialogContext).pop(false),
                              style: TextButton.styleFrom(
                                foregroundColor: chatTheme.secondaryText,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              child: const Text('取消'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: () => Navigator.of(dialogContext).pop(true),
                              style: FilledButton.styleFrom(
                                backgroundColor: chatTheme.accentBlue,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                              ),
                              child: const Text('一键发送'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _ClipboardFileRow extends StatelessWidget {
  final String filePath;

  const _ClipboardFileRow({required this.filePath});

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final file = File(filePath);
    final size = file.existsSync() ? file.lengthSync() : null;

    return Row(
      children: [
        Icon(LucideIcons.file, size: 14, color: chatTheme.accentBlue),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            filePath.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: chatTheme.primaryText, fontWeight: FontWeight.w500),
          ),
        ),
        if (size != null) ...[
          const SizedBox(width: 8),
          Text(formatChatFileSize(size), style: chatTheme.tabularMetaStyle),
        ],
      ],
    );
  }
}
