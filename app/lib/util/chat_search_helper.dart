import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';

/// Top-level macOS Segmented Control filter categories for [ChatPage].
enum ChatFilterTab {
  all('全部'),
  images('图片'),
  files('文件'),
  links('链接'),
  favorites('收藏')
  ;

  final String label;

  const ChatFilterTab(this.label);
}

/// Filters [messages] in real time by [tab] and optional case-insensitive [query].
List<ChatMessage> filterChatMessages({
  required List<ChatMessage> messages,
  required ChatFilterTab tab,
  required String query,
}) {
  final normalizedQuery = query.trim().toLowerCase();

  return messages.where((message) {
    final matchesTab = switch (tab) {
      ChatFilterTab.all => true,
      ChatFilterTab.images => message.type == ChatMessageType.image || message.type == ChatMessageType.imageGroup,
      ChatFilterTab.files => message.type == ChatMessageType.file,
      ChatFilterTab.links => message.type == ChatMessageType.link,
      ChatFilterTab.favorites => message.isFavorite,
    };

    if (!matchesTab) {
      return false;
    }

    if (normalizedQuery.isEmpty) {
      return true;
    }

    return _messageMatchesQuery(message, normalizedQuery);
  }).toList();
}

bool _messageMatchesQuery(ChatMessage message, String lowerQuery) {
  if (message.fileName != null && message.fileName!.toLowerCase().contains(lowerQuery)) {
    return true;
  }

  for (final entry in message.content) {
    if (entry.toLowerCase().contains(lowerQuery)) {
      return true;
    }
    if (message.isFileBased && entry.fileName.toLowerCase().contains(lowerQuery)) {
      return true;
    }
  }

  final meta = message.linkMeta;
  if (meta != null) {
    if (meta.url.toLowerCase().contains(lowerQuery)) return true;
    if (meta.title != null && meta.title!.toLowerCase().contains(lowerQuery)) return true;
    if (meta.description != null && meta.description!.toLowerCase().contains(lowerQuery)) return true;
    if (meta.siteName != null && meta.siteName!.toLowerCase().contains(lowerQuery)) return true;
  }

  return false;
}

/// Summary of one invalid file/image record found during a session audit.
class InvalidFileRecordItem {
  final String messageId;
  final ChatMessageType type;
  final String displayName;
  final int missingCount;
  final bool removesEntireMessage;

  const InvalidFileRecordItem({
    required this.messageId,
    required this.type,
    required this.displayName,
    required this.missingCount,
    required this.removesEntireMessage,
  });
}

/// Non-destructive scan report of expired local file/image records in a conversation.
class InvalidFileScanReport {
  final int invalidMessageCount;
  final int partialImageGroupCount;
  final int totalMissingPaths;
  final List<InvalidFileRecordItem> items;

  const InvalidFileScanReport({
    required this.invalidMessageCount,
    required this.partialImageGroupCount,
    required this.totalMissingPaths,
    required this.items,
  });

  bool get hasInvalidFiles => invalidMessageCount > 0 || partialImageGroupCount > 0;
  int get affectedRecordCount => invalidMessageCount + partialImageGroupCount;
}

/// Scans [messages] for file/image records whose local paths no longer exist on disk.
/// Does not mutate state or delete any files.
InvalidFileScanReport scanInvalidFileMessages(List<ChatMessage> messages) {
  invalidateLocalPathExistsCache();
  int invalidMessageCount = 0;
  int partialImageGroupCount = 0;
  int totalMissingPaths = 0;
  final items = <InvalidFileRecordItem>[];

  for (final msg in messages) {
    if (!msg.isFileBased) {
      continue;
    }

    if (msg.content.isEmpty) {
      invalidMessageCount++;
      items.add(
        InvalidFileRecordItem(
          messageId: msg.id,
          type: msg.type,
          displayName: msg.fileName ?? '未命名文件',
          missingCount: 1,
          removesEntireMessage: true,
        ),
      );
      continue;
    }

    final missing = findMissingFilePaths(msg);
    if (missing.isEmpty) {
      continue;
    }

    totalMissingPaths += missing.length;
    final removesEntire = missing.length >= msg.content.length;
    if (removesEntire) {
      invalidMessageCount++;
    } else {
      partialImageGroupCount++;
    }

    final displayName = (msg.fileName != null && msg.fileName!.isNotEmpty)
        ? msg.fileName!
        : (missing.first.fileName.isNotEmpty ? missing.first.fileName : '未命名文件');

    items.add(
      InvalidFileRecordItem(
        messageId: msg.id,
        type: msg.type,
        displayName: displayName,
        missingCount: missing.length,
        removesEntireMessage: removesEntire,
      ),
    );
  }

  return InvalidFileScanReport(
    invalidMessageCount: invalidMessageCount,
    partialImageGroupCount: partialImageGroupCount,
    totalMissingPaths: totalMissingPaths,
    items: List<InvalidFileRecordItem>.unmodifiable(items),
  );
}

/// Concise single-line summary for displaying a pinned message inside the top pinned banner.
String buildPinnedMessagePreview(ChatMessage message) {
  switch (message.type) {
    case ChatMessageType.text:
      return message.textContent.replaceAll(RegExp(r'\s+'), ' ').trim();
    case ChatMessageType.link:
      final title = message.linkMeta?.title;
      if (title != null && title.trim().isNotEmpty) {
        return '[链接] ${title.trim()}';
      }
      return '[链接] ${message.textContent.trim()}';
    case ChatMessageType.image:
      final name = message.fileName ?? message.primaryPath?.fileName ?? '图片';
      return '[图片] $name';
    case ChatMessageType.imageGroup:
      return '[图集] 共 ${message.filePaths.length} 张图片';
    case ChatMessageType.file:
      final name = message.fileName ?? message.primaryPath?.fileName ?? '文件';
      return '[文件] $name';
  }
}
