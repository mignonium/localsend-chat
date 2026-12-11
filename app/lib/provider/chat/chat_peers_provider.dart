import 'package:collection/collection.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/chat/local_self_device.dart';
import 'package:localsend_app/provider/chat/chat_provider.dart';
import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Unified device entry for device lists and chat screens.
class ChatPeerEntry {
  final Device device;
  final bool isSelf;
  final bool isOnline;
  final bool isFavorite;
  final String displayName;
  final ChatMessage? lastMessage;
  final int pendingOfflineCount;
  final int unreadCount;

  const ChatPeerEntry({
    required this.device,
    required this.isSelf,
    required this.isOnline,
    required this.isFavorite,
    required this.displayName,
    required this.lastMessage,
    required this.pendingOfflineCount,
    this.unreadCount = 0,
  });
}

/// Combines:
/// 1. Built-in pinned virtual device (`local_self`: "文件传输助手 / 我自己") at the very top
/// 2. Currently online LAN / signaling devices from [nearbyDevicesProvider]
/// 3. Offline historical peers from [chatProvider] that have history or pending offline messages
final chatPeersProvider = ViewProvider<List<ChatPeerEntry>>((ref) {
  final nearbyMap = ref.watch(nearbyDevicesProvider).allDevices;
  final chatState = ref.watch(chatProvider);
  final favorites = ref.watch(favoritesProvider);

  final entries = <ChatPeerEntry>[];
  final seen = <String>{};

  // 1. Pinned virtual self memo device at top.
  entries.add(
    ChatPeerEntry(
      device: localSelfDevice,
      isSelf: true,
      isOnline: true,
      isFavorite: false,
      displayName: localSelfAlias,
      lastMessage: chatState.lastMessageFor(localSelfFingerprint),
      pendingOfflineCount: 0,
    ),
  );
  seen.add(localSelfFingerprint);

  // 2. Online devices discovered via LAN / signaling (sorted by unread, then latest message).
  final onlineEntries = <ChatPeerEntry>[];
  for (final device in nearbyMap.values) {
    if (seen.contains(device.fingerprint)) {
      continue;
    }
    seen.add(device.fingerprint);
    final fav = favorites.firstWhereOrNull((f) => f.fingerprint == device.fingerprint);
    onlineEntries.add(
      ChatPeerEntry(
        device: device,
        isSelf: false,
        isOnline: true,
        isFavorite: fav != null,
        displayName: fav?.alias ?? device.alias,
        lastMessage: chatState.lastMessageFor(device.fingerprint),
        pendingOfflineCount: chatState.pendingOfflineFor(device.fingerprint).length,
        unreadCount: chatState.unreadCountFor(device.fingerprint),
      ),
    );
  }
  onlineEntries.sort((a, b) {
    if (a.unreadCount != b.unreadCount) {
      return b.unreadCount.compareTo(a.unreadCount);
    }
    final aTime = a.lastMessage?.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
    final bTime = b.lastMessage?.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
    return bTime.compareTo(aTime);
  });
  entries.addAll(onlineEntries);

  // 3. Offline historical peers with chat messages or pending queues, newest first.
  final offlinePeers = chatState.peers.values.where((peer) => !seen.contains(peer.peerFingerprint)).toList()
    ..sort((a, b) {
      final aTime = a.lastMessageAt ?? a.lastSeenAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime = b.lastMessageAt ?? b.lastSeenAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    });

  for (final peer in offlinePeers) {
    final messages = chatState.messagesFor(peer.peerFingerprint);
    if (messages.isEmpty) {
      continue;
    }
    seen.add(peer.peerFingerprint);
    final fav = favorites.firstWhereOrNull((f) => f.fingerprint == peer.peerFingerprint);
    entries.add(
      ChatPeerEntry(
        device: peer.toDevice().copyWith(ip: 'offline-${peer.peerFingerprint}'),
        isSelf: false,
        isOnline: false,
        isFavorite: fav != null,
        displayName: fav?.alias ?? peer.alias,
        lastMessage: messages.last,
        pendingOfflineCount: chatState.pendingOfflineFor(peer.peerFingerprint).length,
        unreadCount: chatState.unreadCountFor(peer.peerFingerprint),
      ),
    );
  }

  return entries;
});
