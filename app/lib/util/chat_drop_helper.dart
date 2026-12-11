import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/util/chat_clipboard_helper.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/determine_image_type.dart';
import 'package:localsend_app/util/native/cross_file_converters.dart';
import 'package:localsend_app/util/send_ignore.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _logger = Logger('ChatDropHelper');

const _maxDownloadedImageBytes = 25 * 1024 * 1024; // 25 MB safety cap
const _downloadTimeout = Duration(seconds: 10);

/// Result of resolving dropped desktop items (files, folders, and browser images/links).
class ResolvedDropPayload {
  final List<CrossFile> files;
  final List<String> linkUrls;

  const ResolvedDropPayload({
    required this.files,
    required this.linkUrls,
  });

  bool get isEmpty => files.isEmpty && linkUrls.isEmpty;
}

/// Resolves arbitrary `desktop_drop` [XFile] entries into sendable [CrossFile]s and links:
/// - Regular local files: preserves original absolute path (never copies)
/// - Local directories: recursively collects files (respecting `.lsignore`)
/// - Windows `.url` shortcuts or browser-dragged `http(s)://` URLs:
///   - Downloads image URLs into durable app storage as local images
///   - Keeps non-image web URLs as rich link messages
/// - In-memory browser image drops without an on-disk path: persists image bytes
Future<ResolvedDropPayload> resolveDroppedItems(
  List<XFile> droppedItems, {
  Directory? imageStorageDirOverride,
  Future<({Uint8List bytes, String? contentType})?> Function(Uri uri)? imageFetcher,
}) async {
  final files = <CrossFile>[];
  final linkUrls = <String>[];

  for (final item in droppedItems) {
    final rawPath = item.path.trim();

    // 1. Direct web URL dropped from a browser (e.g. dragged image URL or tab link).
    if (_isHttpUrl(rawPath)) {
      await _resolveWebUrlDrop(
        rawPath,
        files: files,
        linkUrls: linkUrls,
        imageStorageDirOverride: imageStorageDirOverride,
        imageFetcher: imageFetcher,
      );
      continue;
    }

    // 2. Local directory dropped from Explorer / Finder: recursively enumerate files.
    if (rawPath.isNotEmpty && Directory(rawPath).existsSync()) {
      final folderFiles = await collectDirectoryCrossFiles(rawPath);
      files.addAll(folderFiles);
      continue;
    }

    // 3. Local file dropped from disk.
    if (rawPath.isNotEmpty && File(rawPath).existsSync()) {
      // Windows browsers sometimes drop a `.url` InternetShortcut file when dragging links/images.
      if (rawPath.extension == 'url') {
        final extractedUrl = await parseWindowsUrlShortcutFile(File(rawPath));
        if (extractedUrl != null) {
          await _resolveWebUrlDrop(
            extractedUrl,
            files: files,
            linkUrls: linkUrls,
            imageStorageDirOverride: imageStorageDirOverride,
            imageFetcher: imageFetcher,
          );
          continue;
        }
      }

      files.add(await CrossFileConverters.convertXFile(item));
      continue;
    }

    // 4. Fallback: virtual browser drag payload with in-memory bytes (no disk file).
    try {
      final bytes = await item.readAsBytes();
      if (bytes.isNotEmpty) {
        final inferredName = item.name.isNotEmpty ? item.name : 'dropped_${DateTime.now().millisecondsSinceEpoch}.${determineImageType(bytes)}';
        final saved = await persistTransientImageBytes(
          bytes: bytes,
          fileName: inferredName,
          subFolder: 'dropped_images',
          storageDirOverride: imageStorageDirOverride,
        );
        files.add(await CrossFileConverters.convertFile(saved));
      }
    } catch (e) {
      _logger.fine('Ignoring unreadable dropped item ($rawPath): $e');
    }
  }

  return ResolvedDropPayload(
    files: List<CrossFile>.unmodifiable(files),
    linkUrls: List<String>.unmodifiable(linkUrls),
  );
}

/// Recursively collects all non-ignored files inside [directoryPath] without copying them.
Future<List<CrossFile>> collectDirectoryCrossFiles(String directoryPath) async {
  final collected = <CrossFile>[];
  final sendIgnore = SendIgnore();

  try {
    await for (final entity in Directory(directoryPath).list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final baseName = p.basename(entity.path);
      if (baseName == '.DS_Store' || baseName == 'Thumbs.db') {
        continue;
      }

      final innerRelative = p.relative(entity.path, from: directoryPath).replaceAll('\\', '/');
      if (sendIgnore.isIgnoreFile(baseName)) {
        try {
          sendIgnore.loadIgnoreContent(
            parentPath: innerRelative.contains('/') ? p.dirname(innerRelative) : null,
            ignoreContents: await entity.readAsLines(),
          );
        } catch (_) {}
        continue;
      }

      if (sendIgnore.isIgnored(innerRelative)) {
        continue;
      }

      try {
        final stat = await entity.stat();
        collected.add(
          CrossFile(
            name: baseName,
            fileType: baseName.guessFileType(),
            size: stat.size,
            thumbnail: null,
            asset: null,
            path: entity.path,
            bytes: null,
            lastModified: stat.modified.toUtc().toIso8601String(),
            lastAccessed: stat.accessed.toUtc().toIso8601String(),
          ),
        );
      } catch (e) {
        _logger.warning('Skipping unreadable file in dropped folder: ${entity.path}', e);
      }
    }
  } catch (e) {
    _logger.warning('Failed to enumerate dropped directory: $directoryPath', e);
  }

  return collected;
}

/// Extracts `URL=...` from a Windows `.url` InternetShortcut file.
Future<String?> parseWindowsUrlShortcutFile(File file) async {
  try {
    final content = await file.readAsString();
    return parseWindowsUrlShortcutContent(content);
  } catch (_) {
    return null;
  }
}

/// Pure parser for Windows `.url` shortcut text (testable without disk).
String? parseWindowsUrlShortcutContent(String content) {
  for (final rawLine in content.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.toLowerCase().startsWith('url=')) {
      final candidate = line.substring(4).trim();
      if (_isHttpUrl(candidate)) {
        return candidate;
      }
    }
  }
  return null;
}

Future<void> _resolveWebUrlDrop(
  String rawUrl, {
  required List<CrossFile> files,
  required List<String> linkUrls,
  Directory? imageStorageDirOverride,
  Future<({Uint8List bytes, String? contentType})?> Function(Uri uri)? imageFetcher,
}) async {
  final uri = Uri.tryParse(rawUrl);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
    return;
  }

  // Try fetching as image if the URL looks like an image or if the server returns image/* content-type.
  final fetcher = imageFetcher ?? _downloadWebImage;
  final fetched = await fetcher(uri);
  if (fetched != null && fetched.bytes.isNotEmpty) {
    final ext = _resolveImageExtension(uri: uri, contentType: fetched.contentType, bytes: fetched.bytes);
    final rawBase = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    final fileName = rawBase.isNotEmpty && isImageFile(fileType: FileType.other, fileName: rawBase)
        ? rawBase
        : 'web_image_${DateTime.now().millisecondsSinceEpoch}.$ext';

    final saved = await persistTransientImageBytes(
      bytes: fetched.bytes,
      fileName: fileName,
      subFolder: 'dropped_images',
      storageDirOverride: imageStorageDirOverride,
    );

    files.add(
      CrossFile(
        name: p.basename(saved.path),
        fileType: FileType.image,
        size: fetched.bytes.length,
        thumbnail: null,
        asset: null,
        path: saved.path,
        bytes: null,
        lastModified: DateTime.now().toUtc().toIso8601String(),
        lastAccessed: null,
      ),
    );
    return;
  }

  // Not an image URL -> send as rich link message.
  linkUrls.add(rawUrl);
}

Future<({Uint8List bytes, String? contentType})?> _downloadWebImage(Uri uri) async {
  final client = HttpClient()..connectionTimeout = _downloadTimeout;
  try {
    final request = await client.getUrl(uri).timeout(_downloadTimeout);
    request.followRedirects = true;
    request.maxRedirects = 4;
    request.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) LocalSend/1.19');
    request.headers.set(HttpHeaders.acceptHeader, 'image/*,*/*;q=0.8');

    final response = await request.close().timeout(_downloadTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return null;
    }

    final mimeType = response.headers.contentType?.mimeType.toLowerCase();
    final pathLooksLikeImage = isImageFile(fileType: FileType.other, path: uri.path);
    if (mimeType != null && !mimeType.startsWith('image/') && !pathLooksLikeImage) {
      return null;
    }

    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(_downloadTimeout)) {
      builder.add(chunk);
      if (builder.length > _maxDownloadedImageBytes) {
        return null;
      }
    }

    final bytes = builder.takeBytes();
    if (bytes.isEmpty) {
      return null;
    }
    return (bytes: bytes, contentType: mimeType);
  } catch (e) {
    _logger.fine('Dropped URL is not a downloadable image ($uri): $e');
    return null;
  } finally {
    client.close(force: true);
  }
}

String _resolveImageExtension({
  required Uri uri,
  required String? contentType,
  required Uint8List bytes,
}) {
  switch (contentType) {
    case 'image/png':
      return 'png';
    case 'image/jpeg':
    case 'image/jpg':
      return 'jpg';
    case 'image/webp':
      return 'webp';
    case 'image/gif':
      return 'gif';
    case 'image/bmp':
      return 'bmp';
    case 'image/svg+xml':
      return 'svg';
  }
  final pathExt = uri.path.extension;
  if (pathExt.isNotEmpty && isImageFile(fileType: FileType.other, path: uri.path)) {
    return pathExt;
  }
  return determineImageType(bytes);
}

bool _isHttpUrl(String value) {
  final lower = value.toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}
