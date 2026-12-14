import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

final _logger = Logger('IosChannel');
const _iosChannel = MethodChannel('ios-delegate-channel');

/// Writes a real UIImage to `UIPasteboard.general.image` on iOS/iPadOS so users can paste
/// chat images directly into WeChat, GoodNotes, Notes, Safari, etc.
Future<bool> copyImageToClipboardIos(String filePath) async {
  try {
    return await _iosChannel.invokeMethod<bool>('copyImageToClipboard', {
          'path': filePath,
        }) ??
        false;
  } catch (e) {
    _logger.warning('Could not copy image to clipboard on iOS', e);
    return false;
  }
}

/// Saves a copy of a local chat image into the iOS/iPadOS Photos library without deleting
/// the original file in the app's Documents directory.
Future<bool> saveImageToPhotosIos(String filePath) async {
  try {
    return await _iosChannel.invokeMethod<bool>('saveImageToPhotos', {
          'path': filePath,
        }) ??
        false;
  } catch (e) {
    _logger.warning('Could not save image to Photos on iOS', e);
    return false;
  }
}
