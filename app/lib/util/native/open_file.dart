import 'package:flutter/material.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart' as android_channel;
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/dialogs/cannot_open_file_dialog.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:open_file/open_file.dart';
import 'package:permission_handler/permission_handler.dart';

/// Opens the selected file which is stored on the device.
/// When [onFallbackShare] is provided and the OS has no direct viewer for the file
/// (common for `.ppt` / `.rar` / `.7z` on iPadOS and Android), it seamlessly opens
/// the native share / "Open In" sheet instead of showing a dead-end error dialog.
Future<void> openFile(
  BuildContext context,
  FileType fileType,
  String filePath, {
  void Function()? onDeleteTap,
  Future<bool> Function()? onFallbackShare,
}) async {
  if ((fileType == FileType.apk || filePath.toLowerCase().endsWith('.apk')) && checkPlatform([TargetPlatform.android])) {
    await Permission.requestInstallPackages.request();
  }

  if (filePath.startsWith('content://')) {
    try {
      await android_channel.openContentUri(uri: filePath);
      return;
    } catch (_) {
      if (onFallbackShare != null && await onFallbackShare()) {
        return;
      }
      if (context.mounted) {
        await CannotOpenFileDialog.open(context, filePath, onDeleteTap);
      }
      return;
    }
  }

  final fileOpenResult = await OpenFile.open(filePath);
  if (fileOpenResult.type != ResultType.done) {
    if (onFallbackShare != null && await onFallbackShare()) {
      return;
    }
    if (context.mounted) {
      await CannotOpenFileDialog.open(context, filePath, onDeleteTap);
    }
  }
}
