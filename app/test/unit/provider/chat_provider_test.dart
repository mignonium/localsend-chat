import 'dart:io';

import 'package:localsend_app/config/telegram_themes.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/chat/chat_peer_info.dart';
import 'package:localsend_app/model/chat/local_self_device.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/provider/chat/chat_appearance_provider.dart';
import 'package:localsend_app/provider/chat/chat_peers_provider.dart';
import 'package:localsend_app/provider/chat/chat_provider.dart';
import 'package:localsend_app/provider/chat/chat_storage_repository.dart';
import 'package:localsend_app/provider/chat/clipboard_sync_provider.dart';
import 'package:localsend_app/provider/chat/offline_queue_provider.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/chat_share_helper.dart';
import 'package:localsend_app/util/link_preview_fetcher.dart';
import 'package:localsend_app/util/windows_system_proxy.dart';
import 'package:localsend_isolates/isolate.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:mockito/mockito.dart';
import 'package:path/path.dart' as p;
import 'package:refena_flutter/refena_flutter.dart';
import 'package:test/test.dart';

import '../../mocks.mocks.dart';

class _SyncState extends Fake implements SyncState {}

void main() {
  test('ChatMessage JSON round-trip preserves all required fields', () {
    final original = ChatMessage(
      id: 'msg-1',
      peerFingerprint: 'peer-abc',
      direction: ChatDirection.sent,
      type: ChatMessageType.link,
      content: const ['https://localsend.org'],
      fileName: null,
      fileSize: 21,
      timestamp: DateTime.utc(2026, 12, 11, 8, 0, 0),
      status: ChatMessageStatus.pendingOffline,
      isPinned: true,
      isFavorite: true,
      linkMeta: ChatLinkMeta(
        url: 'https://localsend.org',
        title: 'LocalSend',
        description: 'Share files locally',
        faviconUrl: 'https://localsend.org/favicon.ico',
        coverImageUrl: 'https://localsend.org/og.png',
        siteName: 'LocalSend',
        fetchedAt: DateTime.utc(2026, 12, 11, 8, 1, 0),
      ),
    );

    final decoded = ChatMessage.fromJson(original.toJson());
    expect(decoded, original);
    expect(original.toJson()['type'], 'link');
    expect(original.toJson()['status'], 'pending_offline');
  });

  test('Disk ChatStorageRepository persists grouped by peerFingerprint and cleans up deleted files', () async {
    final tempDir = await Directory.systemTemp.createTemp('localsend_chat_test_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final validFile = File(p.join(tempDir.path, 'valid.txt'));
    await validFile.writeAsString('hello');
    final missingPath = p.join(tempDir.path, 'deleted.pdf');

    final repo = ChatStorageRepository.atDirectory(Directory(p.join(tempDir.path, 'store')));
    final container = RefenaContainer(
      overrides: [
        chatStorageRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.disposeContainer);

    await container.redux(chatProvider).dispatchAsync(LoadChatHistoryAction());

    await container
        .redux(chatProvider)
        .dispatchAsync(
          AddChatMessagesAction([
            ChatMessage(
              id: 'm1',
              peerFingerprint: localSelfFingerprint,
              direction: ChatDirection.sent,
              type: ChatMessageType.file,
              content: [validFile.path],
              fileName: 'valid.txt',
              fileSize: 5,
              timestamp: DateTime.utc(2026, 12, 11, 8, 0, 0),
              status: ChatMessageStatus.success,
            ),
            ChatMessage(
              id: 'm2',
              peerFingerprint: localSelfFingerprint,
              direction: ChatDirection.sent,
              type: ChatMessageType.file,
              content: [missingPath],
              fileName: 'deleted.pdf',
              fileSize: 100,
              timestamp: DateTime.utc(2026, 12, 11, 8, 1, 0),
              status: ChatMessageStatus.success,
            ),
          ]),
        );

    // Reload into a fresh container to verify persistence.
    final reloaded = RefenaContainer(
      overrides: [
        chatStorageRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(reloaded.disposeContainer);

    await reloaded.redux(chatProvider).dispatchAsync(LoadChatHistoryAction());
    expect(reloaded.read(chatProvider).messagesFor(localSelfFingerprint).length, 2);

    // One-click invalid file cleanup should remove m2 and keep m1.
    final cleanup = await reloaded
        .redux(chatProvider)
        .dispatchAsyncTakeResult(CleanupInvalidFileMessagesAction(peerFingerprint: localSelfFingerprint));
    expect(cleanup.removedMessages, 1);
    expect(reloaded.read(chatProvider).messagesFor(localSelfFingerprint).map((e) => e.id), ['m1']);
  });

  test('Local self virtual device is hidden from visible contacts list while memo backend still works', () async {
    final container = RefenaContainer(
      overrides: [
        persistenceProvider.overrideWithValue(MockPersistenceService()),
        parentIsolateProvider.overrideWithReducer(
          notifier: (_) => IsolateController(initialState: ParentIsolateState.initial(_SyncState())),
          reducer: const {},
        ),
      ],
    );
    addTearDown(container.disposeContainer);

    final peers = container.read(chatPeersProvider);
    expect(peers.any((p) => p.device.fingerprint == localSelfFingerprint), isFalse);

    final msg = await container
        .notifier(offlineQueueProvider)
        .sendTextMessage(
          peerFingerprint: localSelfFingerprint,
          text: 'Check https://localsend.org later',
        );
    expect(msg.status, ChatMessageStatus.success);
    expect(msg.type, ChatMessageType.link);
    expect(container.read(chatProvider).messagesFor(localSelfFingerprint).length, 1);
    expect(container.read(chatPeersProvider).any((p) => p.device.fingerprint == localSelfFingerprint), isFalse);
  });

  test('Sending to an offline peer queues message as pending_offline', () async {
    final container = RefenaContainer(
      overrides: [
        persistenceProvider.overrideWithValue(MockPersistenceService()),
        parentIsolateProvider.overrideWithReducer(
          notifier: (_) => IsolateController(initialState: ParentIsolateState.initial(_SyncState())),
          reducer: const {},
        ),
      ],
    );
    addTearDown(container.disposeContainer);

    const offlinePeer = ChatPeerInfo(
      peerFingerprint: 'offline-peer-1',
      alias: 'MacBook Pro',
    );

    final queued = await container
        .notifier(offlineQueueProvider)
        .sendTextMessage(
          peerFingerprint: offlinePeer.peerFingerprint,
          text: 'See you when online',
          fallbackDevice: offlinePeer.toDevice(),
        );

    expect(queued.status, ChatMessageStatus.pendingOffline);
    expect(container.read(chatProvider).pendingOfflineFor('offline-peer-1').length, 1);
  });

  test('Batch of 4+ images merges into a single image_group draft', () {
    final files = [
      for (int i = 0; i < 4; i++)
        CrossFile(
          name: 'photo_$i.jpg',
          fileType: FileType.image,
          size: 1024,
          thumbnail: null,
          asset: null,
          path: '/tmp/photo_$i.jpg',
          bytes: null,
          lastModified: null,
          lastAccessed: null,
        ),
    ];

    final drafts = buildOutgoingChatDrafts(
      peerFingerprint: localSelfFingerprint,
      files: files,
      status: ChatMessageStatus.success,
    );

    expect(drafts.length, 1);
    expect(drafts.first.message.type, ChatMessageType.imageGroup);
    expect(drafts.first.message.content.length, 4);
    expect(drafts.first.message.fileSize, 4096);
  });

  test('parseOpenGraphHtml extracts og:title, og:image, og:description, and favicon', () {
    const html = '''
      <html><head>
        <title>Fallback Title</title>
        <meta property="og:title" content="LocalSend &amp; Friends" />
        <meta property="og:description" content="Open source cross-platform sharing" />
        <meta property="og:image" content="/assets/og.png" />
        <meta property="og:site_name" content="LocalSend" />
        <link rel="icon" href="/favicon.png" />
      </head><body></body></html>
    ''';

    final meta = parseOpenGraphHtml(
      html: html,
      baseUri: Uri.parse('https://localsend.org/download'),
    );

    expect(meta.failed, isFalse);
    expect(meta.title, 'LocalSend & Friends');
    expect(meta.description, 'Open source cross-platform sharing');
    expect(meta.coverImageUrl, 'https://localsend.org/assets/og.png');
    expect(meta.faviconUrl, 'https://localsend.org/favicon.png');
    expect(meta.siteName, 'LocalSend');
  });

  test('Unread counter increments for inactive peer and clears when opening chat', () async {
    final container = RefenaContainer(
      overrides: [
        chatStorageRepositoryProvider.overrideWithValue(ChatStorageRepository.inMemory()),
      ],
    );

    const peerFp = 'peer-phone-001';
    await container
        .redux(chatProvider)
        .dispatchAsync(
          AddChatMessageAction(
            ChatMessage(
              id: 'rx-1',
              peerFingerprint: peerFp,
              direction: ChatDirection.received,
              type: ChatMessageType.text,
              content: ['Hello from phone'],
              timestamp: DateTime.utc(2026, 6, 14, 12, 0),
              status: ChatMessageStatus.success,
            ),
          ),
        );

    expect(container.read(chatProvider).unreadCountFor(peerFp), 1);

    // Opening the peer clears unread and prevents new incoming messages from incrementing.
    container.redux(chatProvider).dispatch(SetActiveChatPeerAction(peerFp));
    expect(container.read(chatProvider).unreadCountFor(peerFp), 0);

    await container
        .redux(chatProvider)
        .dispatchAsync(
          AddChatMessageAction(
            ChatMessage(
              id: 'rx-2',
              peerFingerprint: peerFp,
              direction: ChatDirection.received,
              type: ChatMessageType.text,
              content: ['Second message while open'],
              timestamp: DateTime.utc(2026, 6, 14, 12, 1),
              status: ChatMessageStatus.success,
            ),
          ),
        );
    expect(container.read(chatProvider).unreadCountFor(peerFp), 0);
  });

  test('ChatAppearanceProvider persists Telegram theme selection and defaults to silent receive all', () async {
    final tempDir = await Directory.systemTemp.createTemp('localsend_appearance_test_');
    addTearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    final repo = ChatStorageRepository.atDirectory(tempDir);
    final container1 = RefenaContainer(
      overrides: [
        chatStorageRepositoryProvider.overrideWithValue(repo),
      ],
    );

    expect(telegramThemePresets.length, 9);
    expect(container1.read(chatAppearanceProvider).silentReceiveMode, ChatSilentReceiveMode.all);

    await container1.redux(chatAppearanceProvider).dispatchAsync(SelectTelegramThemeAction('arctic'));
    await container1.redux(chatAppearanceProvider).dispatchAsync(SetSilentReceiveModeAction(ChatSilentReceiveMode.favoritesOnly));

    final container2 = RefenaContainer(
      overrides: [
        chatStorageRepositoryProvider.overrideWithValue(repo),
      ],
    );
    await container2.redux(chatAppearanceProvider).dispatchAsync(LoadChatAppearanceAction());

    final restored = container2.read(chatAppearanceProvider);
    expect(restored.themeId, 'arctic');
    expect(restored.silentReceiveMode, ChatSilentReceiveMode.favoritesOnly);
    expect(restored.backgroundKeepAlive, isTrue);

    await container2.redux(chatAppearanceProvider).dispatchAsync(SetBackgroundKeepAliveAction(false));
    expect(container2.read(chatAppearanceProvider).backgroundKeepAlive, isFalse);

    final container3 = RefenaContainer(
      overrides: [
        chatStorageRepositoryProvider.overrideWithValue(repo),
      ],
    );
    await container3.redux(chatAppearanceProvider).dispatchAsync(LoadChatAppearanceAction());
    expect(container3.read(chatAppearanceProvider).backgroundKeepAlive, isFalse);
  });

  test('MergeChatPeerAction migrates history & pending messages and removes stale peer', () async {
    final container = RefenaContainer(
      overrides: [
        chatStorageRepositoryProvider.overrideWithValue(ChatStorageRepository.inMemory()),
      ],
    );

    const oldFp = 'phone-old-cert';
    const newFp = 'phone-new-cert';

    await container.redux(chatProvider).dispatchAsync(
      UpsertChatPeerAction(
        ChatPeerInfo(
          peerFingerprint: oldFp,
          alias: 'phone',
          version: '2.1',
          deviceModel: 'Xiaomi',
          deviceType: DeviceType.mobile,
          lastSeenAt: DateTime.utc(2026, 6, 14, 10, 0),
        ),
      ),
    );
    await container.redux(chatProvider).dispatchAsync(
      AddChatMessageAction(
        ChatMessage(
          id: 'pending-1',
          peerFingerprint: oldFp,
          direction: ChatDirection.sent,
          type: ChatMessageType.text,
          content: ['待发消息'],
          timestamp: DateTime.utc(2026, 6, 14, 10, 5),
          status: ChatMessageStatus.pendingOffline,
        ),
      ),
    );
    await container.redux(chatProvider).dispatchAsync(
      AddChatMessageAction(
        ChatMessage(
          id: 'new-1',
          peerFingerprint: newFp,
          direction: ChatDirection.received,
          type: ChatMessageType.text,
          content: ['新证书消息'],
          timestamp: DateTime.utc(2026, 6, 14, 10, 10),
          status: ChatMessageStatus.success,
        ),
      ),
    );

    await container.redux(chatProvider).dispatchAsync(
      MergeChatPeerAction(fromFingerprint: oldFp, toFingerprint: newFp),
    );

    final state = container.read(chatProvider);
    expect(state.peers.containsKey(oldFp), isFalse);
    expect(state.messagesFor(oldFp), isEmpty);
    final merged = state.messagesFor(newFp);
    expect(merged.map((m) => m.id).toList(), ['pending-1', 'new-1']);
    expect(merged.first.peerFingerprint, newFp);
    expect(merged.first.status, ChatMessageStatus.pendingOffline);
  });

  test('DeleteOfflinePeerAction removes stale peer and its messages without touching local_self', () async {
    final container = RefenaContainer(
      overrides: [
        chatStorageRepositoryProvider.overrideWithValue(ChatStorageRepository.inMemory()),
      ],
    );

    const staleFp = 'stale-device-fp';
    await container.redux(chatProvider).dispatchAsync(
      UpsertChatPeerAction(
        ChatPeerInfo(
          peerFingerprint: staleFp,
          alias: 'old phone',
          version: '2.1',
          deviceModel: 'Android',
          deviceType: DeviceType.mobile,
          lastSeenAt: DateTime.utc(2026, 6, 14, 10, 0),
        ),
      ),
    );
    await container.redux(chatProvider).dispatchAsync(
      AddChatMessageAction(
        ChatMessage(
          id: 'm1',
          peerFingerprint: staleFp,
          direction: ChatDirection.sent,
          type: ChatMessageType.text,
          content: ['stale'],
          timestamp: DateTime.utc(2026, 6, 14, 10, 1),
          status: ChatMessageStatus.pendingOffline,
        ),
      ),
    );

    await container.redux(chatProvider).dispatchAsync(DeleteOfflinePeerAction(staleFp));
    expect(container.read(chatProvider).peers.containsKey(staleFp), isFalse);
    expect(container.read(chatProvider).messagesFor(staleFp), isEmpty);
  });

  test('WindowsSystemProxy parses WinINET registry proxy and bypasses LAN IPs', () {
    const enabledRegOutput = '''
HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    127.0.0.1:7890
''';
    expect(WindowsSystemProxy.parseWindowsRegistryProxyOutput(enabledRegOutput), 'PROXY 127.0.0.1:7890');

    const disabledRegOutput = '''
    ProxyEnable    REG_DWORD    0x0
    ProxyServer    REG_SZ    127.0.0.1:7890
''';
    expect(WindowsSystemProxy.parseWindowsRegistryProxyOutput(disabledRegOutput), isNull);
    expect(
      WindowsSystemProxy.parseProxyServerString('http=127.0.0.1:7890;https=127.0.0.1:7891'),
      'PROXY 127.0.0.1:7891',
    );
    expect(WindowsSystemProxy.isLocalOrPrivateHost('10.219.220.120'), isTrue);
    expect(WindowsSystemProxy.isLocalOrPrivateHost('192.168.1.5'), isTrue);
    expect(WindowsSystemProxy.isLocalOrPrivateHost('localhost'), isTrue);
    expect(WindowsSystemProxy.isLocalOrPrivateHost('github.com'), isFalse);
  });

  test('Clipboard sync wire envelope encodes/decodes cleanly and ignores regular chat messages', () {
    expect(decodeClipboardSyncPayload('hello world'), isNull);
    expect(decodeClipboardSyncPayload('https://github.com/localsend/localsend'), isNull);

    final encoded = encodeClipboardSyncPayload(
      originFingerprint: 'pc-cert-123',
      text: '多行剪贴板内容\n第二行 https://example.com',
    );
    expect(encoded, isNotNull);

    final decoded = decodeClipboardSyncPayload(encoded);
    expect(decoded, isNotNull);
    expect(decoded!.originFingerprint, 'pc-cert-123');
    expect(decoded.text, '多行剪贴板内容\n第二行 https://example.com');

    // Empty or oversized (>12KB) text should not produce a sync envelope.
    expect(encodeClipboardSyncPayload(originFingerprint: 'pc', text: '   '), isNull);
    expect(encodeClipboardSyncPayload(originFingerprint: 'pc', text: 'a' * (maxClipboardSyncBytes + 100)), isNull);
  });

  test('resolveChatFileMimeType and resolveShareOriginRect handle universal file types and iPad popover', () {
    expect(resolveChatFileMimeType('重点基础题.ppt'), 'application/vnd.ms-powerpoint');
    expect(
      resolveChatFileMimeType('/tmp/deck.PPTX'),
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    );
    expect(resolveChatFileMimeType('简历.pdf'), 'application/pdf');
    expect(resolveChatFileMimeType('资料.rar'), 'application/vnd.rar');
    expect(resolveChatFileMimeType('photo.png'), 'image/png');
    expect(resolveChatFileMimeType('unknown.xyz'), 'application/octet-stream');

    final rect = resolveShareOriginRect(null, null);
    expect(rect.isEmpty, isFalse);
  });
}
