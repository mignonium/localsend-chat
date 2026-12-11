import 'dart:async';

import 'package:flutter/material.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/link_preview_fetcher.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

/// Rich OpenGraph link preview card with automatic metadata fetch & cache into `message.linkMeta`.
/// Gracefully degrades to a highlighted clickable link bubble when metadata is unavailable.
class ChatLinkCard extends StatefulWidget {
  final ChatMessage message;
  final BorderRadius bubbleRadius;

  const ChatLinkCard({
    required this.message,
    required this.bubbleRadius,
    super.key,
  });

  @override
  State<ChatLinkCard> createState() => _ChatLinkCardState();
}

class _ChatLinkCardState extends State<ChatLinkCard> with Refena {
  @override
  void initState() {
    super.initState();
    _triggerFetchIfNeeded();
  }

  @override
  void didUpdateWidget(covariant ChatLinkCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.id != widget.message.id ||
        (oldWidget.message.linkMeta?.fetchedAt == null && widget.message.linkMeta?.fetchedAt == null)) {
      _triggerFetchIfNeeded();
    }
  }

  void _triggerFetchIfNeeded() {
    final meta = widget.message.linkMeta;
    if (meta?.fetchedAt != null && !meta!.failed) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(linkPreviewServiceProvider).ensureFetched(widget.message));
    });
  }

  Future<void> _openUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final rawText = widget.message.textContent.trim();
    final url = widget.message.linkMeta?.url ?? extractFirstUrl(rawText) ?? rawText;
    final meta = widget.message.linkMeta;
    final hasExtraProse = !isPureUrl(rawText) && rawText.isNotEmpty;

    // Degraded fallback when fetch failed or yielded no OpenGraph title/cover.
    if (meta != null && (meta.failed || !meta.hasRichPreview)) {
      return _FallbackLinkBubble(
        message: widget.message,
        url: url,
        bubbleRadius: widget.bubbleRadius,
        onTapUrl: () => _openUrl(url),
      );
    }

    final host = Uri.tryParse(url)?.host ?? url;
    final coverUrl = meta?.coverImageUrl;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.message.isSent ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (hasExtraProse) ...[
          _FallbackLinkBubble(
            message: widget.message,
            url: url,
            bubbleRadius: widget.bubbleRadius,
            onTapUrl: () => _openUrl(url),
          ),
          const SizedBox(height: 4),
        ],
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => _openUrl(url),
            child: Container(
              constraints: const BoxConstraints(minWidth: 224, maxWidth: 296),
              decoration: BoxDecoration(
                color: chatTheme.cardBackground,
                borderRadius: BorderRadius.circular(ChatThemeData.cardRadius),
                border: Border.all(
                  color: chatTheme.cardBorder,
                  width: ChatThemeData.hairlineBorderWidth,
                ),
                boxShadow: chatTheme.cardShadow,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(ChatThemeData.cardRadius),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (coverUrl != null && coverUrl.isNotEmpty) _CoverImage(url: coverUrl),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _FaviconView(faviconUrl: meta?.faviconUrl),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  meta?.siteName ?? host,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: chatTheme.secondaryText,
                                  ),
                                ),
                              ),
                              Icon(LucideIcons.externalLink, size: 12, color: chatTheme.secondaryText),
                            ],
                          ),
                          const SizedBox(height: 5),
                          if (meta == null || meta.fetchedAt == null)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  url,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: chatTheme.accentBlue,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  height: 8,
                                  width: 120,
                                  decoration: BoxDecoration(
                                    color: chatTheme.dividerColor,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ],
                            )
                          else ...[
                            Text(
                              meta.title ?? host,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: chatTheme.primaryText,
                                height: 1.25,
                              ),
                            ),
                            if (meta.description != null && meta.description!.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                meta.description!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: chatTheme.secondaryText,
                                  height: 1.32,
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CoverImage extends StatefulWidget {
  final String url;

  const _CoverImage({required this.url});

  @override
  State<_CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<_CoverImage> {
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const SizedBox.shrink();
    }
    final chatTheme = ChatThemeData.of(context);
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Image.network(
        widget.url,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_failed) {
              setState(() => _failed = true);
            }
          });
          return const SizedBox.shrink();
        },
        loadingBuilder: (_, child, loadingProgress) {
          if (loadingProgress == null) {
            return child;
          }
          return Container(
            color: chatTheme.dividerColor,
          );
        },
      ),
    );
  }
}

class _FaviconView extends StatelessWidget {
  final String? faviconUrl;

  const _FaviconView({this.faviconUrl});

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    if (faviconUrl == null || faviconUrl!.isEmpty) {
      return Icon(LucideIcons.globe, size: 14, color: chatTheme.secondaryText);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Image.network(
        faviconUrl!,
        width: 14,
        height: 14,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Icon(LucideIcons.globe, size: 14, color: chatTheme.secondaryText),
      ),
    );
  }
}

class _FallbackLinkBubble extends StatelessWidget {
  final ChatMessage message;
  final String url;
  final BorderRadius bubbleRadius;
  final VoidCallback onTapUrl;

  const _FallbackLinkBubble({
    required this.message,
    required this.url,
    required this.bubbleRadius,
    required this.onTapUrl,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final isSent = message.isSent;
    final bgColor = isSent ? chatTheme.sentBubbleBackground : chatTheme.receivedBubbleBackground;
    final fgColor = isSent ? chatTheme.sentBubbleText : chatTheme.accentBlue;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTapUrl,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 296),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: bubbleRadius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 6),
                child: Icon(LucideIcons.link, size: 14, color: fgColor),
              ),
              Flexible(
                child: Text(
                  message.textContent,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.35,
                    color: fgColor,
                    decoration: TextDecoration.underline,
                    decorationColor: fgColor.withValues(alpha: 0.75),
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
