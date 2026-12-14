import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:localsend_app/model/chat/local_self_device.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/provider/chat/chat_appearance_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/util/chat_clipboard_helper.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/util/windows_paste_channel.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:uuid/uuid.dart';

final _logger = Logger('ClipboardSync');
const _uuid = Uuid();
const _androidChannel = MethodChannel('org.localsend.localsend_app/localsend');

/// Wire marker embedded in silent LocalSend text handshakes (`HTTP 204`) so
/// LAN universal clipboard sync rides 100% on LocalSend's native TLS protocol
/// without ever writing into chat history or triggering ReceivePage popups.
const clipboardSyncWirePrefix = '__LS_CLIPBOARD_SYNC_V1__\n';

/// Cap synced clipboard text safely below LocalSend's 16 KB inline message limit
/// so every sync finishes in a single ~15ms HTTP 204 round-trip with zero disk I/O.
const maxClipboardSyncBytes = 12 * 1024;

class ClipboardSyncPayload {
  final String originFingerprint;
  final String text;

  const ClipboardSyncPayload({
    required this.originFingerprint,
    required this.text,
  });
}

/// Encodes plain text into a silent LocalSend clipboard sync envelope.
/// Returns `null` if [text] is empty or exceeds [maxClipboardSyncBytes].
String? encodeClipboardSyncPayload({
  required String originFingerprint,
  required String text,
}) {
  if (text.trim().isEmpty) {
    return null;
  }
  final encoded = '$clipboardSyncWirePrefix$originFingerprint\n$text';
  if (utf8.encode(encoded).length > maxClipboardSyncBytes) {
    return null;
  }
  return encoded;
}

/// Decodes an incoming LocalSend inline message if it carries a silent clipboard sync packet.
/// Returns `null` for ordinary chat messages.
ClipboardSyncPayload? decodeClipboardSyncPayload(String? raw) {
  if (raw == null || !raw.startsWith(clipboardSyncWirePrefix)) {
    return null;
  }
  final rest = raw.substring(clipboardSyncWirePrefix.length);
  final firstNewline = rest.indexOf('\n');
  if (firstNewline <= 0 || firstNewline + 1 >= rest.length) {
    return null;
  }
  final origin = rest.substring(0, firstNewline).trim();
  final text = rest.substring(firstNewline + 1);
  if (text.trim().isEmpty) {
    return null;
  }
  return ClipboardSyncPayload(originFingerprint: origin, text: text);
}

class ClipboardSyncState {
  final DateTime? lastSyncedAt;
  final String? lastDirection; // 'sent' | 'received'
  final String? lastPeerAlias;
  final String? lastPreview;

  const ClipboardSyncState({
    this.lastSyncedAt,
    this.lastDirection,
    this.lastPeerAlias,
    this.lastPreview,
  });
}

/// Apple Universal Clipboard-inspired LAN clipboard synchronizer:
/// - **Windows -> Android**: Listens natively to Win32 `WM_CLIPBOARDUPDATE` (`AddClipboardFormatListener`)
///   with zero polling and silently pushes every copied text/URL straight into online Android clipboards.
/// - **Android -> Windows**: Pushes automatically when returning to LocalSend (`AppLifecycleState.resumed`),
///   instantly via Android's native text-selection menu ("传到电脑" `ACTION_PROCESS_TEXT` without leaving WeChat/Chrome!),
///   or via one-tap manual sync.
/// - Built-in echo suppression guarantees zero infinite loops and zero chat-history spam.
final clipboardSyncProvider = NotifierProvider<ClipboardSyncNotifier, ClipboardSyncState>((ref) {
  return ClipboardSyncNotifier();
});

class ClipboardSyncNotifier extends Notifier<ClipboardSyncState> {
  bool _started = false;
  String? _lastSyncedText;
  DateTime? _suppressLocalEventsUntil;
  Timer? _windowsDebounce;

  @override
  ClipboardSyncState init() => const ClipboardSyncState();

  @override
  void dispose() {
    _windowsDebounce?.cancel();
    if (_started && checkPlatform([TargetPlatform.windows])) {
      WindowsPasteChannel.instance.removeClipboardChangeListener(_onWindowsClipboardEvent);
    }
    super.dispose();
  }

  /// Attaches platform-native clipboard hooks once during app startup (`postInit`).
  Future<void> startListening() async {
    if (_started) {
      return;
    }
    _started = true;

    // Seed with current clipboard text so launching the app does NOT unexpectedly
    // broadcast stale text copied hours ago.
    try {
      final initial = await readSystemClipboardText(maxAttempts: 1);
      if (initial != null && initial.trim().isNotEmpty) {
        _lastSyncedText = initial;
      }
    } catch (_) {}

    if (checkPlatform([TargetPlatform.windows])) {
      WindowsPasteChannel.instance.addClipboardChangeListener(_onWindowsClipboardEvent);
    } else if (checkPlatform([TargetPlatform.android])) {
      _androidChannel.setMethodCallHandler((call) async {
        if (call.method == 'onQuickClipboardText') {
          final text = (call.arguments as String?)?.trim();
          if (text != null && text.isNotEmpty) {
            await pushTextToOnlinePeers(text, force: true);
          }
          return true;
        }
        return null;
      });

      // Flush any text passed via cold-start "传到电脑" ACTION_PROCESS_TEXT intent.
      try {
        final pending = await _androidChannel.invokeMethod<String>('takePendingQuickClipboardText');
        if (pending != null && pending.trim().isNotEmpty) {
          // Give LAN discovery a moment if cold-launched, then push.
          unawaited(
            Future<void>.delayed(const Duration(milliseconds: 900), () async {
              await pushTextToOnlinePeers(pending.trim(), force: true);
            }),
          );
        }
      } catch (e) {
        _logger.fine('takePendingQuickClipboardText unavailable: $e');
      }
    }
  }

  void _onWindowsClipboardEvent() {
    if (!_isEnabled()) {
      return;
    }
    final suppressUntil = _suppressLocalEventsUntil;
    if (suppressUntil != null && DateTime.now().isBefore(suppressUntil)) {
      return;
    }
    _windowsDebounce?.cancel();
    _windowsDebounce = Timer(const Duration(milliseconds: 180), () {
      unawaited(syncLocalClipboardIfChanged());
    });
  }

  bool _isEnabled() {
    try {
      return ref.read(chatAppearanceProvider).clipboardSyncEnabled;
    } catch (_) {
      return true;
    }
  }

  String _selfFingerprint() {
    try {
      return ref.read(persistenceProvider).getSecurityContext().certificateHash;
    } catch (_) {
      return 'local';
    }
  }

  /// Reads the current system clipboard text and silently pushes it to online LAN peers
  /// if it changed since the last sync (or if [force] is true).
  /// Returns the number of online peers targeted.
  Future<int> syncLocalClipboardIfChanged({bool force = false}) async {
    if (!force && !_isEnabled()) {
      return 0;
    }
    final suppressUntil = _suppressLocalEventsUntil;
    if (!force && suppressUntil != null && DateTime.now().isBefore(suppressUntil)) {
      return 0;
    }

    final text = await readSystemClipboardText(maxAttempts: 2);
    if (text == null || text.trim().isEmpty) {
      return 0;
    }
    return pushTextToOnlinePeers(text, force: force);
  }

  /// Silently pushes [text] to all currently online LAN devices over LocalSend's native protocol.
  /// Never writes into chat history and never queues offline.
  Future<int> pushTextToOnlinePeers(String text, {bool force = false}) async {
    if (!force && !_isEnabled()) {
      return 0;
    }
    if (!force && text == _lastSyncedText) {
      return 0;
    }

    final selfFp = _selfFingerprint();
    final envelope = encodeClipboardSyncPayload(originFingerprint: selfFp, text: text);
    if (envelope == null) {
      return 0;
    }

    final onlineDevices = ref
        .read(nearbyDevicesProvider)
        .allDevices
        .values
        .where((d) => d.fingerprint.isNotEmpty && d.fingerprint != selfFp && !isLocalSelfFingerprint(d.fingerprint) && (d.ip?.isNotEmpty ?? false))
        .toList();

    if (onlineDevices.isEmpty) {
      return 0;
    }

    _lastSyncedText = text;
    final bytes = utf8.encode(envelope);
    final crossFile = CrossFile(
      name: '${_uuid.v4()}.txt',
      fileType: FileType.text,
      size: bytes.length,
      thumbnail: null,
      asset: null,
      path: null,
      bytes: bytes,
      lastModified: null,
      lastAccessed: null,
    );

    final sendNotifier = ref.notifier(sendProvider);
    for (final Device target in onlineDevices) {
      unawaited(
        sendNotifier
            .startSession(
              target: target,
              files: [crossFile],
              background: true,
              skipChatHistory: true,
            )
            .catchError((Object e) {
              _logger.fine('Silent clipboard push to ${target.alias} failed: $e');
            }),
      );
    }

    final preview = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    state = ClipboardSyncState(
      lastSyncedAt: DateTime.now(),
      lastDirection: 'sent',
      lastPeerAlias: onlineDevices.length == 1 ? onlineDevices.first.alias : '${onlineDevices.length} 台在线设备',
      lastPreview: preview.length > 36 ? '${preview.substring(0, 36)}…' : preview,
    );
    return onlineDevices.length;
  }

  /// Called by [ReceiveController] when a silent clipboard sync packet arrives from a LAN peer.
  /// Writes directly into the local OS clipboard with echo suppression so it never bounces back.
  Future<void> onRemoteClipboardReceived({
    required ClipboardSyncPayload payload,
    required String senderAlias,
  }) async {
    if (!_isEnabled()) {
      return;
    }
    if (payload.originFingerprint == _selfFingerprint()) {
      return;
    }
    if (payload.text == _lastSyncedText) {
      return;
    }

    _lastSyncedText = payload.text;
    // Suppress local WM_CLIPBOARDUPDATE echo triggered by our own Clipboard.setData call.
    _suppressLocalEventsUntil = DateTime.now().add(const Duration(seconds: 2));

    try {
      await Clipboard.setData(ClipboardData(text: payload.text));
      final preview = payload.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      state = ClipboardSyncState(
        lastSyncedAt: DateTime.now(),
        lastDirection: 'received',
        lastPeerAlias: senderAlias,
        lastPreview: preview.length > 36 ? '${preview.substring(0, 36)}…' : preview,
      );
      _logger.info('Synced clipboard from $senderAlias (${payload.text.length} chars)');
    } catch (e) {
      _logger.warning('Failed to write remote clipboard text locally: $e');
    }
  }
}
