import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:localsend_app/util/chat_clipboard_helper.dart';
import 'package:localsend_app/util/native/platform_check.dart';

typedef WindowsNativePasteHandler = bool Function({required bool isSynthetic});

/// Bridges native Win32 paste commands (`Ctrl+V`, Chinese IME `Ctrl+V`,
/// `WM_PASTE`, and Windows 11 `Win+V` clipboard history synthetic `SendInput`)
/// from `flutter_window.cpp` directly into Dart.
///
/// This bypasses Flutter Windows Embedder issue #143997 where synthetic
/// `scancode == 0` key events from Windows 11 `Win+V` are silently dropped
/// before `HardwareKeyboard` or `EditableText` ever sees them.
class WindowsPasteChannel {
  WindowsPasteChannel._();

  static final WindowsPasteChannel instance = WindowsPasteChannel._();

  static const _channel = MethodChannel('org.localsend.chat/windows_paste');
  bool _initialized = false;
  bool _isDraggingOut = false;
  final List<WindowsNativePasteHandler> _handlers = [];
  final List<VoidCallback> _clipboardChangeListeners = [];

  /// True while a native Windows OLE drag-out (`DoDragDrop`) is in flight from this window,
  /// so our own `DropTarget` ignores self-hover / self-drop events cleanly.
  bool get isDraggingOut => _isDraggingOut;

  /// Initiates a native Windows OLE `DoDragDrop` (`CF_HDROP`, copy-only) operation so the user
  /// can drag local files or images directly out of LocalSend into Chrome, WeChat, Word,
  /// Photoshop, Antigravity, Desktop, etc.
  Future<bool> startNativeFileDrag(List<String> paths) async {
    if (!checkPlatform([TargetPlatform.windows]) || paths.isEmpty || _isDraggingOut) {
      return false;
    }
    ensureInitialized();
    _isDraggingOut = true;
    try {
      final result = await _channel.invokeMethod<bool>('startNativeFileDrag', paths);
      return result ?? false;
    } catch (_) {
      return false;
    } finally {
      // Keep the self-drop guard briefly while trailing Win32 OLE drag-leave events settle.
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 140), () {
          _isDraggingOut = false;
        }),
      );
    }
  }

  void ensureInitialized() {
    if (_initialized || !checkPlatform([TargetPlatform.windows])) {
      return;
    }
    _initialized = true;
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  void addHandler(WindowsNativePasteHandler handler) {
    ensureInitialized();
    _handlers.remove(handler);
    _handlers.add(handler);
  }

  void removeHandler(WindowsNativePasteHandler handler) {
    _handlers.remove(handler);
  }

  void addClipboardChangeListener(VoidCallback listener) {
    ensureInitialized();
    _clipboardChangeListeners.remove(listener);
    _clipboardChangeListeners.add(listener);
  }

  void removeClipboardChangeListener(VoidCallback listener) {
    _clipboardChangeListeners.remove(listener);
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onWindowsClipboardChanged') {
      for (final listener in List<VoidCallback>.from(_clipboardChangeListeners)) {
        listener();
      }
      return true;
    }
    if (call.method != 'onNativePaste') {
      return null;
    }
    final isSynthetic = call.arguments == true;

    // Try registered handlers from most recently attached (topmost active ChatPage) first.
    for (int i = _handlers.length - 1; i >= 0; i--) {
      if (_handlers[i](isSynthetic: isSynthetic)) {
        return true;
      }
    }

    // Fallback: paste plain text directly into whichever EditableText currently holds focus
    // (e.g. sidebar search bar, chat search bar, rename dialog, IP input dialog).
    unawaited(_pasteIntoFocusedEditableText(isSynthetic: isSynthetic));
    return true;
  }

  Future<void> _pasteIntoFocusedEditableText({required bool isSynthetic}) async {
    if (isSynthetic) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null || !focusContext.mounted) {
      return;
    }
    final editableState = focusContext.findAncestorStateOfType<EditableTextState>();
    if (editableState == null || !editableState.mounted || editableState.widget.readOnly) {
      return;
    }
    final text = await readSystemClipboardText(maxAttempts: 4);
    if (text == null || text.isEmpty || !editableState.mounted) {
      return;
    }
    final controller = editableState.widget.controller;
    final value = controller.value;
    final selection = value.selection;
    final rawStart = selection.isValid ? selection.start : value.text.length;
    final rawEnd = selection.isValid ? selection.end : value.text.length;
    final start = math.min(rawStart, rawEnd).clamp(0, value.text.length);
    final end = math.max(rawStart, rawEnd).clamp(0, value.text.length);
    controller.value = TextEditingValue(
      text: value.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }
}
