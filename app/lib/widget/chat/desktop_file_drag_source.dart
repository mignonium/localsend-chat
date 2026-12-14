import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/util/windows_paste_channel.dart';

/// Enables native Windows OLE drag-out (`CF_HDROP`) on any valid local file card or image bubble.
///
/// Simply press and drag with the left mouse button (> 8px) to drop PDFs, archives, documents,
/// or images directly into external apps (Chrome, WeChat, Word, Photoshop, Desktop, etc.).
/// On mobile / non-Windows platforms this degrades to a zero-overhead passthrough.
class DesktopFileDragSource extends StatefulWidget {
  final List<String> paths;
  final bool enabled;
  final Widget child;

  const DesktopFileDragSource({
    required this.paths,
    required this.child,
    this.enabled = true,
    super.key,
  });

  @override
  State<DesktopFileDragSource> createState() => _DesktopFileDragSourceState();
}

class _DesktopFileDragSourceState extends State<DesktopFileDragSource> {
  static const double _dragThresholdPx = 8.0;

  int? _activePointer;
  Offset? _downPosition;
  bool _dragTriggered = false;

  void _reset() {
    _activePointer = null;
    _downPosition = null;
    _dragTriggered = false;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.paths.isEmpty || !checkPlatform([TargetPlatform.windows])) {
      return widget.child;
    }

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (event.kind == PointerDeviceKind.mouse && event.buttons == kPrimaryMouseButton) {
          _activePointer = event.pointer;
          _downPosition = event.position;
          _dragTriggered = false;
        }
      },
      onPointerMove: (event) {
        if (_dragTriggered || _activePointer != event.pointer || _downPosition == null) {
          return;
        }
        if ((event.buttons & kPrimaryMouseButton) == 0) {
          _reset();
          return;
        }
        if ((event.position - _downPosition!).distance >= _dragThresholdPx) {
          _dragTriggered = true;
          final dragPaths = List<String>.from(widget.paths);
          unawaited(
            WindowsPasteChannel.instance.startNativeFileDrag(dragPaths).whenComplete(() {
              if (mounted) {
                _reset();
              }
            }),
          );
        }
      },
      onPointerUp: (event) {
        if (_activePointer == event.pointer) {
          _reset();
        }
      },
      onPointerCancel: (event) {
        if (_activePointer == event.pointer) {
          _reset();
        }
      },
      child: widget.child,
    );
  }
}
