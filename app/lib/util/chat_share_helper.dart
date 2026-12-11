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
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:logging/logging.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:share_plus/share_plus.dart';

final _logger = Logger('ChatShareHelper');

/// Invokes the real native OS share sheet (Android HyperOS/System share panel, iOS UIActivityViewController,
/// Windows Share / macOS NSSharingService) via `share_plus` so the user can directly forward
/// files, images, links, or text to WeChat, QQ, Telegram, Notes, AirDrop, etc.
Future<bool> shareChatMessage(
  ChatMessage message, {
  Rect? sharePositionOrigin,
}) async {
  try {
    if (message.isFileBased) {
      final existingPaths = findExistingFilePaths(message);
      if (existingPaths.isEmpty) {
        return false;
      }
      final xFiles = existingPaths.map(XFile.new).toList(growable: false);
      await SharePlus.instance.share(
        ShareParams(
          files: xFiles,
          subject: message.fileName,
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
      return true;
    }

    final text = message.textContent.trim();
    if (text.isEmpty) {
      return false;
    }
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
    return true;
  } catch (e) {
    _logger.warning('Native share failed for message ${message.id}', e);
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
