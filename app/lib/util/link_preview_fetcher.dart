import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/provider/chat/chat_provider.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/windows_system_proxy.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';

final _logger = Logger('LinkPreviewFetcher');

const _maxHtmlBytes = 256 * 1024;
const _requestTimeout = Duration(seconds: 9);

/// Lightweight OpenGraph / HTML metadata fetcher that caches results into [ChatMessage.linkMeta].
final linkPreviewServiceProvider = Provider<LinkPreviewService>((ref) {
  return LinkPreviewService(ref);
});

class LinkPreviewService {
  final Ref _ref;
  final Map<String, Future<ChatLinkMeta?>> _inFlightByUrl = {};
  final Map<String, ChatLinkMeta> _memoryCache = {};
  final Set<String> _retriedFailedMessageIds = {};

  LinkPreviewService(this._ref);

  /// Fetches OpenGraph metadata for [message] if not already cached,
  /// and retries previously-failed previews once per app session (e.g. after proxy/network recovery).
  Future<void> ensureFetched(ChatMessage message) async {
    if (message.type != ChatMessageType.link) {
      return;
    }
    final extracted = extractFirstUrl(message.textContent);
    final url = (message.linkMeta?.url != null && isPureUrl(message.linkMeta!.url))
        ? message.linkMeta!.url
        : (extracted ?? message.textContent.trim());
    if (url.isEmpty) {
      return;
    }
    final existingMeta = message.linkMeta;
    if (existingMeta?.fetchedAt != null) {
      // Allow previously failed cards to retry once in a new session (e.g. Windows proxy fix).
      if (!existingMeta!.failed || _retriedFailedMessageIds.contains(message.id)) {
        return;
      }
      _retriedFailedMessageIds.add(message.id);
    }

    final cached = _memoryCache[url];
    if (cached != null && !cached.failed) {
      await _ref
          .redux(chatProvider)
          .dispatchAsync(
            UpdateChatMessageLinkMetaAction(
              peerFingerprint: message.peerFingerprint,
              messageId: message.id,
              linkMeta: cached,
            ),
          );
      return;
    }

    var future = _inFlightByUrl[url];
    if (future == null) {
      future = _fetchOpenGraph(url);
      _inFlightByUrl[url] = future;
    }
    ChatLinkMeta? meta;
    try {
      meta = await future;
    } finally {
      unawaited(_inFlightByUrl.remove(url));
    }

    final resolved =
        meta ??
        ChatLinkMeta(
          url: url,
          fetchedAt: DateTime.now().toUtc(),
          failed: true,
        );
    _memoryCache[url] = resolved;

    await _ref
        .redux(chatProvider)
        .dispatchAsync(
          UpdateChatMessageLinkMetaAction(
            peerFingerprint: message.peerFingerprint,
            messageId: message.id,
            linkMeta: resolved,
          ),
        );
  }

  Future<ChatLinkMeta?> _fetchOpenGraph(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
      return null;
    }

    if (Platform.isWindows) {
      await WindowsSystemProxy.refresh();
    }

    final client = HttpClient()..connectionTimeout = _requestTimeout;
    if (Platform.isWindows) {
      client.findProxy = WindowsSystemProxy.findProxyForUri;
    }
    try {
      final request = await client.getUrl(uri).timeout(_requestTimeout);
      request.followRedirects = true;
      request.maxRedirects = 4;
      request.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) LocalSend/1.19');
      request.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8');

      final response = await request.close().timeout(_requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 400) {
        return null;
      }

      final contentType = response.headers.contentType?.mimeType.toLowerCase() ?? '';
      if (contentType.isNotEmpty && !contentType.contains('html') && !contentType.contains('xml')) {
        return null;
      }

      final chunks = <int>[];
      await for (final chunk in response.timeout(_requestTimeout)) {
        chunks.addAll(chunk);
        if (chunks.length >= _maxHtmlBytes) {
          break;
        }
      }

      final html = utf8.decode(chunks, allowMalformed: true);
      return parseOpenGraphHtml(html: html, baseUri: uri);
    } catch (e) {
      _logger.fine('OpenGraph fetch failed for $rawUrl: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// Pure HTML OpenGraph parser (testable without network).
ChatLinkMeta parseOpenGraphHtml({
  required String html,
  required Uri baseUri,
}) {
  final headEnd = html.toLowerCase().indexOf('</head>');
  final headHtml = headEnd != -1 ? html.substring(0, headEnd + 7) : html;

  String? ogTitle;
  String? ogDescription;
  String? ogImage;
  String? ogSiteName;
  String? metaDescription;
  String? faviconUrl;

  final metaTagRegex = RegExp(r'<meta\b[^>]*>', caseSensitive: false);
  for (final match in metaTagRegex.allMatches(headHtml)) {
    final tag = match.group(0)!;
    final key = (_extractAttr(tag, 'property') ?? _extractAttr(tag, 'name') ?? '').toLowerCase().trim();
    final content = _extractAttr(tag, 'content');
    if (key.isEmpty || content == null || content.trim().isEmpty) {
      continue;
    }
    final decoded = _decodeHtmlEntities(content.trim());
    switch (key) {
      case 'og:title':
      case 'twitter:title':
        ogTitle ??= decoded;
      case 'og:description':
      case 'twitter:description':
        ogDescription ??= decoded;
      case 'description':
        metaDescription ??= decoded;
      case 'og:image':
      case 'og:image:url':
      case 'twitter:image':
        ogImage ??= _resolveUrl(baseUri, decoded);
      case 'og:site_name':
        ogSiteName ??= decoded;
    }
  }

  final titleMatch = RegExp(r'<title\b[^>]*>([\s\S]*?)</title>', caseSensitive: false).firstMatch(headHtml);
  final htmlTitle = titleMatch != null ? _decodeHtmlEntities(titleMatch.group(1)!.replaceAll(RegExp(r'\s+'), ' ').trim()) : null;

  final linkTagRegex = RegExp(r'<link\b[^>]*>', caseSensitive: false);
  for (final match in linkTagRegex.allMatches(headHtml)) {
    final tag = match.group(0)!;
    final rel = (_extractAttr(tag, 'rel') ?? '').toLowerCase();
    if (rel.contains('icon')) {
      final href = _extractAttr(tag, 'href');
      if (href != null && href.trim().isNotEmpty) {
        faviconUrl = _resolveUrl(baseUri, _decodeHtmlEntities(href.trim()));
        if (rel.contains('apple-touch-icon') || rel == 'icon') {
          break;
        }
      }
    }
  }

  faviconUrl ??= baseUri.resolve('/favicon.ico').toString();

  final resolvedTitle = (ogTitle != null && ogTitle.isNotEmpty) ? ogTitle : (htmlTitle != null && htmlTitle.isNotEmpty ? htmlTitle : null);
  final resolvedDesc = (ogDescription != null && ogDescription.isNotEmpty) ? ogDescription : metaDescription;
  final hasRich = resolvedTitle != null || ogImage != null;

  return ChatLinkMeta(
    url: baseUri.toString(),
    title: resolvedTitle,
    description: resolvedDesc,
    faviconUrl: faviconUrl,
    coverImageUrl: ogImage,
    siteName: ogSiteName ?? baseUri.host,
    fetchedAt: DateTime.now().toUtc(),
    failed: !hasRich,
  );
}

String? _extractAttr(String tag, String attrName) {
  final regex = RegExp(
    '\\b$attrName\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
    caseSensitive: false,
  );
  final match = regex.firstMatch(tag);
  if (match == null) {
    return null;
  }
  return match.group(1) ?? match.group(2) ?? match.group(3);
}

String? _resolveUrl(Uri baseUri, String raw) {
  if (raw.isEmpty) {
    return null;
  }
  try {
    if (raw.startsWith('//')) {
      return '${baseUri.scheme}:$raw';
    }
    final resolved = baseUri.resolve(raw);
    if (resolved.scheme == 'http' || resolved.scheme == 'https') {
      return resolved.toString();
    }
    return null;
  } catch (_) {
    return null;
  }
}

String _decodeHtmlEntities(String input) {
  return input
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ');
}
