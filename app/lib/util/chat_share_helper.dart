import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/chat/chat_peer_info.dart';
import 'package:localsend_app/model/chat/local_self_device.dart';
import 'package:localsend_app/model/persistence/favorite_device.dart';
import 'package:localsend_app/provider/chat/chat_provider.dart';
import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart' as android_channel;
import 'package:localsend_app/util/native/channel/ios_channel.dart' as ios_channel;
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:logging/logging.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:share_plus/share_plus.dart';

final _logger = Logger('ChatShareHelper');

/// Resolves a reliable MIME type for common document/archive/media formats
/// so iOS/Android share sheets (e.g. `.ppt`, `.pptx`, `.rar`, `.pdf`) recognize them accurately.
String resolveChatFileMimeType(String path) {
  final dot = path.lastIndexOf('.');
  final ext = dot == -1 ? '' : path.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'ppt' => 'application/vnd.ms-powerpoint',
    'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'doc' => 'application/msword',
    'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'pdf' => 'application/pdf',
    'zip' => 'application/zip',
    'rar' => 'application/vnd.rar',
    '7z' => 'application/x-7z-compressed',
    'txt' || 'md' || 'log' => 'text/plain',
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'heic' => 'image/heic',
    'mp4' => 'video/mp4',
    'mov' => 'video/quicktime',
    'mp3' => 'audio/mpeg',
    _ => 'application/octet-stream',
  };
}

/// Computes a non-zero popover anchor [Rect] required by iPadOS `UIActivityViewController`.
Rect resolveShareOriginRect(BuildContext? context, Rect? explicitOrigin) {
  if (explicitOrigin != null && !explicitOrigin.isEmpty) {
    return explicitOrigin;
  }
  if (context != null && context.mounted) {
    final renderObject = context.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize && !renderObject.size.isEmpty) {
      final offset = renderObject.localToGlobal(Offset.zero);
      return offset & renderObject.size;
    }
    final screen = MediaQuery.maybeSizeOf(context);
    if (screen != null && !screen.isEmpty) {
      return Rect.fromLTWH(screen.width / 2 - 1, screen.height / 2 - 1, 2, 2);
    }
  }
  return const Rect.fromLTWH(200, 200, 2, 2);
}

void _showShareFeedbackSnackBar(ScaffoldMessengerState? messenger, String text) {
  if (messenger == null || !messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xE622262E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        content: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13)),
        duration: const Duration(milliseconds: 2200),
      ),
    );
}

/// Invokes universal native sharing across **ALL platforms and ALL file formats**
/// (`.ppt`, `.pptx`, `.pdf`, `.rar`, `.docx`, images, videos, links, text):
/// - **Android**: Native `MainActivity.shareFilesNative` via LocalSend's FileProvider (preserves filenames + exact MIME).
/// - **iPad / iOS**: `share_plus` with guaranteed non-null `sharePositionOrigin` popover anchor + explicit MIME.
/// - **Windows / Linux**: Copies actual file objects (`CF_HDROP`) to system clipboard so users can immediately
///   `Ctrl+V` into WeChat, QQ, Browser, Email, or Explorer (since `share_plus` does not support Win32 file sharing).
Future<bool> shareChatMessage(
  ChatMessage message, {
  BuildContext? context,
  Rect? sharePositionOrigin,
}) async {
  // Capture ScaffoldMessenger and iPad popover rect synchronously before any async gap.
  final messenger = (context != null && context.mounted) ? ScaffoldMessenger.maybeOf(context) : null;
  final origin = resolveShareOriginRect(context, sharePositionOrigin);
  try {
    if (message.isFileBased) {
      final existingPaths = findExistingFilePaths(message);
      if (existingPaths.isEmpty) {
        _showShareFeedbackSnackBar(messenger, '本地原文件不存在或已被移动');
        return false;
      }

      if (checkPlatform([TargetPlatform.android])) {
        final ok = await android_channel.shareFilesAndroid(existingPaths, title: message.fileName);
        if (ok) return true;
      }

      if (Platform.isWindows || Platform.isLinux) {
        await Pasteboard.writeFiles(existingPaths);
        final displayName = message.fileName ?? existingPaths.first.split(Platform.pathSeparator).last;
        _showShareFeedbackSnackBar(
          messenger,
          '已复制文件「$displayName」，可直接 Ctrl+V 粘贴到微信/QQ/浏览器，或直接拖出',
        );
        return true;
      }

      final xFiles = existingPaths
          .map(
            (path) => XFile(
              path,
              name: message.fileName ?? path.split(Platform.pathSeparator).last,
              mimeType: resolveChatFileMimeType(path),
            ),
          )
          .toList(growable: false);
      await SharePlus.instance.share(
        ShareParams(
          files: xFiles,
          subject: message.fileName,
          sharePositionOrigin: origin,
        ),
      );
      return true;
    }

    final text = message.textContent.trim();
    if (text.isEmpty) {
      return false;
    }
    if (Platform.isWindows || Platform.isLinux) {
      await Clipboard.setData(ClipboardData(text: text));
      _showShareFeedbackSnackBar(messenger, '已复制文字到剪贴板，可直接 Ctrl+V 分享');
      return true;
    }
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        sharePositionOrigin: origin,
      ),
    );
    return true;
  } catch (e) {
    _logger.warning('Native share failed for message ${message.id}', e);
    _showShareFeedbackSnackBar(messenger, '分享失败，请重试');
    return false;
  }
}

/// Copies a local image file to the OS clipboard as an actual image (not just a path string)
/// so the user can paste it directly into WeChat, QQ, Word, Photoshop, Telegram, etc.
Future<bool> copyChatImageToClipboard(String filePath) async {
  if (filePath.trim().isEmpty) {
    return false;
  }

  try {
    if (checkPlatform([TargetPlatform.android])) {
      return await android_channel.copyImageToClipboardAndroid(filePath);
    }

    if (!File(filePath).existsSync()) {
      return false;
    }

    if (checkPlatform([TargetPlatform.iOS])) {
      return await ios_channel.copyImageToClipboardIos(filePath);
    }

    if (Platform.isWindows) {
      // Write bitmap directly to Windows clipboard via STA PowerShell so chat/editor apps
      // (WeChat, QQ, Word, Photoshop, Browser) receive true CF_BITMAP / PNG image data.
      final escapedPath = filePath.replaceAll("'", "''");
      final script =
          'Add-Type -AssemblyName System.Windows.Forms; '
          'Add-Type -AssemblyName System.Drawing; '
          "\$img = [System.Drawing.Image]::FromFile('$escapedPath'); "
          'try { [System.Windows.Forms.Clipboard]::SetImage(\$img) } finally { \$img.Dispose() }';
      final result = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-STA', '-Command', script],
      );
      if (result.exitCode == 0) {
        return true;
      }
      _logger.warning('PowerShell clipboard SetImage failed (${result.exitCode}): ${result.stderr}');
      // Fallback to file-drop clipboard list via pasteboard.
      await Pasteboard.writeFiles([filePath]);
      return true;
    }

    if (Platform.isMacOS || Platform.isLinux) {
      await Pasteboard.writeFiles([filePath]);
      return true;
    }

    // Fallback for any other platform: copy path text.
    await Clipboard.setData(ClipboardData(text: filePath));
    return true;
  } catch (e) {
    _logger.warning('Failed to copy image to clipboard: $filePath', e);
    try {
      if (checkPlatformIsDesktop() && File(filePath).existsSync()) {
        await Pasteboard.writeFiles([filePath]);
        return true;
      }
    } catch (_) {}
    return false;
  }
}

/// Persists a custom nickname for a peer device so it shows consistently across
/// the contacts list, chat header, and future sessions.
Future<void> renamePeerDevice({
  required Ref ref,
  required Device device,
  required String newAlias,
}) async {
  final trimmed = newAlias.trim();
  if (trimmed.isEmpty || isLocalSelfFingerprint(device.fingerprint)) {
    return;
  }

  final favorites = ref.read(favoritesProvider);
  final existingFav = favorites.firstWhereOrNull((f) => f.fingerprint == device.fingerprint);
  if (existingFav != null) {
    await ref
        .redux(favoritesProvider)
        .dispatchAsync(
          UpdateFavoriteAction(
            existingFav.copyWith(
              alias: trimmed,
              customAlias: true,
              ip: (device.ip != null && !device.ip!.startsWith('offline-')) ? device.ip! : existingFav.ip,
              port: device.port > 0 ? device.port : existingFav.port,
            ),
          ),
        );
  } else {
    final safeIp = (device.ip != null && !device.ip!.startsWith('offline-')) ? device.ip! : '0.0.0.0';
    await ref
        .redux(favoritesProvider)
        .dispatchAsync(
          AddFavoriteAction(
            FavoriteDevice.fromValues(
              fingerprint: device.fingerprint,
              ip: safeIp,
              port: device.port > 0 ? device.port : 53317,
              alias: trimmed,
            ).copyWith(customAlias: true),
          ),
        );
  }

  final existingPeer = ref.read(chatProvider).peers[device.fingerprint];
  await ref
      .redux(chatProvider)
      .dispatchAsync(
        UpsertChatPeerAction(
          existingPeer != null
              ? existingPeer.copyWith(alias: trimmed)
              : ChatPeerInfo.fromDevice(device.copyWith(alias: trimmed)),
        ),
      );
}

/// Opens a clean Telegram-style dialog to rename a peer device.
Future<String?> showRenamePeerDialog(
  BuildContext context,
  Ref ref, {
  required Device device,
  required String currentName,
}) async {
  if (isLocalSelfFingerprint(device.fingerprint)) {
    return null;
  }
  final controller = TextEditingController(text: currentName);
  final confirmed = await showDialog<String>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('修改设备备注名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '例如：我的电脑 / 小米手机',
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
          ),
          onSubmitted: (value) => Navigator.of(ctx).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      );
    },
  );
  controller.dispose();

  if (confirmed != null && confirmed.trim().isNotEmpty && confirmed.trim() != currentName) {
    await renamePeerDevice(ref: ref, device: device, newAlias: confirmed.trim());
    return confirmed.trim();
  }
  return null;
}
