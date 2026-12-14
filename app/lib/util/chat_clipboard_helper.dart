import 'dart:io';

import 'package:flutter/services.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/util/determine_image_type.dart';
import 'package:localsend_app/util/image_converter.dart';
import 'package:localsend_app/util/native/cross_file_converters.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:logging/logging.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uri_content/uri_content.dart';

final _logger = Logger('ChatClipboardHelper');
final _uriContent = UriContent();

/// Normalized snapshot of the current system clipboard contents.
class ChatClipboardPayload {
  final String? text;
  final Uint8List? imageBytes;
  final String? imageFileName;
  final List<String> filePaths;

  const ChatClipboardPayload({
    this.text,
    this.imageBytes,
    this.imageFileName,
    this.filePaths = const [],
  });

  static const empty = ChatClipboardPayload();

  bool get hasText => text != null && text!.trim().isNotEmpty;
  bool get hasImage => imageBytes != null && imageBytes!.isNotEmpty;
  bool get hasFiles => filePaths.isNotEmpty;
  bool get hasMediaOrFiles => hasImage || hasFiles;
  bool get isEmpty => !hasText && !hasImage && !hasFiles;
}

/// Reads plain text from the system clipboard with a short retry loop on desktop
/// so Windows `Win + V` clipboard history (which momentarily locks `OpenClipboard`
/// right before injecting `Ctrl + V`) always succeeds reliably.
Future<String?> readSystemClipboardText({int maxAttempts = 3}) async {
  for (int attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text;
      if (text != null && text.isNotEmpty) {
        return text;
      }
    } catch (e) {
      _logger.fine('Clipboard.getData failed (attempt $attempt): $e');
    }

    if (checkPlatformIsDesktop()) {
      try {
        final fallbackText = await Pasteboard.text;
        if (fallbackText != null && fallbackText.isNotEmpty) {
          return fallbackText;
        }
      } catch (e) {
        _logger.fine('Pasteboard.text failed (attempt $attempt): $e');
      }
    }

    if (attempt + 1 < maxAttempts) {
      await Future<void>.delayed(const Duration(milliseconds: 45));
    }
  }
  return null;
}

/// Reads the system clipboard with full cross-platform safety.
///
/// Desktop APIs (`Pasteboard.files`, `Pasteboard.image`) are guarded so mobile
/// platforms and headless tests degrade safely without throwing.
///
/// When [mediaOnly] is true (used for `Ctrl+V` / `Cmd+V` interception), plain text
/// is still inspected so rich-text copies (e.g. Word/Excel placing both text and a
/// bitmap on the clipboard) paste as text rather than an unwanted screenshot dialog.
Future<ChatClipboardPayload> readSystemClipboard({
  bool mediaOnly = false,
  int maxAttempts = 4,
}) async {
  final attempts = maxAttempts < 1 ? 1 : maxAttempts;
  for (int attempt = 0; attempt < attempts; attempt++) {
    // 1. Check copied files (primarily desktop file managers).
    if (checkPlatformIsDesktop() || checkPlatform([TargetPlatform.iOS, TargetPlatform.android])) {
      try {
        final rawFiles = await Pasteboard.files();
        final validFiles = rawFiles
            .where((path) => path.isNotEmpty && (path.startsWith('content://') || File(path).existsSync()))
            .toList();
        if (validFiles.isNotEmpty) {
          return ChatClipboardPayload(filePaths: List<String>.unmodifiable(validFiles));
        }
      } catch (e) {
        _logger.fine('Pasteboard.files unavailable on current platform: $e');
      }
    }

    // 2. Check plain text (fast single attempt per cycle; if present alongside a bitmap like Word/Excel, prefer text).
    final quickText = await readSystemClipboardText(maxAttempts: 1);

    // 3. Check copied screenshot / bitmap image when there is no plain text.
    if ((quickText == null || quickText.trim().isEmpty) &&
        (checkPlatformIsDesktop() || checkPlatform([TargetPlatform.iOS, TargetPlatform.android]))) {
      try {
        final rawImage = await Pasteboard.image;
        if (rawImage != null && rawImage.isNotEmpty) {
          final normalized = await _normalizeClipboardImage(rawImage);
          return ChatClipboardPayload(
            imageBytes: normalized.bytes,
            imageFileName: normalized.fileName,
          );
        }
      } catch (e) {
        _logger.fine('Pasteboard.image unavailable on current platform: $e');
      }
    }

    if (quickText != null && quickText.trim().isNotEmpty) {
      return mediaOnly ? ChatClipboardPayload.empty : ChatClipboardPayload(text: quickText);
    }

    // Windows Win+V Clipboard History momentarily locks OpenClipboard right before
    // injecting Ctrl+V; wait briefly and retry ALL formats (files, text, AND images).
    if (attempt + 1 < attempts && checkPlatformIsDesktop()) {
      await Future<void>.delayed(const Duration(milliseconds: 55));
    } else {
      break;
    }
  }

  return ChatClipboardPayload.empty;
}

/// Converts a [ChatClipboardPayload]'s files or screenshot bytes into [CrossFile] items.
///
/// - Existing local files keep their original absolute path (never copied).
/// - RAM-only screenshots are written once to `<appSupportDir>/chat_history/clipboard_images/`
///   so they have a real local path for image previews and offline retry.
Future<List<CrossFile>> buildCrossFilesFromClipboardPayload(
  ChatClipboardPayload payload, {
  Directory? imageStorageDirOverride,
}) async {
  if (payload.hasFiles) {
    final result = <CrossFile>[];
    for (final path in payload.filePaths) {
      if (path.startsWith('content://')) {
        final uri = Uri.parse(path);
        final name = Uri.decodeComponent(uri.pathSegments.isNotEmpty ? uri.pathSegments.last : 'clipboard_file').fileName;
        final size = await _uriContent.getContentLength(uri) ?? 0;
        result.add(
          CrossFile(
            name: name.isEmpty ? 'clipboard_file' : name,
            fileType: name.guessFileType(),
            size: size,
            thumbnail: null,
            asset: null,
            path: path,
            bytes: null,
            lastModified: null,
            lastAccessed: null,
          ),
        );
        continue;
      }
      final file = File(path);
      if (file.existsSync()) {
        result.add(await CrossFileConverters.convertFile(file));
      }
    }
    return result;
  }

  if (payload.hasImage) {
    final savedFile = await persistTransientImageBytes(
      bytes: payload.imageBytes!,
      fileName: payload.imageFileName ?? _buildTimestampImageName('png'),
      subFolder: 'clipboard_images',
      storageDirOverride: imageStorageDirOverride,
    );
    return [
      CrossFile(
        name: p.basename(savedFile.path),
        fileType: FileType.image,
        size: payload.imageBytes!.length,
        thumbnail: null,
        asset: null,
        path: savedFile.path,
        bytes: null,
        lastModified: DateTime.now().toUtc().toIso8601String(),
        lastAccessed: null,
      ),
    ];
  }

  return const [];
}

/// Saves transient in-memory image bytes (e.g. screenshot or browser-dropped image)
/// into persistent app storage so chat records can reference a durable local absolute path.
Future<File> persistTransientImageBytes({
  required Uint8List bytes,
  required String fileName,
  required String subFolder,
  Directory? storageDirOverride,
}) async {
  Directory baseDir;
  if (storageDirOverride != null) {
    baseDir = storageDirOverride;
  } else {
    try {
      final supportDir = await getApplicationSupportDirectory();
      baseDir = Directory(p.join(supportDir.path, 'chat_history', subFolder));
    } catch (_) {
      baseDir = Directory(p.join(Directory.systemTemp.path, 'localsend_chat', subFolder));
    }
  }

  await baseDir.create(recursive: true);
  final safeName = fileName.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
  var target = File(p.join(baseDir.path, safeName));
  if (target.existsSync()) {
    final stem = p.basenameWithoutExtension(safeName);
    final ext = p.extension(safeName);
    target = File(p.join(baseDir.path, '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext'));
  }
  await target.writeAsBytes(bytes, flush: true);
  return target;
}

Future<({Uint8List bytes, String fileName})> _normalizeClipboardImage(Uint8List rawImage) async {
  Uint8List imageBytes = rawImage;
  String ext = determineImageType(rawImage);

  // On Windows, clipboard screenshots are often BMP; convert to PNG for smaller size & universal compatibility.
  if (ext == 'bmp') {
    try {
      imageBytes = await convertBmpToPng(rawImage);
      ext = 'png';
    } catch (e) {
      _logger.fine('BMP to PNG conversion skipped: $e');
    }
  }

  return (
    bytes: imageBytes,
    fileName: _buildTimestampImageName(ext),
  );
}

String _buildTimestampImageName(String extension) {
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return 'clipboard_${now.year}-${two(now.month)}-${two(now.day)}_${two(now.hour)}-${two(now.minute)}-${two(now.second)}.$extension';
}
