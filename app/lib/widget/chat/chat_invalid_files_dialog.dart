import 'package:flutter/material.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_search_helper.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Shows a macOS frosted-glass audit dialog summarizing expired local file/image records
/// in the current conversation and offering one-click cleanup.
///
/// Returns `true` if the user confirmed cleanup, `false` / `null` otherwise.
Future<bool?> showInvalidFileAuditDialog({
  required BuildContext context,
  required InvalidFileScanReport report,
}) {
  final chatTheme = ChatThemeData.of(context);

  return showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭体检弹窗',
    barrierColor: Colors.black.withValues(alpha: chatTheme.isDark ? 0.45 : 0.24),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (dialogContext, _, _) {
      final previewItems = report.items.take(5).toList();
      final remainingCount = report.items.length - previewItems.length;

      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Material(
              color: Colors.transparent,
              child: ChatGlassContainer(
                borderRadius: BorderRadius.circular(20),
                boxShadow: chatTheme.floatingBarShadow,
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: (report.hasInvalidFiles ? chatTheme.offlineAmber : chatTheme.onlineGreen).withValues(
                              alpha: chatTheme.isDark ? 0.22 : 0.14,
                            ),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            report.hasInvalidFiles ? LucideIcons.fileX : LucideIcons.check,
                            size: 20,
                            color: report.hasInvalidFiles ? chatTheme.offlineAmber : chatTheme.onlineGreen,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '失效文件记录体检',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: chatTheme.primaryText,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                report.hasInvalidFiles
                                    ? '扫描到 ${report.affectedRecordCount} 条记录含失效路径（共 ${report.totalMissingPaths} 处）'
                                    : '当前会话所有本地文件均有效',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: chatTheme.secondaryText,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (report.hasInvalidFiles) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                        decoration: BoxDecoration(
                          color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: chatTheme.glassBorder,
                            width: ChatThemeData.hairlineBorderWidth,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (int i = 0; i < previewItems.length; i++) ...[
                              if (i > 0) const SizedBox(height: 6),
                              Row(
                                children: [
                                  Icon(
                                    previewItems[i].type == ChatMessageType.image || previewItems[i].type == ChatMessageType.imageGroup
                                        ? LucideIcons.imageOff
                                        : LucideIcons.fileX,
                                    size: 13,
                                    color: chatTheme.expiredForeground,
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      previewItems[i].displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12.5, color: chatTheme.primaryText),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    previewItems[i].removesEntireMessage ? '整条清理' : '剔除 ${previewItems[i].missingCount} 项',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: chatTheme.timestampText,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (remainingCount > 0) ...[
                              const SizedBox(height: 6),
                              Text(
                                '以及另外 $remainingCount 条失效记录...',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: chatTheme.timestampText,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '清理仅移除本地已不存在路径的聊天记录，不会影响任何现有本地文件。',
                        style: TextStyle(fontSize: 12, color: chatTheme.secondaryText, height: 1.4),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (report.hasInvalidFiles) ...[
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
                              backgroundColor: chatTheme.failedRed,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            ),
                            child: Text('一键清理 (${report.affectedRecordCount})'),
                          ),
                        ] else
                          FilledButton(
                            onPressed: () => Navigator.of(dialogContext).pop(false),
                            style: FilledButton.styleFrom(
                              backgroundColor: chatTheme.accentBlue,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                            ),
                            child: const Text('好的'),
                          ),
                      ],
                    ),
                  ],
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
