import 'package:collection/collection.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/chat/chat_peer_info.dart';
import 'package:localsend_app/model/chat/local_self_device.dart';
import 'package:localsend_app/provider/chat/chat_storage_repository.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Result summary returned by [CleanupInvalidFileMessagesAction].
class ChatFileCleanupResult {
  final int removedMessages;
  final int prunedPaths;

  const ChatFileCleanupResult({
    required this.removedMessages,
    required this.prunedPaths,
  });

  int get totalCleaned => removedMessages + prunedPaths;
}

/// Immutable state holding all chat conversations grouped by `peerFingerprint`.
class ChatState {
  static const _unset = Object();

  final Map<String, List<ChatMessage>> messagesByPeer;
  final Map<String, ChatPeerInfo> peers;
  final Map<String, int> unreadByPeer;
  final String? activePeerFingerprint;
  final bool initialized;

  const ChatState({
    required this.messagesByPeer,
    required this.peers,
    this.unreadByPeer = const {},
    this.activePeerFingerprint,
    required this.initialized,
  });

  factory ChatState.initial() {
    return ChatState(
      messagesByPeer: const {},
      peers: {
        localSelfFingerprint: buildLocalSelfPeerInfo(),
      },
      unreadByPeer: const {},
      activePeerFingerprint: null,
      initialized: false,
    );
  }

  int unreadCountFor(String peerFingerprint) {
    return unreadByPeer[peerFingerprint] ?? 0;
  }

  int get totalUnreadCount {
    int total = 0;
    for (final count in unreadByPeer.values) {
      total += count;
    }
    return total;
  }

  List<ChatMessage> messagesFor(String peerFingerprint) {
    return messagesByPeer[peerFingerprint] ?? const [];
  }

  ChatMessage? messageById(String peerFingerprint, String messageId) {
    return messagesFor(peerFingerprint).firstWhereOrNull((m) => m.id == messageId);
  }

  List<ChatMessage> pendingOfflineFor(String peerFingerprint) {
    return messagesFor(peerFingerprint).where((m) => m.status == ChatMessageStatus.pendingOffline).toList();
  }

  List<ChatMessage> pinnedMessagesFor(String peerFingerprint) {
    return messagesFor(peerFingerprint).where((m) => m.isPinned).toList();
  }

  List<ChatMessage> get favoriteMessages {
    final result = <ChatMessage>[];
    for (final list in messagesByPeer.values) {
      result.addAll(list.where((m) => m.isFavorite));
    }
    result.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return result;
  }

  ChatMessage? lastMessageFor(String peerFingerprint) {
    final list = messagesByPeer[peerFingerprint];
    if (list == null || list.isEmpty) {
      return null;
    }
    return list.last;
  }

  ChatState copyWith({
    Map<String, List<ChatMessage>>? messagesByPeer,
    Map<String, ChatPeerInfo>? peers,
    Map<String, int>? unreadByPeer,
    Object? activePeerFingerprint = _unset,
    bool? initialized,
  }) {
    return ChatState(
      messagesByPeer: messagesByPeer ?? this.messagesByPeer,
      peers: peers ?? this.peers,
      unreadByPeer: unreadByPeer ?? this.unreadByPeer,
      activePeerFingerprint: identical(activePeerFingerprint, _unset)
          ? this.activePeerFingerprint
          : activePeerFingerprint as String?,
      initialized: initialized ?? this.initialized,
    );
  }
}

/// Central Refena ReduxProvider for persistent chat history and peer metadata.
final chatProvider = ReduxProvider<ChatService, ChatState>((ref) {
  return ChatService(ref.read(chatStorageRepositoryProvider));
});

class ChatService extends ReduxNotifier<ChatState> {
  final ChatStorageRepository _repository;

  ChatService(this._repository);

  @override
  ChatState init() => ChatState.initial();
}

/// Loads all persisted peer conversations from [ChatStorageRepository].
class LoadChatHistoryAction extends AsyncReduxAction<ChatService, ChatState> {
  @override
  Future<ChatState> reduce() async {
    final snapshot = await notifier._repository.loadAll();

    // Merge with any messages recorded before load completed.
    final mergedMessages = <String, List<ChatMessage>>{};
    final allPeerKeys = <String>{
      ...snapshot.messagesByPeer.keys,
      ...state.messagesByPeer.keys,
    };

    for (final peerFp in allPeerKeys) {
      final byId = <String, ChatMessage>{};
      for (final msg in snapshot.messagesByPeer[peerFp] ?? const <ChatMessage>[]) {
        byId[msg.id] = msg;
      }
      for (final msg in state.messagesByPeer[peerFp] ?? const <ChatMessage>[]) {
        byId[msg.id] = msg;
      }
      final list = byId.values.toList()..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      mergedMessages[peerFp] = List<ChatMessage>.unmodifiable(list);
    }

    final mergedPeers = <String, ChatPeerInfo>{
      ...snapshot.peers,
      ...state.peers,
    };

    final selfMessages = mergedMessages[localSelfFingerprint];
    mergedPeers[localSelfFingerprint] = buildLocalSelfPeerInfo(
      lastMessageAt: selfMessages != null && selfMessages.isNotEmpty ? selfMessages.last.timestamp : mergedPeers[localSelfFingerprint]?.lastMessageAt,
    );

    return state.copyWith(
      messagesByPeer: Map<String, List<ChatMessage>>.unmodifiable(mergedMessages),
      peers: Map<String, ChatPeerInfo>.unmodifiable(mergedPeers),
      initialized: true,
    );
  }
}

/// Marks a peer conversation as currently active (clearing its unread badge),
/// or passes `null` when leaving chat view.
class SetActiveChatPeerAction extends ReduxAction<ChatService, ChatState> {
  final String? peerFingerprint;

  SetActiveChatPeerAction(this.peerFingerprint);

  @override
  ChatState reduce() {
    if (peerFingerprint == null) {
      return state.copyWith(activePeerFingerprint: null);
    }
    final nextUnread = <String, int>{...state.unreadByPeer}..remove(peerFingerprint);
    return state.copyWith(
      activePeerFingerprint: peerFingerprint,
      unreadByPeer: Map<String, int>.unmodifiable(nextUnread),
    );
  }
}

/// Explicitly clears the unread count badge for a single peer.
class ClearPeerUnreadAction extends ReduxAction<ChatService, ChatState> {
  final String peerFingerprint;

  ClearPeerUnreadAction(this.peerFingerprint);

  @override
  ChatState reduce() {
    if (!state.unreadByPeer.containsKey(peerFingerprint)) {
      return state;
    }
    final nextUnread = <String, int>{...state.unreadByPeer}..remove(peerFingerprint);
    return state.copyWith(unreadByPeer: Map<String, int>.unmodifiable(nextUnread));
  }
}

/// Inserts or updates a historical peer's metadata.
class UpsertChatPeerAction extends AsyncReduxAction<ChatService, ChatState> {
  final ChatPeerInfo peer;

  UpsertChatPeerAction(this.peer);

  @override
  Future<ChatState> reduce() async {
    if (peer.peerFingerprint.isEmpty) {
      return state;
    }

    final existing = state.peers[peer.peerFingerprint];
    final merged = existing == null
        ? peer
        : existing.copyWith(
            alias: peer.alias.isNotEmpty ? peer.alias : existing.alias,
            deviceModel: peer.deviceModel ?? existing.deviceModel,
            deviceType: peer.deviceType,
            lastIp: peer.lastIp ?? existing.lastIp,
            lastPort: peer.lastPort > 0 ? peer.lastPort : existing.lastPort,
            lastHttps: peer.lastHttps,
            version: peer.version.isNotEmpty ? peer.version : existing.version,
            lastSeenAt: peer.lastSeenAt ?? existing.lastSeenAt,
            lastMessageAt: peer.lastMessageAt ?? existing.lastMessageAt,
          );

    if (existing == merged) {
      return state;
    }

    final updatedPeers = Map<String, ChatPeerInfo>.unmodifiable({
      ...state.peers,
      peer.peerFingerprint: merged,
    });
    await notifier._repository.savePeers(updatedPeers);
    return state.copyWith(peers: updatedPeers);
  }
}

/// Appends a single [ChatMessage] to its `peerFingerprint` group and persists it.
class AddChatMessageAction extends AsyncReduxAction<ChatService, ChatState> {
  final ChatMessage message;
  final ChatPeerInfo? peerInfo;

  AddChatMessageAction(this.message, {this.peerInfo});

  @override
  Future<ChatState> reduce() async {
    return _insertMessages(
      state: state,
      repository: notifier._repository,
      messages: [message],
      peerInfo: peerInfo,
    );
  }
}

/// Appends multiple [ChatMessage]s and persists each affected peer group.
class AddChatMessagesAction extends AsyncReduxAction<ChatService, ChatState> {
  final List<ChatMessage> messages;
  final ChatPeerInfo? peerInfo;

  AddChatMessagesAction(this.messages, {this.peerInfo});

  @override
  Future<ChatState> reduce() async {
    if (messages.isEmpty) {
      return state;
    }
    return _insertMessages(
      state: state,
      repository: notifier._repository,
      messages: messages,
      peerInfo: peerInfo,
    );
  }
}

Future<ChatState> _insertMessages({
  required ChatState state,
  required ChatStorageRepository repository,
  required List<ChatMessage> messages,
  ChatPeerInfo? peerInfo,
}) async {
  final nextByPeer = <String, List<ChatMessage>>{...state.messagesByPeer};
  final nextPeers = <String, ChatPeerInfo>{...state.peers};
  final nextUnread = <String, int>{...state.unreadByPeer};
  final dirtyPeers = <String>{};
  bool peersDirty = false;

  if (peerInfo != null && peerInfo.peerFingerprint.isNotEmpty) {
    final existing = nextPeers[peerInfo.peerFingerprint];
    nextPeers[peerInfo.peerFingerprint] = existing == null
        ? peerInfo
        : existing.copyWith(
            alias: peerInfo.alias.isNotEmpty ? peerInfo.alias : existing.alias,
            deviceModel: peerInfo.deviceModel ?? existing.deviceModel,
            deviceType: peerInfo.deviceType,
            lastIp: peerInfo.lastIp ?? existing.lastIp,
            lastPort: peerInfo.lastPort > 0 ? peerInfo.lastPort : existing.lastPort,
            lastHttps: peerInfo.lastHttps,
            lastSeenAt: peerInfo.lastSeenAt ?? existing.lastSeenAt,
            lastMessageAt: peerInfo.lastMessageAt ?? existing.lastMessageAt,
          );
    peersDirty = true;
  }

  for (final msg in messages) {
    if (msg.peerFingerprint.isEmpty) {
      continue;
    }
    final current = List<ChatMessage>.from(nextByPeer[msg.peerFingerprint] ?? const []);
    final existingIndex = current.indexWhere((m) => m.id == msg.id);
    if (existingIndex != -1) {
      current[existingIndex] = msg;
    } else {
      current.add(msg);
      if (msg.isReceived &&
          !isLocalSelfFingerprint(msg.peerFingerprint) &&
          msg.peerFingerprint != state.activePeerFingerprint) {
        nextUnread[msg.peerFingerprint] = (nextUnread[msg.peerFingerprint] ?? 0) + 1;
      }
    }
    current.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    nextByPeer[msg.peerFingerprint] = List<ChatMessage>.unmodifiable(current);
    dirtyPeers.add(msg.peerFingerprint);

    final existingPeer = nextPeers[msg.peerFingerprint];
    if (existingPeer != null) {
      if (existingPeer.lastMessageAt == null || msg.timestamp.isAfter(existingPeer.lastMessageAt!)) {
        nextPeers[msg.peerFingerprint] = existingPeer.copyWith(lastMessageAt: msg.timestamp);
        peersDirty = true;
      }
    } else if (isLocalSelfFingerprint(msg.peerFingerprint)) {
      nextPeers[localSelfFingerprint] = buildLocalSelfPeerInfo(lastMessageAt: msg.timestamp);
      peersDirty = true;
    } else {
      nextPeers[msg.peerFingerprint] = ChatPeerInfo(
        peerFingerprint: msg.peerFingerprint,
        alias: msg.peerFingerprint == anonymousWebFingerprint ? 'Web Browser' : msg.peerFingerprint.substring(0, msg.peerFingerprint.length > 8 ? 8 : msg.peerFingerprint.length),
        lastSeenAt: msg.timestamp,
        lastMessageAt: msg.timestamp,
      );
      peersDirty = true;
    }
  }

  for (final peerFp in dirtyPeers) {
    await repository.savePeerMessages(peerFp, nextByPeer[peerFp]!);
  }
  if (peersDirty) {
    await repository.savePeers(nextPeers);
  }

  return state.copyWith(
    messagesByPeer: Map<String, List<ChatMessage>>.unmodifiable(nextByPeer),
    peers: Map<String, ChatPeerInfo>.unmodifiable(nextPeers),
    unreadByPeer: Map<String, int>.unmodifiable(nextUnread),
  );
}

/// Updates the delivery status of a specific message.
class UpdateChatMessageStatusAction extends AsyncReduxAction<ChatService, ChatState> {
  final String peerFingerprint;
  final String messageId;
  final ChatMessageStatus status;

  UpdateChatMessageStatusAction({
    required this.peerFingerprint,
    required this.messageId,
    required this.status,
  });

  @override
  Future<ChatState> reduce() async {
    return _updateSingleMessage(
      state: state,
      repository: notifier._repository,
      peerFingerprint: peerFingerprint,
      messageId: messageId,
      transform: (msg) => msg.status == status ? msg : msg.copyWith(status: status),
    );
  }
}

/// Caches OpenGraph / webpage preview metadata on a link message.
class UpdateChatMessageLinkMetaAction extends AsyncReduxAction<ChatService, ChatState> {
  final String peerFingerprint;
  final String messageId;
  final ChatLinkMeta linkMeta;

  UpdateChatMessageLinkMetaAction({
    required this.peerFingerprint,
    required this.messageId,
    required this.linkMeta,
  });

  @override
  Future<ChatState> reduce() async {
    return _updateSingleMessage(
      state: state,
      repository: notifier._repository,
      peerFingerprint: peerFingerprint,
      messageId: messageId,
      transform: (msg) => msg.copyWith(linkMeta: linkMeta),
    );
  }
}

/// Toggles `isPinned` on a message.
class TogglePinChatMessageAction extends AsyncReduxAction<ChatService, ChatState> {
  final String peerFingerprint;
  final String messageId;

  TogglePinChatMessageAction({
    required this.peerFingerprint,
    required this.messageId,
  });

  @override
  Future<ChatState> reduce() async {
    return _updateSingleMessage(
      state: state,
      repository: notifier._repository,
      peerFingerprint: peerFingerprint,
      messageId: messageId,
      transform: (msg) => msg.copyWith(isPinned: !msg.isPinned),
    );
  }
}

/// Toggles `isFavorite` on a message.
class ToggleFavoriteChatMessageAction extends AsyncReduxAction<ChatService, ChatState> {
  final String peerFingerprint;
  final String messageId;

  ToggleFavoriteChatMessageAction({
    required this.peerFingerprint,
    required this.messageId,
  });

  @override
  Future<ChatState> reduce() async {
    return _updateSingleMessage(
      state: state,
      repository: notifier._repository,
      peerFingerprint: peerFingerprint,
      messageId: messageId,
      transform: (msg) => msg.copyWith(isFavorite: !msg.isFavorite),
    );
  }
}

/// Removes a single message from a peer's history.
class RemoveChatMessageAction extends AsyncReduxAction<ChatService, ChatState> {
  final String peerFingerprint;
  final String messageId;

  RemoveChatMessageAction({
    required this.peerFingerprint,
    required this.messageId,
  });

  @override
  Future<ChatState> reduce() async {
    final current = state.messagesByPeer[peerFingerprint];
    if (current == null) {
      return state;
    }
    final updated = current.where((m) => m.id != messageId).toList();
    if (updated.length == current.length) {
      return state;
    }
    final nextByPeer = <String, List<ChatMessage>>{
      ...state.messagesByPeer,
      peerFingerprint: List<ChatMessage>.unmodifiable(updated),
    };
    await notifier._repository.savePeerMessages(peerFingerprint, nextByPeer[peerFingerprint]!);
    return state.copyWith(messagesByPeer: Map<String, List<ChatMessage>>.unmodifiable(nextByPeer));
  }
}

/// Clears all messages for a single peer conversation.
class ClearPeerChatHistoryAction extends AsyncReduxAction<ChatService, ChatState> {
  final String peerFingerprint;

  ClearPeerChatHistoryAction(this.peerFingerprint);

  @override
  Future<ChatState> reduce() async {
    final nextByPeer = <String, List<ChatMessage>>{...state.messagesByPeer}..remove(peerFingerprint);
    final nextUnread = <String, int>{...state.unreadByPeer}..remove(peerFingerprint);
    await notifier._repository.deletePeerMessages(peerFingerprint);
    return state.copyWith(
      messagesByPeer: Map<String, List<ChatMessage>>.unmodifiable(nextByPeer),
      unreadByPeer: Map<String, int>.unmodifiable(nextUnread),
    );
  }
}

/// Completely removes an offline historical peer and its chat history (e.g. stale entry after app reinstall).
class DeleteOfflinePeerAction extends AsyncReduxAction<ChatService, ChatState> {
  final String peerFingerprint;

  DeleteOfflinePeerAction(this.peerFingerprint);

  @override
  Future<ChatState> reduce() async {
    if (isLocalSelfFingerprint(peerFingerprint)) {
      return state;
    }
    final nextByPeer = <String, List<ChatMessage>>{...state.messagesByPeer}..remove(peerFingerprint);
    final nextPeers = <String, ChatPeerInfo>{...state.peers}..remove(peerFingerprint);
    final nextUnread = <String, int>{...state.unreadByPeer}..remove(peerFingerprint);
    await notifier._repository.deletePeerMessages(peerFingerprint);
    await notifier._repository.savePeers(nextPeers);
    return state.copyWith(
      messagesByPeer: Map<String, List<ChatMessage>>.unmodifiable(nextByPeer),
      peers: Map<String, ChatPeerInfo>.unmodifiable(nextPeers),
      unreadByPeer: Map<String, int>.unmodifiable(nextUnread),
    );
  }
}

/// Merges all messages (including `pending_offline` items) from [fromFingerprint] into
/// [toFingerprint] and removes the stale [fromFingerprint] entry.
/// Ideal when a peer device reinstalled LocalSend and obtained a new TLS certificate fingerprint.
class MergeChatPeerAction extends AsyncReduxAction<ChatService, ChatState> {
  final String fromFingerprint;
  final String toFingerprint;

  MergeChatPeerAction({
    required this.fromFingerprint,
    required this.toFingerprint,
  });

  @override
  Future<ChatState> reduce() async {
    if (fromFingerprint.isEmpty ||
        toFingerprint.isEmpty ||
        fromFingerprint == toFingerprint ||
        isLocalSelfFingerprint(fromFingerprint) ||
        isLocalSelfFingerprint(toFingerprint)) {
      return state;
    }

    final oldMessages = state.messagesByPeer[fromFingerprint] ?? const <ChatMessage>[];
    final targetMessages = state.messagesByPeer[toFingerprint] ?? const <ChatMessage>[];

    final byId = <String, ChatMessage>{};
    for (final m in targetMessages) {
      byId[m.id] = m;
    }
    for (final m in oldMessages) {
      byId[m.id] = m.copyWith(peerFingerprint: toFingerprint);
    }
    final mergedList = byId.values.toList()..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final immutableMerged = List<ChatMessage>.unmodifiable(mergedList);

    final nextByPeer = <String, List<ChatMessage>>{...state.messagesByPeer}
      ..remove(fromFingerprint)
      ..[toFingerprint] = immutableMerged;

    final nextPeers = <String, ChatPeerInfo>{...state.peers}..remove(fromFingerprint);
    final existingTarget = nextPeers[toFingerprint];
    if (existingTarget != null && immutableMerged.isNotEmpty) {
      nextPeers[toFingerprint] = existingTarget.copyWith(lastMessageAt: immutableMerged.last.timestamp);
    }

    final nextUnread = <String, int>{...state.unreadByPeer}..remove(fromFingerprint);

    await notifier._repository.savePeerMessages(toFingerprint, immutableMerged);
    await notifier._repository.deletePeerMessages(fromFingerprint);
    await notifier._repository.savePeers(nextPeers);

    return state.copyWith(
      messagesByPeer: Map<String, List<ChatMessage>>.unmodifiable(nextByPeer),
      peers: Map<String, ChatPeerInfo>.unmodifiable(nextPeers),
      unreadByPeer: Map<String, int>.unmodifiable(nextUnread),
    );
  }
}

/// One-click cleanup of chat records whose referenced local files no longer exist on disk.
///
/// If [peerFingerprint] is provided, only that conversation is cleaned; otherwise every conversation is scanned.
/// For [ChatMessageType.imageGroup], missing paths are pruned while keeping still-valid images; if all paths are
/// missing, the entire record is removed.
class CleanupInvalidFileMessagesAction extends AsyncReduxActionWithResult<ChatService, ChatState, ChatFileCleanupResult> {
  final String? peerFingerprint;

  CleanupInvalidFileMessagesAction({this.peerFingerprint});

  @override
  Future<(ChatState, ChatFileCleanupResult)> reduce() async {
    invalidateLocalPathExistsCache();
    final targetPeers = peerFingerprint != null ? [peerFingerprint!] : state.messagesByPeer.keys.toList();
    final nextByPeer = <String, List<ChatMessage>>{...state.messagesByPeer};
    int removedMessages = 0;
    int prunedPaths = 0;

    for (final fp in targetPeers) {
      final list = nextByPeer[fp];
      if (list == null || list.isEmpty) {
        continue;
      }

      bool changed = false;
      final kept = <ChatMessage>[];

      for (final msg in list) {
        if (!msg.isFileBased) {
          kept.add(msg);
          continue;
        }

        final existingPaths = findExistingFilePaths(msg);
        if (existingPaths.isEmpty) {
          removedMessages++;
          changed = true;
          continue;
        }

        if (existingPaths.length < msg.content.length) {
          prunedPaths += msg.content.length - existingPaths.length;
          changed = true;
          final nextType = existingPaths.length == 1 && msg.type == ChatMessageType.imageGroup ? ChatMessageType.image : msg.type;
          kept.add(
            msg.copyWith(
              type: nextType,
              content: List<String>.unmodifiable(existingPaths),
              fileName: nextType == ChatMessageType.imageGroup ? '${existingPaths.length} 张图片' : msg.fileName,
            ),
          );
        } else {
          kept.add(msg);
        }
      }

      if (changed) {
        final immutableKept = List<ChatMessage>.unmodifiable(kept);
        nextByPeer[fp] = immutableKept;
        await notifier._repository.savePeerMessages(fp, immutableKept);
      }
    }

    final result = ChatFileCleanupResult(
      removedMessages: removedMessages,
      prunedPaths: prunedPaths,
    );

    if (result.totalCleaned == 0) {
      return (state, result);
    }

    return (
      state.copyWith(messagesByPeer: Map<String, List<ChatMessage>>.unmodifiable(nextByPeer)),
      result,
    );
  }
}

Future<ChatState> _updateSingleMessage({
  required ChatState state,
  required ChatStorageRepository repository,
  required String peerFingerprint,
  required String messageId,
  required ChatMessage Function(ChatMessage msg) transform,
}) async {
  final current = state.messagesByPeer[peerFingerprint];
  if (current == null) {
    return state;
  }
  final index = current.indexWhere((m) => m.id == messageId);
  if (index == -1) {
    return state;
  }
  final original = current[index];
  final updatedMsg = transform(original);
  if (updatedMsg == original) {
    return state;
  }
  final updatedList = List<ChatMessage>.from(current)..[index] = updatedMsg;
  final immutableList = List<ChatMessage>.unmodifiable(updatedList);
  final nextByPeer = Map<String, List<ChatMessage>>.unmodifiable({
    ...state.messagesByPeer,
    peerFingerprint: immutableList,
  });
  await repository.savePeerMessages(peerFingerprint, immutableList);
  return state.copyWith(messagesByPeer: nextByPeer);
}
