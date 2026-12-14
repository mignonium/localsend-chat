import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:uri_content/uri_content.dart';

final _uriContent = UriContent();
final _contentImageCache = <String, Uint8List>{};
const _maxCachedContentImages = 24;

/// Renders a local chat image from EITHER a direct filesystem path (`Image.file`)
/// OR an Android SAF `content://` URI (`UriContent` + bounded in-memory LRU cache),
/// so images sent via Android's document picker render cleanly instead of showing "expired".
class ChatLocalImage extends StatefulWidget {
  final String path;
  final BoxFit fit;
  final int? cacheWidth;
  final Widget Function(BuildContext context) errorBuilder;
  final Widget Function(BuildContext context)? loadingBuilder;

  const ChatLocalImage({
    required this.path,
    required this.fit,
    required this.errorBuilder,
    this.cacheWidth,
    this.loadingBuilder,
    super.key,
  });

  @override
  State<ChatLocalImage> createState() => _ChatLocalImageState();
}

class _ChatLocalImageState extends State<ChatLocalImage> {
  Future<Uint8List?>? _contentBytesFuture;

  @override
  void initState() {
    super.initState();
    _initIfContentUri();
  }

  @override
  void didUpdateWidget(covariant ChatLocalImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _contentBytesFuture = null;
      _initIfContentUri();
    }
  }

  void _initIfContentUri() {
    if (!widget.path.startsWith('content://')) return;
    if (_contentImageCache.containsKey(widget.path)) {
      final cached = _contentImageCache.remove(widget.path)!;
      _contentImageCache[widget.path] = cached;
      return;
    }
    _contentBytesFuture = _loadContentBytes(widget.path);
  }

  Future<Uint8List?> _loadContentBytes(String uriString) async {
    try {
      final bytes = await _uriContent.from(Uri.parse(uriString));
      if (bytes.isEmpty) return null;
      if (_contentImageCache.length >= _maxCachedContentImages) {
        _contentImageCache.remove(_contentImageCache.keys.first);
      }
      _contentImageCache[uriString] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.path.startsWith('content://')) {
      return Image.file(
        File(widget.path),
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (ctx, _, _) => widget.errorBuilder(ctx),
      );
    }

    final cached = _contentImageCache[widget.path];
    if (cached != null) {
      return Image.memory(
        cached,
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (ctx, _, _) => widget.errorBuilder(ctx),
      );
    }

    return FutureBuilder<Uint8List?>(
      future: _contentBytesFuture,
      builder: (ctx, snapshot) {
        final bytes = snapshot.data;
        if (bytes != null && bytes.isNotEmpty) {
          return Image.memory(
            bytes,
            fit: widget.fit,
            cacheWidth: widget.cacheWidth,
            gaplessPlayback: true,
            errorBuilder: (c, _, _) => widget.errorBuilder(c),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return widget.loadingBuilder?.call(ctx) ??
              const ColoredBox(
                color: Color(0x22000000),
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              );
        }
        return widget.errorBuilder(ctx);
      },
    );
  }
}
