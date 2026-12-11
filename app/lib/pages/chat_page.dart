import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/chat/local_self_device.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/provider/chat/chat_provider.dart';
import 'package:localsend_app/provider/chat/offline_queue_provider.dart';
import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart' as android_channel;
import 'package:localsend_app/util/native/cross_file_converters.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/util/ui/asset_picker_translated_text_delegate.dart';
import 'package:localsend_app/widget/chat/chat_message_bubble.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:wechat_assets_picker/wechat_assets_picker.dart';

/// macOS / iOS glassmorphism conversation page for transferring messages, images,
/// files, links, offline queued items, and local personal memos (`local_self`).
class ChatPage extends StatefulWidget {
  final String peerFingerprint;
  final Device? initialDevice;
  final List<CrossFile> initialFiles;

  const ChatPage({
    required this.peerFingerprint,
    this.initialDevice,
    this.initialFiles = const [],
    super.key,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with Refena {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final FocusNode _inputFocusNode;

  final Set<String> _seenMessageIds = {};
  bool _capturedInitialMessages = false;
  bool _isDraggingFiles = false;
  bool _hasInputText = false;
  late List<CrossFile> _pendingAttachments;

  @override
  void initState() {
    super.initState();
    _pendingAttachments = List<CrossFile>.from(widget.initialFiles);
    _inputController.addListener(_onInputChanged);
    _inputFocusNode = FocusNode(onKeyEvent: _handleDesktopKeyEvent);
  }

  @override
  void dispose() {
    _inputController.removeListener(_onInputChanged);
    _inputController.dispose();
    _scrollController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    final hasText = _inputController.text.trim().isNotEmpty;
    if (hasText != _hasInputText) {
      setState(() => _hasInputText = hasText);
    }
  }

  KeyEventResult _handleDesktopKeyEvent(FocusNode node, KeyEvent event) {
    if (!checkPlatformIsDesktop()) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.enter) {
      final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
      if (!isShiftPressed) {
        unawaited(_handleSend());
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Device _resolveTargetDevice(Map<String, Device> nearbyDevices, ChatState chatState) {
    if (isLocalSelfFingerprint(widget.peerFingerprint)) {
      return localSelfDevice;
    }
    final online = nearbyDevices[widget.peerFingerprint];
    if (online != null) {
      return online;
    }
    final storedPeer = chatState.peers[widget.peerFingerprint];
    if (storedPeer != null) {
      return storedPeer.toDevice();
    }
    return widget.initialDevice ?? localSelfDevice;
  }

  Future<void> _handleSend() async {
    final text = _inputController.text.trim();
    final attachments = List<CrossFile>.from(_pendingAttachments);
    if (text.isEmpty && attachments.isEmpty) {
      return;
    }

    _inputController.clear();
    if (attachments.isNotEmpty) {
      setState(() => _pendingAttachments = []);
      if (widget.initialFiles.isNotEmpty) {
        ref.redux(selectedSendingFilesProvider).dispatch(ClearSelectionAction());
      }
    }

    final nearbyDevices = ref.read(nearbyDevicesProvider).allDevices;
    final chatState = ref.read(chatProvider);
    final fallbackDevice = _resolveTargetDevice(nearbyDevices, chatState);

    if (text.isNotEmpty) {
      await ref
          .notifier(offlineQueueProvider)
          .sendTextMessage(
            peerFingerprint: widget.peerFingerprint,
            text: text,
            fallbackDevice: fallbackDevice,
          );
    }

    if (attachments.isNotEmpty) {
      await ref
          .notifier(offlineQueueProvider)
          .sendFiles(
            peerFingerprint: widget.peerFingerprint,
            files: attachments,
            fallbackDevice: fallbackDevice,
            background: true,
          );
    }

    unawaited(_scrollToBottom());
  }

  Future<void> _scrollToBottom() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutQuart,
    );
  }

  Future<void> _sendPickedFiles(List<CrossFile> files) async {
    if (files.isEmpty) return;
    final nearbyDevices = ref.read(nearbyDevicesProvider).allDevices;
    final chatState = ref.read(chatProvider);
    final fallbackDevice = _resolveTargetDevice(nearbyDevices, chatState);

    await ref
        .notifier(offlineQueueProvider)
        .sendFiles(
          peerFingerprint: widget.peerFingerprint,
          files: files,
          fallbackDevice: fallbackDevice,
          background: true,
        );
    unawaited(_scrollToBottom());
  }

  Future<void> _pickGeneralFiles() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final result = await android_channel.pickFilesAndroid();
        if (result == null || result.isEmpty) return;
        final converted = <CrossFile>[];
        for (final info in result) {
          converted.add(await CrossFileConverters.convertFileInfo(info));
        }
        await _sendPickedFiles(converted);
      } else {
        final result = await openFiles();
        if (result.isEmpty) return;
        final converted = <CrossFile>[];
        for (final xFile in result) {
          converted.add(await CrossFileConverters.convertXFile(xFile));
        }
        await _sendPickedFiles(converted);
      }
    } catch (e) {
      if (mounted) {
        _showToast('选择文件失败：$e');
      }
    }
  }

  Future<void> _pickImages() async {
    try {
      if (checkPlatform([TargetPlatform.android, TargetPlatform.iOS])) {
        if (checkPlatform([TargetPlatform.android])) {
          await PhotoManager.requestPermissionExtend(
            requestOption: const PermissionRequestOption(
              androidPermission: AndroidPermission(
                type: RequestType.image,
                mediaLocation: true,
              ),
            ),
          );
        }
        if (!mounted) return;
        final assets = await AssetPicker.pickAssets(
          context,
          pickerConfig: const AssetPickerConfig(
            maxAssets: 99,
            requestType: RequestType.image,
            textDelegate: TranslatedAssetPickerTextDelegate(),
          ),
        );
        if (assets == null || assets.isEmpty) return;
        final converted = <CrossFile>[];
        for (final asset in assets) {
          converted.add(await CrossFileConverters.convertAssetEntity(asset));
        }
        await _sendPickedFiles(converted);
      } else {
        const imageTypeGroup = XTypeGroup(
          label: '图片',
          extensions: ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic'],
        );
        final result = await openFiles(acceptedTypeGroups: const [imageTypeGroup]);
        if (result.isEmpty) return;
        final converted = <CrossFile>[];
        for (final xFile in result) {
          converted.add(await CrossFileConverters.convertXFile(xFile));
        }
        await _sendPickedFiles(converted);
      }
    } catch (e) {
      if (mounted) {
        _showToast('选择图片失败：$e');
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    final textData = await Clipboard.getData(Clipboard.kTextPlain);
    if (textData?.text != null && textData!.text!.trim().isNotEmpty) {
      final current = _inputController.text;
      final next = current.isEmpty ? textData.text! : '$current${textData.text!}';
      _inputController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _inputFocusNode.requestFocus();
      return;
    }

    final files = await Pasteboard.files();
    if (files.isNotEmpty) {
      final converted = <CrossFile>[];
      for (final filePath in files) {
        if (File(filePath).existsSync()) {
          converted.add(await CrossFileConverters.convertFile(File(filePath)));
        }
      }
      if (converted.isNotEmpty) {
        await _sendPickedFiles(converted);
        return;
      }
    }

    if (mounted) {
      _showToast('剪贴板暂无可粘贴的文本或文件');
    }
  }

  Future<void> _showAttachmentSheet() async {
    final chatTheme = ChatThemeData.of(context);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: ChatGlassContainer(
              borderRadius: BorderRadius.circular(22),
              boxShadow: chatTheme.floatingBarShadow,
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _AttachmentSheetTile(
                    icon: LucideIcons.image,
                    iconColor: const Color(0xFF32ADE6),
                    title: '图片（支持批量 4+ 宫格）',
                    subtitle: '仅存本地路径，不复制原图',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      unawaited(_pickImages());
                    },
                  ),
                  _AttachmentSheetTile(
                    icon: LucideIcons.paperclip,
                    iconColor: chatTheme.accentBlue,
                    title: '文件',
                    subtitle: '支持单选或多选本地文件',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      unawaited(_pickGeneralFiles());
                    },
                  ),
                  _AttachmentSheetTile(
                    icon: LucideIcons.clipboard,
                    iconColor: const Color(0xFFAF52DE),
                    title: '粘贴剪贴板',
                    subtitle: '快速填入文本、链接或文件',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      unawaited(_pasteFromClipboard());
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _cleanupInvalidFiles() async {
    final result = await ref
        .redux(chatProvider)
        .dispatchAsyncTakeResult(
          CleanupInvalidFileMessagesAction(peerFingerprint: widget.peerFingerprint),
        );
    if (!mounted) return;
    if (result.totalCleaned == 0) {
      _showToast('当前会话没有失效的文件记录');
    } else {
      _showToast('已清理 ${result.removedMessages} 条失效记录，剔除 ${result.prunedPaths} 个失效路径');
    }
  }

  Future<void> _confirmClearHistory() async {
    final chatTheme = ChatThemeData.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: chatTheme.cardBackground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('清空聊天记录', style: TextStyle(color: chatTheme.primaryText, fontSize: 17, fontWeight: FontWeight.w600)),
        content: Text('仅删除当前会话的历史记录，不会删除本地原始文件。', style: TextStyle(color: chatTheme.secondaryText, fontSize: 14)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('取消', style: TextStyle(color: chatTheme.secondaryText)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('清空', style: TextStyle(color: chatTheme.failedRed, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.redux(chatProvider).dispatchAsync(ClearPeerChatHistoryAction(widget.peerFingerprint));
    }
  }

  void _showToast(String message) {
    if (!mounted) return;
    final chatTheme = ChatThemeData.of(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: chatTheme.isDark ? const Color(0xFF3A3A3C) : const Color(0xFF1D1D1F),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text(message, style: const TextStyle(color: Colors.white, fontSize: 13)),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final chatState = ref.watch(chatProvider);
    final nearbyDevices = ref.watch(nearbyDevicesProvider).allDevices;
    final favorites = ref.watch(favoritesProvider);

    final isSelf = isLocalSelfFingerprint(widget.peerFingerprint);
    final onlineDevice = nearbyDevices[widget.peerFingerprint];
    final isOnline = isSelf || onlineDevice != null;
    final peerDevice = _resolveTargetDevice(nearbyDevices, chatState);
    final favoriteEntry = favorites.firstWhereOrNull((f) => f.fingerprint == widget.peerFingerprint);
    final peerTitle = isSelf ? localSelfAlias : (favoriteEntry?.alias ?? peerDevice.alias);

    final messages = chatState.messagesFor(widget.peerFingerprint);
    final pendingCount = messages.where((m) => m.status == ChatMessageStatus.pendingOffline).length;

    // Record existing messages on first paint so only newly arriving messages play the entrance animation.
    if (!_capturedInitialMessages) {
      _capturedInitialMessages = true;
      for (final m in messages) {
        _seenMessageIds.add(m.id);
      }
    }

    final topInset = MediaQuery.viewPaddingOf(context).top;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    const headerContentHeight = 56.0;
    final headerTotalHeight = topInset + headerContentHeight;
    final listBottomPadding = (_pendingAttachments.isNotEmpty ? 132.0 : 90.0) + bottomInset;

    return DropTarget(
      onDragEntered: (_) => setState(() => _isDraggingFiles = true),
      onDragExited: (_) => setState(() => _isDraggingFiles = false),
      onDragDone: (details) async {
        setState(() => _isDraggingFiles = false);
        final droppedFiles = details.files.where((f) => !Directory(f.path).existsSync()).toList();
        if (droppedFiles.isEmpty) return;
        final converted = <CrossFile>[];
        for (final xFile in droppedFiles) {
          converted.add(await CrossFileConverters.convertXFile(xFile));
        }
        await _sendPickedFiles(converted);
      },
      child: Scaffold(
        backgroundColor: chatTheme.scaffoldBackground,
        body: Stack(
          children: [
            // 1. Scrollable message timeline (scrolls behind frosted top & bottom bars)
            Positioned.fill(
              child: messages.isEmpty
                  ? _EmptyChatPlaceholder(
                      isSelf: isSelf,
                      isOnline: isOnline,
                      peerTitle: peerTitle,
                      topPadding: headerTotalHeight,
                      bottomPadding: listBottomPadding,
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      reverse: true,
                      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                      padding: EdgeInsets.only(
                        top: headerTotalHeight + 12,
                        bottom: listBottomPadding,
                      ),
                      itemCount: messages.length,
                      itemBuilder: (context, reversedIndex) {
                        final chronologicalIndex = messages.length - 1 - reversedIndex;
                        final message = messages[chronologicalIndex];
                        final prevMessage = chronologicalIndex > 0 ? messages[chronologicalIndex - 1] : null;
                        final nextMessage = chronologicalIndex < messages.length - 1 ? messages[chronologicalIndex + 1] : null;

                        final showTimestamp =
                            prevMessage == null || message.timestamp.difference(prevMessage.timestamp) > ChatThemeData.timestampGroupThreshold;

                        final groupedWithPrevious =
                            prevMessage != null && !showTimestamp && prevMessage.direction == message.direction;

                        final nextShowsTimestamp =
                            nextMessage != null && nextMessage.timestamp.difference(message.timestamp) > ChatThemeData.timestampGroupThreshold;

                        final groupedWithNext =
                            nextMessage != null && !nextShowsTimestamp && nextMessage.direction == message.direction;

                        final shouldAnimate = !_seenMessageIds.contains(message.id);
                        if (shouldAnimate) {
                          _seenMessageIds.add(message.id);
                        }

                        return ChatMessageItem(
                          key: ValueKey(message.id),
                          message: message,
                          showTimestamp: showTimestamp,
                          groupedWithPrevious: groupedWithPrevious,
                          groupedWithNext: groupedWithNext,
                          animateEntrance: shouldAnimate,
                          onTogglePin: () {
                            unawaited(
                              ref
                                  .redux(chatProvider)
                                  .dispatchAsync(
                                    TogglePinChatMessageAction(
                                      peerFingerprint: widget.peerFingerprint,
                                      messageId: message.id,
                                    ),
                                  ),
                            );
                          },
                          onToggleFavorite: () {
                            unawaited(
                              ref
                                  .redux(chatProvider)
                                  .dispatchAsync(
                                    ToggleFavoriteChatMessageAction(
                                      peerFingerprint: widget.peerFingerprint,
                                      messageId: message.id,
                                    ),
                                  ),
                            );
                          },
                          onDelete: () {
                            unawaited(
                              ref
                                  .redux(chatProvider)
                                  .dispatchAsync(
                                    RemoveChatMessageAction(
                                      peerFingerprint: widget.peerFingerprint,
                                      messageId: message.id,
                                    ),
                                  ),
                            );
                          },
                          onRetry: message.status == ChatMessageStatus.failed
                              ? () => unawaited(ref.notifier(offlineQueueProvider).retryMessage(message))
                              : null,
                        );
                      },
                    ),
            ),

            // 2. Frosted glass macOS top navigation bar
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ChatGlassContainer(
                border: Border(
                  bottom: BorderSide(
                    color: chatTheme.glassBorder,
                    width: ChatThemeData.hairlineBorderWidth,
                  ),
                ),
                padding: EdgeInsets.fromLTRB(8, topInset + 6, 8, 8),
                child: SizedBox(
                  height: headerContentHeight - 14,
                  child: Row(
                    children: [
                      _GlassCircleIconButton(
                        icon: LucideIcons.chevronLeft,
                        tooltip: '返回',
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 6),
                      _PeerAvatarBadge(
                        isSelf: isSelf,
                        deviceType: peerDevice.deviceType,
                        isOnline: isOnline,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              peerTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: chatTheme.primaryText,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 1),
                            _PeerSubtitleRow(
                              isSelf: isSelf,
                              isOnline: isOnline,
                              device: peerDevice,
                              pendingCount: pendingCount,
                            ),
                          ],
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '会话选项',
                        color: chatTheme.cardBackground,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: chatTheme.cardBorder, width: ChatThemeData.hairlineBorderWidth),
                        ),
                        onSelected: (value) {
                          if (value == 'cleanup') {
                            unawaited(_cleanupInvalidFiles());
                          } else if (value == 'clear') {
                            unawaited(_confirmClearHistory());
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem<String>(
                            value: 'cleanup',
                            child: Row(
                              children: [
                                Icon(LucideIcons.fileX, size: 15, color: chatTheme.primaryText),
                                const SizedBox(width: 10),
                                Text('一键清理失效文件记录', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'clear',
                            child: Row(
                              children: [
                                Icon(LucideIcons.trash2, size: 15, color: chatTheme.failedRed),
                                const SizedBox(width: 10),
                                Text('清空当前记录', style: TextStyle(fontSize: 13, color: chatTheme.failedRed)),
                              ],
                            ),
                          ),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(LucideIcons.ellipsis, size: 19, color: chatTheme.primaryText),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // 3. Floating frosted capsule input bar at bottom
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  ChatThemeData.inputBarMargin,
                  0,
                  ChatThemeData.inputBarMargin,
                  ChatThemeData.inputBarMargin + bottomInset,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_pendingAttachments.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: ChatGlassContainer(
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: chatTheme.cardShadow,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              Icon(LucideIcons.paperclip, size: 15, color: chatTheme.accentBlue),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '待发送 ${_pendingAttachments.length} 个文件（${_pendingAttachments.first.name}${_pendingAttachments.length > 1 ? ' 等' : ''}）',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: chatTheme.primaryText),
                                ),
                              ),
                              GestureDetector(
                                onTap: () => setState(() => _pendingAttachments = []),
                                child: Icon(LucideIcons.x, size: 16, color: chatTheme.secondaryText),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ChatGlassContainer(
                      borderRadius: BorderRadius.circular(ChatThemeData.inputBarRadius),
                      boxShadow: chatTheme.floatingBarShadow,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          // Left "+" attachment button
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Tooltip(
                              message: '添加文件或图片',
                              child: Material(
                                color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.10) : Colors.black.withValues(alpha: 0.06),
                                shape: const CircleBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () => unawaited(_showAttachmentSheet()),
                                  child: SizedBox(
                                    width: 34,
                                    height: 34,
                                    child: Icon(LucideIcons.plus, size: 19, color: chatTheme.primaryText),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          // Center borderless input field
                          Expanded(
                            child: TextField(
                              controller: _inputController,
                              focusNode: _inputFocusNode,
                              minLines: 1,
                              maxLines: 5,
                              textInputAction: checkPlatformIsDesktop() ? TextInputAction.newline : TextInputAction.send,
                              onSubmitted: checkPlatformIsDesktop() ? null : (_) => unawaited(_handleSend()),
                              style: TextStyle(
                                fontSize: 15,
                                color: chatTheme.primaryText,
                                height: 1.35,
                              ),
                              cursorColor: chatTheme.accentBlue,
                              decoration: InputDecoration(
                                hintText: isSelf
                                    ? '记录备忘、链接或拖入文件...'
                                    : (isOnline ? '发送消息或粘贴链接...' : '对方离线，消息将自动待发...'),
                                hintStyle: TextStyle(
                                  fontSize: 15,
                                  color: chatTheme.timestampText,
                                ),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                filled: false,
                                fillColor: Colors.transparent,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          // Right circular blue send button
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: _SendCircleButton(
                              enabled: _hasInputText || _pendingAttachments.isNotEmpty,
                              onPressed: () => unawaited(_handleSend()),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 4. Desktop drag-and-drop translucent overlay
            if (_isDraggingFiles)
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    color: chatTheme.accentBlue.withValues(alpha: 0.12),
                    alignment: Alignment.center,
                    child: ChatGlassContainer(
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: chatTheme.accentBlue, width: 1.5),
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(LucideIcons.paperclip, size: 20, color: chatTheme.accentBlue),
                          const SizedBox(width: 10),
                          Text(
                            isSelf ? '松开即可保存到本地备忘' : '松开即可发送到 $peerTitle',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: chatTheme.primaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PeerAvatarBadge extends StatelessWidget {
  final bool isSelf;
  final DeviceType deviceType;
  final bool isOnline;

  const _PeerAvatarBadge({
    required this.isSelf,
    required this.deviceType,
    required this.isOnline,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final icon = isSelf
        ? LucideIcons.bookmark
        : switch (deviceType) {
            DeviceType.mobile => LucideIcons.smartphone,
            DeviceType.desktop => LucideIcons.laptop,
            DeviceType.web => LucideIcons.globe,
            DeviceType.headless || DeviceType.server => LucideIcons.monitor,
          };

    final accentColor = isSelf ? chatTheme.accentBlue : (isOnline ? chatTheme.onlineGreen : chatTheme.secondaryText);

    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: chatTheme.isDark ? 0.22 : 0.14),
        borderRadius: BorderRadius.circular(11),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 17, color: accentColor),
    );
  }
}

class _PeerSubtitleRow extends StatelessWidget {
  final bool isSelf;
  final bool isOnline;
  final Device device;
  final int pendingCount;

  const _PeerSubtitleRow({
    required this.isSelf,
    required this.isOnline,
    required this.device,
    required this.pendingCount,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);

    if (isSelf) {
      return Text(
        '本地个人备忘 · 离线可用',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, color: chatTheme.secondaryText),
      );
    }

    final dotColor = isOnline ? chatTheme.onlineGreen : chatTheme.offlineAmber;
    final statusLabel = isOnline
        ? '在线${device.ip != null && device.ip!.isNotEmpty ? ' · ${device.ip}' : ''}'
        : (pendingCount > 0 ? '离线 · $pendingCount 条待发' : '离线 · 消息将自动待发');

    return Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: dotColor,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            statusLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: isOnline ? chatTheme.secondaryText : chatTheme.offlineAmber,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _GlassCircleIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _GlassCircleIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, size: 22, color: chatTheme.accentBlue),
          ),
        ),
      ),
    );
  }
}

class _SendCircleButton extends StatelessWidget {
  final bool enabled;
  final VoidCallback onPressed;

  const _SendCircleButton({
    required this.enabled,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final bgColor = enabled
        ? chatTheme.accentBlue
        : (chatTheme.isDark ? Colors.white.withValues(alpha: 0.10) : Colors.black.withValues(alpha: 0.08));
    final fgColor = enabled ? Colors.white : chatTheme.timestampText;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: bgColor,
        shape: BoxShape.circle,
      ),
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          child: Icon(LucideIcons.arrowUp, size: 18, color: fgColor),
        ),
      ),
    );
  }
}

class _AttachmentSheetTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _AttachmentSheetTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: chatTheme.isDark ? 0.22 : 0.13),
                borderRadius: BorderRadius.circular(11),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 19, color: iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: chatTheme.primaryText),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: chatTheme.secondaryText),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyChatPlaceholder extends StatelessWidget {
  final bool isSelf;
  final bool isOnline;
  final String peerTitle;
  final double topPadding;
  final double bottomPadding;

  const _EmptyChatPlaceholder({
    required this.isSelf,
    required this.isOnline,
    required this.peerTitle,
    required this.topPadding,
    required this.bottomPadding,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(32, topPadding + 24, 32, bottomPadding + 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: chatTheme.accentBlue.withValues(alpha: chatTheme.isDark ? 0.18 : 0.10),
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.center,
              child: Icon(
                isSelf ? LucideIcons.bookmark : (isOnline ? LucideIcons.link : LucideIcons.wifiOff),
                size: 26,
                color: chatTheme.accentBlue,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              isSelf ? '本地个人备忘' : peerTitle,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: chatTheme.primaryText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              isSelf
                  ? '发送文本、链接、图片或文件，所有记录仅存本地路径，随时离线查看。'
                  : (isOnline
                        ? '发送消息、链接、图片或文件，传输记录将按设备自动归档。'
                        : '该设备当前离线，您现在发送的内容会标记为待发，对方上线后自动静默发出。'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: chatTheme.secondaryText,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
