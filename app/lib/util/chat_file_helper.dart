import 'dart:convert';
import 'dart:io';

import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

final _urlRegex = RegExp(
  r'https?:\/\/[^\s<>"{}|\\^`\[\]]+',
  caseSensitive: false,
);

/// Extracts the first HTTP/HTTPS URL in [text], or null if none is found.
String? extractFirstUrl(String text) {
  final match = _urlRegex.firstMatch(text);
  if (match == null) {
    return null;
  }
  var url = match.group(0)!;
  // Strip common trailing punctuation from prose URLs.
  while (url.isNotEmpty && '.,;:!?)】》。，；：！？'.contains(url[url.length - 1])) {
    url = url.substring(0, url.length - 1);
  }
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return null;
  }
  return url;
}

/// Returns true if [text] contains an HTTP/HTTPS link (pure URL or URL with text).
bool containsUrl(String text) => extractFirstUrl(text) != null;

/// Returns true if [text] trimmed is a standalone HTTP/HTTPS URL.
bool isPureUrl(String text) {
  final trimmed = text.trim();
  final extracted = extractFirstUrl(trimmed);
  return extracted != null && extracted == trimmed;
}

/// Returns true if [path] is a plain filesystem path (not an Android `content://` URI).
bool isDirectLocalFilePath(String path) {
  return path.isNotEmpty && !path.startsWith('content://');
}

final Map<String, ({bool exists, int checkedAtMs})> _localPathExistsCache = {};
const int _localPathCacheTtlMs = 4000;

/// Clears cached `existsSync` results (e.g. before running a manual invalid-file audit).
void invalidateLocalPathExistsCache() {
  _localPathExistsCache.clear();
}

/// Checks whether a single local path still exists on disk.
/// Uses a short 4-second in-memory TTL cache to avoid blocking the UI thread with repeated
/// synchronous disk/antivirus probes during 120Hz scrolling.
/// Android `content://` URIs cannot be probed synchronously via `dart:io.File`, so they are treated as existing.
bool checkLocalPathExistsSync(String path, {bool bypassCache = false}) {
  if (path.isEmpty) {
    return false;
  }
  if (path.startsWith('content://')) {
    return true;
  }
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  if (!bypassCache) {
    final cached = _localPathExistsCache[path];
    if (cached != null && nowMs - cached.checkedAtMs < _localPathCacheTtlMs) {
      return cached.exists;
    }
  }
  bool exists;
  try {
    exists = File(path).existsSync();
  } catch (_) {
    exists = false;
  }
  if (_localPathExistsCache.length > 512) {
    _localPathExistsCache.clear();
  }
  _localPathExistsCache[path] = (exists: exists, checkedAtMs: nowMs);
  return exists;
}

/// Checks whether a [ChatMessage]'s referenced local file(s) still exist on disk.
/// Non-file messages (text / link) always return true.
bool checkChatMessageFilesExist(ChatMessage message) {
  if (!message.isFileBased) {
    return true;
  }
  if (message.content.isEmpty) {
    return false;
  }
  return message.content.any(checkLocalPathExistsSync);
}

/// Returns every local file path referenced by [message] that no longer exists on disk.
List<String> findMissingFilePaths(ChatMessage message) {
  if (!message.isFileBased) {
    return const [];
  }
  return message.content.where((p) => !checkLocalPathExistsSync(p)).toList();
}

/// Returns every local file path referenced by [message] that currently exists on disk.
List<String> findExistingFilePaths(ChatMessage message) {
  if (!message.isFileBased) {
    return const [];
  }
  return message.content.where(checkLocalPathExistsSync).toList();
}

/// Formats [bytes] into a concise human-readable file size string (e.g. `12.4 MB`).
String formatChatFileSize(int? bytes) {
  if (bytes == null || bytes < 0) {
    return '';
  }
  if (bytes < 1024) {
    return '$bytes B';
  }
  const units = ['KB', 'MB', 'GB', 'TB'];
  double size = bytes / 1024.0;
  int unitIndex = 0;
  while (size >= 1024.0 && unitIndex < units.length - 1) {
    size /= 1024.0;
    unitIndex++;
  }
  final formatted = size >= 100 ? size.toStringAsFixed(0) : (size >= 10 ? size.toStringAsFixed(1) : size.toStringAsFixed(2));
  return '$formatted ${units[unitIndex]}';
}

/// Returns true if a file name or [FileType] should be treated as an image.
bool isImageFile({required FileType fileType, String? fileName, String? path}) {
  if (fileType == FileType.image) {
    return true;
  }
  final ext = (fileName ?? path ?? '').extension;
  return const {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif', 'avif', 'dng'}.contains(ext);
}

/// Minimum batch image count that automatically merges into a single [ChatMessageType.imageGroup].
const int imageGroupMergeThreshold = 4;

/// Draft chat record paired with the outgoing [CrossFile] indices it represents.
class OutgoingChatDraft {
  final ChatMessage message;
  final List<int> fileIndices;

  const OutgoingChatDraft({
    required this.message,
    required this.fileIndices,
  });
}

/// Converts a batch of outgoing [CrossFile]s into structured [ChatMessage] drafts:
/// - Inline text messages (`path == null && bytes != null && fileType == FileType.text`) -> `text` or `link`
/// - When 4 or more path-backed images are sent together -> merged into one `image_group`
/// - Fewer than 4 images -> individual `image` records
/// - All other files -> individual `file` records
///
/// Only stores local absolute paths; never copies source files.
List<OutgoingChatDraft> buildOutgoingChatDrafts({
  required String peerFingerprint,
  required List<CrossFile> files,
  required ChatMessageStatus status,
  DateTime? timestamp,
}) {
  final now = (timestamp ?? DateTime.now()).toUtc();
  final drafts = <OutgoingChatDraft>[];

  final imageIndices = <int>[];
  for (int i = 0; i < files.length; i++) {
    final file = files[i];
    if (file.path != null && file.path!.isNotEmpty && isImageFile(fileType: file.fileType, fileName: file.name, path: file.path)) {
      imageIndices.add(i);
    }
  }

  final shouldMergeImages = imageIndices.length >= imageGroupMergeThreshold;
  bool imageGroupEmitted = false;

  for (int i = 0; i < files.length; i++) {
    final file = files[i];

    // Inline text / link message
    if (file.path == null && file.bytes != null && file.fileType == FileType.text) {
      final text = utf8.decode(file.bytes!, allowMalformed: true);
      final url = extractFirstUrl(text);
      final isLink = url != null;
      drafts.add(
        OutgoingChatDraft(
          fileIndices: [i],
          message: ChatMessage(
            id: _uuid.v4(),
            peerFingerprint: peerFingerprint,
            direction: ChatDirection.sent,
            type: isLink ? ChatMessageType.link : ChatMessageType.text,
            content: [text],
            fileName: null,
            fileSize: file.size,
            timestamp: now,
            status: status,
            linkMeta: isLink ? ChatLinkMeta(url: url) : null,
          ),
        ),
      );
      continue;
    }

    // Batch of 4+ images merged into one compact image_group record
    if (shouldMergeImages && imageIndices.contains(i)) {
      if (!imageGroupEmitted) {
        imageGroupEmitted = true;
        final paths = [for (final idx in imageIndices) files[idx].path!];
        final totalSize = imageIndices.fold<int>(0, (sum, idx) => sum + files[idx].size);
        drafts.add(
          OutgoingChatDraft(
            fileIndices: List<int>.unmodifiable(imageIndices),
            message: ChatMessage(
              id: _uuid.v4(),
              peerFingerprint: peerFingerprint,
              direction: ChatDirection.sent,
              type: ChatMessageType.imageGroup,
              content: List<String>.unmodifiable(paths),
              fileName: '${paths.length} 张图片',
              fileSize: totalSize,
              timestamp: now,
              status: status,
            ),
          ),
        );
      }
      continue;
    }

    final path = file.path;
    final isImg = path != null && path.isNotEmpty && isImageFile(fileType: file.fileType, fileName: file.name, path: path);
    drafts.add(
      OutgoingChatDraft(
        fileIndices: [i],
        message: ChatMessage(
          id: _uuid.v4(),
          peerFingerprint: peerFingerprint,
          direction: ChatDirection.sent,
          type: isImg ? ChatMessageType.image : ChatMessageType.file,
          content: path != null && path.isNotEmpty ? [path] : const [],
          fileName: file.name,
          fileSize: file.size,
          timestamp: now,
          status: status,
        ),
      ),
    );
  }

  return drafts;
}

/// Rebuilds [CrossFile] payloads from a persisted [ChatMessage] for silent offline retry.
/// Returns `null` if a required local file no longer exists on disk.
Future<List<CrossFile>?> rebuildCrossFilesForMessage(ChatMessage message) async {
  switch (message.type) {
    case ChatMessageType.text:
    case ChatMessageType.link:
      final bytes = utf8.encode(message.textContent);
      return [
        CrossFile(
          name: '${_uuid.v4()}.txt',
          fileType: FileType.text,
          size: bytes.length,
          thumbnail: null,
          asset: null,
          path: null,
          bytes: bytes,
          lastModified: null,
          lastAccessed: null,
        ),
      ];
    case ChatMessageType.image:
    case ChatMessageType.imageGroup:
    case ChatMessageType.file:
      if (message.content.isEmpty) {
        return null;
      }
      final result = <CrossFile>[];
      for (final filePath in message.content) {
        if (!checkLocalPathExistsSync(filePath)) {
          return null;
        }
        int size = message.fileSize ?? 0;
        String? lastModified;
        if (!filePath.startsWith('content://')) {
          final file = File(filePath);
          final stat = await file.stat();
          size = stat.size;
          lastModified = stat.modified.toUtc().toIso8601String();
        }
        final name = (message.content.length == 1 && message.fileName != null && message.fileName!.isNotEmpty)
            ? message.fileName!
            : filePath.fileName;
        result.add(
          CrossFile(
            name: name,
            fileType: message.type == ChatMessageType.image || message.type == ChatMessageType.imageGroup
                ? FileType.image
                : name.guessFileType(),
            size: size,
            thumbnail: null,
            asset: null,
            path: filePath,
            bytes: null,
            lastModified: lastModified,
            lastAccessed: null,
          ),
        );
      }
      return result;
  }
}
