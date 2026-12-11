import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/chat/local_self_device.dart';
import 'package:localsend_app/pages/chat_page.dart';
import 'package:localsend_app/provider/chat/chat_provider.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/util/chat_search_helper.dart';
import 'package:localsend_app/widget/chat/desktop_frameless_shell.dart';
import 'package:localsend_isolates/isolate.dart';
import 'package:path/path.dart' as p;
import 'package:refena_flutter/refena_flutter.dart';

import '../mocks.mocks.dart';

class _SyncState extends Fake implements SyncState {}

void main() {
  group('chat_search_helper unit tests', () {
    test('filterChatMessages filters accurately by category tab and keyword', () {
      final now = DateTime.utc(2026, 12, 11, 10, 0, 0);
      final messages = [
        ChatMessage(
          id: 't1',
          peerFingerprint: localSelfFingerprint,
          direction: ChatDirection.sent,
          type: ChatMessageType.text,
          content: const ['Meeting notes for LocalSend redesign'],
          timestamp: now,
          status: ChatMessageStatus.success,
          isFavorite: true,
        ),
        ChatMessage(
          id: 'i1',
          peerFingerprint: localSelfFingerprint,
          direction: ChatDirection.received,
          type: ChatMessageType.image,
          content: const ['/tmp/screenshot_ui.png'],
          fileName: 'screenshot_ui.png',
          timestamp: now.add(const Duration(minutes: 1)),
          status: ChatMessageStatus.success,
        ),
        ChatMessage(
          id: 'ig1',
          peerFingerprint: localSelfFingerprint,
          direction: ChatDirection.sent,
          type: ChatMessageType.imageGroup,
          content: const ['/tmp/a.jpg', '/tmp/b.jpg', '/tmp/c.jpg', '/tmp/d.jpg'],
          fileName: '4 张图片',
          timestamp: now.add(const Duration(minutes: 2)),
          status: ChatMessageStatus.success,
        ),
        ChatMessage(
          id: 'f1',
          peerFingerprint: localSelfFingerprint,
          direction: ChatDirection.sent,
          type: ChatMessageType.file,
          content: const ['/tmp/report_2026.pdf'],
          fileName: 'report_2026.pdf',
          fileSize: 2048,
          timestamp: now.add(const Duration(minutes: 3)),
          status: ChatMessageStatus.success,
          isFavorite: true,
        ),
        ChatMessage(
          id: 'l1',
          peerFingerprint: localSelfFingerprint,
          direction: ChatDirection.sent,
          type: ChatMessageType.link,
          content: const ['https://flutter.dev'],
          timestamp: now.add(const Duration(minutes: 4)),
          status: ChatMessageStatus.success,
          linkMeta: ChatLinkMeta(
            url: 'https://flutter.dev',
            title: 'Flutter Cross-Platform Framework',
            fetchedAt: now,
          ),
        ),
      ];

      expect(filterChatMessages(messages: messages, tab: ChatFilterTab.all, query: '').length, 5);
      expect(filterChatMessages(messages: messages, tab: ChatFilterTab.images, query: '').map((e) => e.id), ['i1', 'ig1']);
      expect(filterChatMessages(messages: messages, tab: ChatFilterTab.files, query: '').map((e) => e.id), ['f1']);
      expect(filterChatMessages(messages: messages, tab: ChatFilterTab.links, query: '').map((e) => e.id), ['l1']);
      expect(filterChatMessages(messages: messages, tab: ChatFilterTab.favorites, query: '').map((e) => e.id), ['t1', 'f1']);

      // Keyword search matches link title, filename, and text body case-insensitively.
      expect(filterChatMessages(messages: messages, tab: ChatFilterTab.all, query: 'framework').map((e) => e.id), ['l1']);
      expect(filterChatMessages(messages: messages, tab: ChatFilterTab.all, query: 'REPORT').map((e) => e.id), ['f1']);
      expect(filterChatMessages(messages: messages, tab: ChatFilterTab.favorites, query: 'redesign').map((e) => e.id), ['t1']);
    });

    test('scanInvalidFileMessages detects fully missing files and partial image groups', () async {
      final tempDir = await Directory.systemTemp.createTemp('localsend_audit_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final existing = File(p.join(tempDir.path, 'alive.png'))..writeAsBytesSync([1, 2, 3]);
      final missing1 = p.join(tempDir.path, 'gone.pdf');
      final missing2 = p.join(tempDir.path, 'gone_img.png');
      final now = DateTime.utc(2026, 12, 11, 10, 0, 0);

      final report = scanInvalidFileMessages([
        ChatMessage(
          id: 'txt',
          peerFingerprint: localSelfFingerprint,
          direction: ChatDirection.sent,
          type: ChatMessageType.text,
          content: const ['hello'],
          timestamp: now,
          status: ChatMessageStatus.success,
        ),
        ChatMessage(
          id: 'dead-file',
          peerFingerprint: localSelfFingerprint,
          direction: ChatDirection.sent,
          type: ChatMessageType.file,
          content: [missing1],
          fileName: 'gone.pdf',
          timestamp: now,
          status: ChatMessageStatus.success,
        ),
        ChatMessage(
          id: 'partial-group',
          peerFingerprint: localSelfFingerprint,
          direction: ChatDirection.sent,
          type: ChatMessageType.imageGroup,
          content: [existing.path, missing2],
          fileName: '2 张图片',
          timestamp: now,
          status: ChatMessageStatus.success,
        ),
      ]);

      expect(report.hasInvalidFiles, isTrue);
      expect(report.invalidMessageCount, 1);
      expect(report.partialImageGroupCount, 1);
      expect(report.totalMissingPaths, 2);
      expect(report.affectedRecordCount, 2);
    });
  });

  group('ChatPage widget tests', () {
    RefenaContainer createTestContainer() {
      return RefenaContainer(
        overrides: [
          persistenceProvider.overrideWithValue(MockPersistenceService()),
          parentIsolateProvider.overrideWithReducer(
            notifier: (_) => IsolateController(initialState: ParentIsolateState.initial(_SyncState())),
            reducer: const {},
          ),
        ],
      );
    }

    testWidgets('segmented control, search bar, pinned banner, and invalid file audit dialog work end-to-end', (tester) async {
      final container = createTestContainer();
      addTearDown(container.disposeContainer);

      final now = DateTime.utc(2026, 12, 11, 11, 0, 0);
      await container
          .redux(chatProvider)
          .dispatchAsync(
            AddChatMessagesAction([
              ChatMessage(
                id: 'pinned-text',
                peerFingerprint: 'peer-1',
                direction: ChatDirection.sent,
                type: ChatMessageType.text,
                content: const ['Important Wi-Fi password memo'],
                timestamp: now,
                status: ChatMessageStatus.pendingOffline,
                isPinned: true,
                isFavorite: true,
              ),
              ChatMessage(
                id: 'missing-doc',
                peerFingerprint: 'peer-1',
                direction: ChatDirection.received,
                type: ChatMessageType.file,
                content: const ['/nonexistent/path/spec_v2.pdf'],
                fileName: 'spec_v2.pdf',
                fileSize: 4096,
                timestamp: now.add(const Duration(minutes: 1)),
                status: ChatMessageStatus.success,
              ),
            ]),
          );

      await tester.pumpWidget(
        RefenaScope.withContainer(
          container: container,
          child: const MaterialApp(
            home: ChatPage(peerFingerprint: 'peer-1'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify segmented control labels, pinned banner, and bottom clipboard button are rendered.
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('图片'), findsOneWidget);
      expect(find.text('文件'), findsOneWidget);
      expect(find.text('链接'), findsOneWidget);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('置顶消息'), findsOneWidget);
      expect(find.byTooltip('一键发送剪贴板内容'), findsOneWidget);

      // Switch to '文件' tab -> only file card remains visible (text bubble filtered out).
      await tester.tap(find.text('文件'));
      await tester.pumpAndSettle();
      expect(find.text('spec_v2.pdf'), findsOneWidget);

      // Switch to '收藏' tab -> pinned favorite text visible, file filtered out.
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(find.text('spec_v2.pdf'), findsNothing);

      // Open search bar and search for 'spec' after switching back to '全部'.
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索聊天记录'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'spec');
      await tester.pumpAndSettle();
      expect(find.text('spec_v2.pdf'), findsOneWidget);

      // Tap pinned banner -> resets filter so pinned message is visible.
      await tester.tap(find.text('置顶消息'));
      await tester.pumpAndSettle();
      expect(find.text('Important Wi-Fi password memo'), findsWidgets);

      // Open overflow menu -> tap "清理失效文件记录" -> verify audit dialog & one-click cleanup.
      await tester.tap(find.byTooltip('会话选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清理失效文件记录'));
      await tester.pumpAndSettle();

      expect(find.text('失效文件记录体检'), findsOneWidget);
      expect(find.text('一键清理 (1)'), findsOneWidget);

      await tester.tap(find.text('一键清理 (1)'));
      await tester.pumpAndSettle();

      expect(container.read(chatProvider).messagesFor('peer-1').map((e) => e.id), ['pinned-text']);
    });

    testWidgets('DesktopFramelessShell inside MaterialApp.builder handles caption hover without Overlay errors', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => DesktopFramelessShell(
            forceVisible: true,
            child: child!,
          ),
          home: const Scaffold(body: Center(child: Text('Body'))),
        ),
      );

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      // Hover over minimize, maximize, and close buttons in top-right corner for >1s.
      for (final x in [690.0, 734.0, 778.0]) {
        await gesture.moveTo(Offset(x, 16));
        await tester.pump(const Duration(milliseconds: 700));
      }
      expect(find.byType(ErrorWidget), findsNothing);
      expect(find.text('LocalSend'), findsOneWidget);
    });
  });
}
