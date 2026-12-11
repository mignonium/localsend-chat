import 'dart:async';
import 'dart:convert';

import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/chat/chat_peer_info.dart';
import 'package:localsend_app/model/chat/local_self_device.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/provider/chat/chat_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:uuid/uuid.dart';

final _logger = Logger('OfflineQueue');
const _uuid = Uuid();

/// Manages unified chat sending (self-memo, online transfer, and offline queuing)
/// and silently flushes `pending_offline` queues when target peers come online.
///
/// State holds the set of `peerFingerprint`s currently being flushed.
final offlineQueueProvider = NotifierProvider<OfflineQueueNotifier, Set<String>>((ref) {
  return OfflineQueueNotifier();
});

class OfflineQueueNotifier extends Notifier<Set<String>> {
  final Set<String> _activeFlushes = {};
  final Set<String> _pendingReflush = {};
  Timer? _retryHeartbeatTimer;

  @override
  Set<String> init() => const {};

  @override
  void dispose() {
    _retryHeartbeatTimer?.cancel();
    _retryHeartbeatTimer = null;
    super.dispose();
  }

  /// Ensures a lightweight 12-second heartbeat runs while any `pending_offline` message exists,
  /// re-probing LAN devices and automatically flushing queues even if a peer wakes up on the same IP.
  /// Automatically stops when all pending queues are empty.
  void ensureRetryHeartbeat() {
    final hasAnyPending = _hasAnyPendingOfflineMessages();
    if (!hasAnyPending) {
      _retryHeartbeatTimer?.cancel();
      _retryHeartbeatTimer = null;
      return;
    }
    if (_retryHeartbeatTimer != null) {
      return;
    }
    _retryHeartbeatTimer = Timer.periodic(const Duration(seconds: 12), (_) {
      unawaited(_runHeartbeatTick());
    });
  }

  bool _hasAnyPendingOfflineMessages() {
    final byPeer = ref.read(chatProvider).messagesByPeer;
    for (final list in byPeer.values) {
      if (list.any((m) => m.status == ChatMessageStatus.pendingOffline)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _runHeartbeatTick() async {
    if (!_hasAnyPendingOfflineMessages()) {
      _retryHeartbeatTimer?.cancel();
      _retryHeartbeatTimer = null;
      return;
    }

    // Trigger lightweight LAN refresh so newly woken peers are discovered automatically.
    try {
      await ref.global.dispatchAsync(StartSmartScan());
    } catch (_) {}

    // Also try flushing any peer that is already known in nearbyDevicesProvider (e.g. woke up on same IP).
    final onlineMap = ref.read(nearbyDevicesProvider).allDevices;
    final chatState = ref.read(chatProvider);
    for (final entry in onlineMap.entries) {
      if (chatState.pendingOfflineFor(entry.key).isNotEmpty) {
        unawaited(onDeviceOnline(entry.value));
      }
    }
  }

  /// Sends a text or link message to [peerFingerprint].
  ///
  /// - If [peerFingerprint] is `local_self`: stores locally immediately as `success`.
  /// - If peer is currently discovered online: sends over LocalSend's native protocol.
  /// - If peer is offline: queues persistently with status `pending_offline`.
  Future<ChatMessage> sendTextMessage({
    required String peerFingerprint,
    required String text,
    Device? fallbackDevice,
  }) async {
    final trimmed = text.trim();
    final bytes = utf8.encode(trimmed);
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

    final created = await sendFiles(
      peerFingerprint: peerFingerprint,
      files: [crossFile],
      fallbackDevice: fallbackDevice,
      background: true,
    );
    return created.first;
  }

  /// Sends one or more [CrossFile] items (text, images, or files) to [peerFingerprint].
  ///
  /// Only stores local absolute paths (never copies files).
  Future<List<ChatMessage>> sendFiles({
    required String peerFingerprint,
    required List<CrossFile> files,
    Device? fallbackDevice,
    bool background = true,
  }) async {
    if (files.isEmpty) {
      return const [];
    }

    // 1. Built-in local self memo ("文件传输助手 / 我自己"): strictly offline self-save.
    if (isLocalSelfFingerprint(peerFingerprint)) {
      final drafts = buildOutgoingChatDrafts(
        peerFingerprint: localSelfFingerprint,
        files: files,
        status: ChatMessageStatus.success,
      );
      final messages = drafts.map((d) => d.message).toList();
      await ref
          .redux(chatProvider)
          .dispatchAsync(
            AddChatMessagesAction(
              messages,
              peerInfo: buildLocalSelfPeerInfo(lastMessageAt: messages.last.timestamp),
            ),
          );
      return messages;
    }

    // 2. Check whether target device is currently online in LocalSend's discovery provider.
    final onlineDevice = ref.read(nearbyDevicesProvider).allDevices[peerFingerprint];
    if (onlineDevice != null && (onlineDevice.ip?.isNotEmpty ?? false)) {
      final drafts = buildOutgoingChatDrafts(
        peerFingerprint: peerFingerprint,
        files: files,
        status: ChatMessageStatus.sending,
      );
      final messages = drafts.map((d) => d.message).toList();
      await ref
          .redux(chatProvider)
          .dispatchAsync(
            AddChatMessagesAction(
              messages,
              peerInfo: ChatPeerInfo.fromDevice(onlineDevice, lastMessageAt: messages.last.timestamp),
            ),
          );

      // Dispatch asynchronously via native SendNotifier without duplicating records.
      for (final draft in drafts) {
        final draftFiles = [for (final idx in draft.fileIndices) files[idx]];
        unawaited(
          ref
              .notifier(sendProvider)
              .startSession(
                target: onlineDevice,
                files: draftFiles,
                background: background,
                existingChatMessageId: draft.message.id,
                revertToPendingOnUnreachable: true,
              ),
        );
      }
      return messages;
    }

    // 3. Target is offline: persist as `pending_offline` for automatic flush when online.
    final drafts = buildOutgoingChatDrafts(
      peerFingerprint: peerFingerprint,
      files: files,
      status: ChatMessageStatus.pendingOffline,
    );
    final messages = drafts.map((d) => d.message).toList();
    final peerInfo = fallbackDevice != null
        ? ChatPeerInfo.fromDevice(fallbackDevice, lastMessageAt: messages.last.timestamp)
        : ref.read(chatProvider).peers[peerFingerprint];

    await ref
        .redux(chatProvider)
        .dispatchAsync(
          AddChatMessagesAction(
            messages,
            peerInfo: peerInfo,
          ),
        );
    _logger.info('Queued ${messages.length} offline message(s) for peer $peerFingerprint');
    ensureRetryHeartbeat();
    return messages;
  }

  /// Retries a single failed or pending message manually.
  Future<void> retryMessage(ChatMessage message) async {
    if (isLocalSelfFingerprint(message.peerFingerprint)) {
      return;
    }

    final onlineDevice = ref.read(nearbyDevicesProvider).allDevices[message.peerFingerprint];
    if (onlineDevice == null || (onlineDevice.ip?.isEmpty ?? true)) {
      await ref
          .redux(chatProvider)
          .dispatchAsync(
            UpdateChatMessageStatusAction(
              peerFingerprint: message.peerFingerprint,
              messageId: message.id,
              status: ChatMessageStatus.pendingOffline,
            ),
          );
      return;
    }

    final rebuiltFiles = await rebuildCrossFilesForMessage(message);
    if (rebuiltFiles == null || rebuiltFiles.isEmpty) {
      await ref
          .redux(chatProvider)
          .dispatchAsync(
            UpdateChatMessageStatusAction(
              peerFingerprint: message.peerFingerprint,
              messageId: message.id,
              status: ChatMessageStatus.failed,
            ),
          );
      return;
    }

    await ref
        .redux(chatProvider)
        .dispatchAsync(
          UpdateChatMessageStatusAction(
            peerFingerprint: message.peerFingerprint,
            messageId: message.id,
            status: ChatMessageStatus.sending,
          ),
        );

    await ref
        .notifier(sendProvider)
        .startSession(
          target: onlineDevice,
          files: rebuiltFiles,
          background: true,
          existingChatMessageId: message.id,
          revertToPendingOnUnreachable: true,
          silentOfflineFlush: true,
        );
  }

  /// Called whenever LocalSend's LAN discovery registers/updates an online [device].
  ///
  /// Automatically and sequentially flushes all `pending_offline` messages for
  /// `device.fingerprint` in chronological order, silently in the background.
  Future<void> onDeviceOnline(Device device) async {
    final peerFp = device.fingerprint;
    if (peerFp.isEmpty || isLocalSelfFingerprint(peerFp) || (device.ip?.isEmpty ?? true)) {
      return;
    }

    final pending = ref.read(chatProvider).pendingOfflineFor(peerFp);
    if (pending.isEmpty) {
      return;
    }

    if (_activeFlushes.contains(peerFp)) {
      // A flush is already running for this peer; schedule one re-check after it finishes.
      _pendingReflush.add(peerFp);
      return;
    }

    _activeFlushes.add(peerFp);
    state = Set<String>.unmodifiable(_activeFlushes);

    try {
      _logger.info('Peer ${device.alias} ($peerFp) came online. Flushing ${pending.length} pending offline message(s)...');

      // Sequential FIFO flush ordered by timestamp.
      final ordered = List<ChatMessage>.from(pending)..sort((a, b) => a.timestamp.compareTo(b.timestamp));

      for (final msg in ordered) {
        // Re-verify message is still pending before sending.
        final latest = ref.read(chatProvider).messageById(peerFp, msg.id);
        if (latest == null || latest.status != ChatMessageStatus.pendingOffline) {
          continue;
        }

        // Refresh device handle in case its IP/channel updated mid-flush.
        final currentDevice = ref.read(nearbyDevicesProvider).allDevices[peerFp] ?? device;
        if (currentDevice.ip?.isEmpty ?? true) {
          break;
        }

        final rebuiltFiles = await rebuildCrossFilesForMessage(latest);
        if (rebuiltFiles == null || rebuiltFiles.isEmpty) {
          _logger.warning('Skipping offline message ${latest.id}: local file no longer exists');
          await ref
              .redux(chatProvider)
              .dispatchAsync(
                UpdateChatMessageStatusAction(
                  peerFingerprint: peerFp,
                  messageId: latest.id,
                  status: ChatMessageStatus.failed,
                ),
              );
          continue;
        }

        await ref
            .redux(chatProvider)
            .dispatchAsync(
              UpdateChatMessageStatusAction(
                peerFingerprint: peerFp,
                messageId: latest.id,
                status: ChatMessageStatus.sending,
              ),
            );

        try {
          await ref
              .notifier(sendProvider)
              .startSession(
                target: currentDevice,
                files: rebuiltFiles,
                background: true,
                existingChatMessageId: latest.id,
                revertToPendingOnUnreachable: true,
                silentOfflineFlush: true,
              );
        } catch (e, st) {
          _logger.warning('Silent offline flush failed for message ${latest.id}', e, st);
          await ref
              .redux(chatProvider)
              .dispatchAsync(
                UpdateChatMessageStatusAction(
                  peerFingerprint: peerFp,
                  messageId: latest.id,
                  status: ChatMessageStatus.failed,
                ),
              );
        }

        // If the peer became unreachable mid-queue, stop flushing remaining items until next discovery.
        final afterStatus = ref.read(chatProvider).messageById(peerFp, latest.id)?.status;
        if (afterStatus == ChatMessageStatus.pendingOffline) {
          _logger.info('Peer $peerFp became unreachable during flush; pausing remaining offline queue.');
          break;
        }
      }
    } finally {
      _activeFlushes.remove(peerFp);
      state = Set<String>.unmodifiable(_activeFlushes);

      if (_pendingReflush.remove(peerFp)) {
        final refreshedDevice = ref.read(nearbyDevicesProvider).allDevices[peerFp];
        if (refreshedDevice != null && ref.read(chatProvider).pendingOfflineFor(peerFp).isNotEmpty) {
          unawaited(onDeviceOnline(refreshedDevice));
        }
      }
      ensureRetryHeartbeat();
    }
  }
}
