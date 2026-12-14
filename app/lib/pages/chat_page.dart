import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:collection/collection.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/chat/local_self_device.dart';
import 'package:localsend_app/model/cross_file.dart';
import 'package:localsend_app/pages/chat_themes_page.dart';
import 'package:localsend_app/provider/chat/chat_appearance_provider.dart';
import 'package:localsend_app/provider/chat/chat_provider.dart';
import 'package:localsend_app/provider/chat/offline_queue_provider.dart';
import 'package:localsend_app/provider/favorites_provider.dart';
import 'package:localsend_app/provider/file_transfer_provider.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/util/chat_clipboard_helper.dart';
import 'package:localsend_app/util/chat_drop_helper.dart';
import 'package:localsend_app/util/chat_file_helper.dart';
import 'package:localsend_app/util/chat_search_helper.dart';
import 'package:localsend_app/util/chat_share_helper.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart' as android_channel;
import 'package:localsend_app/util/native/cross_file_converters.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/util/ui/asset_picker_translated_text_delegate.dart';
import 'package:localsend_app/util/windows_paste_channel.dart';
import 'package:localsend_app/widget/chat/chat_clipboard_preview_dialog.dart';
import 'package:localsend_app/widget/chat/chat_filter_bar.dart';
import 'package:localsend_app/widget/chat/chat_invalid_files_dialog.dart';
import 'package:localsend_app/widget/chat/chat_message_bubble.dart';
import 'package:localsend_app/widget/chat/desktop_smooth_scroll.dart';
import 'package:localsend_app/widget/chat/telegram_wallpaper.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:wechat_assets_picker/wechat_assets_picker.dart';

/// Telegram Liquid Glass conversation page for transferring messages, images,
/// files, links, offline queued items, and local personal memos (`local_self`).
class ChatPage extends StatefulWidget {
  final String peerFingerprint;
  final Device? initialDevice;
  final List<CrossFile> initialFiles;

  /// When `true` (e.g. inside the desktop split-view), hides the back button pill.
  final bool embedded;

  /// When `false`, leaves the scaffold transparent so a parent full-bleed [TelegramWallpaper]
  /// seamlessly covers both the sidebar and chat pane with zero seams.
  final bool showWallpaper;

  /// Optional callback invoked when an offline/stale peer is merged into a matching online peer.
  final ValueChanged<Device>? onMergedToPeer;

  const ChatPage({
    required this.peerFingerprint,
    this.initialDevice,
    this.initialFiles = const [],
    this.embedded = false,
    this.showWallpaper = true,
    this.onMergedToPeer,
    super.key,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with Refena {
  final TextEditingController _inputController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _searchFocusNode = FocusNode();
  late final FocusNode _inputFocusNode;

  final Set<String> _seenMessageIds = {};
  final Map<String, GlobalKey> _messageItemKeys = {};
  bool _capturedInitialMessages = false;
  bool _isDraggingFiles = false;
  bool _hasInputText = false;
  bool _searchExpanded = false;
  bool _showScrollToBottom = false;
  ChatFilterTab _selectedTab = ChatFilterTab.all;
  int _pinnedBannerIndex = 0;
  String? _highlightedMessageId;
  Timer? _highlightTimer;
  late List<CrossFile> _pendingAttachments;
  String _latestPeerTitle = '';
  bool _latestIsSelf = false;
  DateTime? _lastPasteTriggerAt;

  @override
  void initState() {
    super.initState();
    _pendingAttachments = List<CrossFile>.from(widget.initialFiles);
    _inputController.addListener(_onInputChanged);
    _searchController.addListener(_onSearchChanged);
    _scrollController.addListener(_onScrollChanged);
    _inputFocusNode = FocusNode(onKeyEvent: _handleDesktopKeyEvent);
    if (checkPlatformIsDesktop()) {
      HardwareKeyboard.instance.addHandler(_handleGlobalDesktopPasteKey);
      WindowsPasteChannel.instance.addHandler(_handleNativeWindowsPaste);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.redux(chatProvider).dispatch(SetActiveChatPeerAction(widget.peerFingerprint));
      }
    });
  }

  @override
  void didUpdateWidget(covariant ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.peerFingerprint != widget.peerFingerprint) {
      _seenMessageIds.clear();
      _capturedInitialMessages = false;
      _pinnedBannerIndex = 0;
      _highlightedMessageId = null;
      _selectedTab = ChatFilterTab.all;
      _searchController.clear();
      _searchExpanded = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.redux(chatProvider).dispatch(SetActiveChatPeerAction(widget.peerFingerprint));
        }
      });
    }
  }

  @override
  void dispose() {
    if (checkPlatformIsDesktop()) {
      HardwareKeyboard.instance.removeHandler(_handleGlobalDesktopPasteKey);
      WindowsPasteChannel.instance.removeHandler(_handleNativeWindowsPaste);
    }
    try {
      if (ref.read(chatProvider).activePeerFingerprint == widget.peerFingerprint) {
        ref.redux(chatProvider).dispatch(SetActiveChatPeerAction(null));
      }
    } catch (_) {}
    _highlightTimer?.cancel();
    _inputController.removeListener(_onInputChanged);
    _searchController.removeListener(_onSearchChanged);
    _scrollController.removeListener(_onScrollChanged);
    _inputController.dispose();
    _searchController.dispose();
    _scrollController.dispose();
    _searchFocusNode.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final shouldShow = _scrollController.offset > 220;
    if (shouldShow != _showScrollToBottom) {
      setState(() => _showScrollToBottom = shouldShow);
    }
  }

  void _onSearchChanged() {
    setState(() {});
  }

  void _toggleSearchBar() {
    setState(() {
      _searchExpanded = !_searchExpanded;
      if (!_searchExpanded && _searchController.text.isNotEmpty) {
        _searchController.clear();
      }
    });
    if (_searchExpanded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _searchFocusNode.requestFocus();
        }
      });
    } else {
      _searchFocusNode.unfocus();
    }
  }

  GlobalKey _keyForMessage(String messageId) {
    return _messageItemKeys.putIfAbsent(messageId, () => GlobalKey(debugLabel: 'chat-msg-$messageId'));
  }

  void _highlightMessage(String messageId) {
    _highlightTimer?.cancel();
    setState(() => _highlightedMessageId = messageId);
    _highlightTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted && _highlightedMessageId == messageId) {
        setState(() => _highlightedMessageId = null);
      }
    });
  }

  Future<void> _scrollToPinnedMessage(List<ChatMessage> allMessages, List<ChatMessage> pinnedMessages) async {
    if (pinnedMessages.isEmpty) return;
    final safeIndex = _pinnedBannerIndex.clamp(0, pinnedMessages.length - 1);
    final target = pinnedMessages[safeIndex];

    // Cycle to the next pinned message on subsequent clicks when multiple exist.
    if (pinnedMessages.length > 1) {
      setState(() {
        _pinnedBannerIndex = (safeIndex + 1) % pinnedMessages.length;
      });
    }

    // Ensure the target message is visible if current filter/search excludes it.
    final currentFiltered = filterChatMessages(
      messages: allMessages,
      tab: _selectedTab,
      query: _searchController.text,
    );
    final visibleList = currentFiltered.any((m) => m.id == target.id) ? currentFiltered : allMessages;
    if (!identical(visibleList, currentFiltered)) {
      setState(() {
        _selectedTab = ChatFilterTab.all;
        _searchController.clear();
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }

    await _scrollToMessageId(target.id, visibleList);
  }

  Future<void> _scrollToMessageId(String messageId, List<ChatMessage> visibleMessages) async {
    final existingContext = _messageItemKeys[messageId]?.currentContext;
    if (existingContext != null && existingContext.mounted) {
      await Scrollable.ensureVisible(
        existingContext,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
        alignment: 0.5,
      );
      _highlightMessage(messageId);
      return;
    }

    if (!_scrollController.hasClients) {
      _highlightMessage(messageId);
      return;
    }

    final chronoIndex = visibleMessages.indexWhere((m) => m.id == messageId);
    if (chronoIndex == -1) return;

    final reversedIndex = visibleMessages.length - 1 - chronoIndex;
    final estimatedOffset = (reversedIndex * 84.0).clamp(0.0, _scrollController.position.maxScrollExtent);

    await _scrollController.animateTo(
      estimatedOffset,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );

    if (!mounted) return;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;

    final mountedContext = _messageItemKeys[messageId]?.currentContext;
    if (mountedContext != null && mountedContext.mounted) {
      await Scrollable.ensureVisible(
        mountedContext,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: 0.5,
      );
    }
    _highlightMessage(messageId);
  }

  Future<void> _handleResendMessage(ChatMessage message) async {
    final isPeerOnline =
        isLocalSelfFingerprint(widget.peerFingerprint) || ref.read(nearbyDevicesProvider).allDevices[widget.peerFingerprint] != null;
    await ref.notifier(offlineQueueProvider).retryMessage(message);
    if (!mounted) return;
    if (!isPeerOnline) {
      _showToast('对方当前仍离线，上线后将自动静默发送');
    } else {
      _showToast('正在重新发送...');
    }
  }

  void _onInputChanged() {
    final hasText = _inputController.text.trim().isNotEmpty;
    if (hasText != _hasInputText) {
      setState(() => _hasInputText = hasText);
    }
  }

  bool _isPasteShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyV) return false;
    final primaryModifier = checkPlatform([TargetPlatform.macOS])
        ? HardwareKeyboard.instance.isMetaPressed
        : HardwareKeyboard.instance.isControlPressed;
    return primaryModifier && !HardwareKeyboard.instance.isAltPressed;
  }

  /// Handles native Win32 paste events bridged from `flutter_window.cpp`
  /// (fixing Windows 11 `Win+V` clipboard history + Chinese IME `Ctrl+V`).
  bool _handleNativeWindowsPaste({required bool isSynthetic}) {
    if (!mounted) {
      return false;
    }
    if (_searchFocusNode.hasFocus) {
      return false;
    }
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return false;
    }
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus != null && primaryFocus != _inputFocusNode && primaryFocus.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }

    _triggerSmartPasteDebounced(initialDelayMs: isSynthetic ? 40 : 0);
    return true;
  }

  /// Catches desktop `Ctrl+V` / `Cmd+V` AND synthetic `Ctrl+V` injected by Windows `Win+V`
  /// clipboard history even if `Win+V` briefly unfocused the text input field.
  bool _handleGlobalDesktopPasteKey(KeyEvent event) {
    if (!mounted || !_isPasteShortcut(event)) {
      return false;
    }
    // Do not intercept if a modal dialog / other page is on top or search box has focus.
    if (_searchFocusNode.hasFocus) {
      return false;
    }
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return false;
    }
    // Let another focused EditableText (e.g. sidebar search box) handle its own paste.
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus != null && primaryFocus != _inputFocusNode && primaryFocus.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }

    _triggerSmartPasteDebounced();
    return true;
  }

  void _triggerSmartPasteDebounced({int initialDelayMs = 0}) {
    final now = DateTime.now();
    if (_lastPasteTriggerAt != null && now.difference(_lastPasteTriggerAt!).inMilliseconds < 120) {
      return;
    }
    _lastPasteTriggerAt = now;
    if (!_inputFocusNode.hasFocus) {
      _inputFocusNode.requestFocus();
    }
    unawaited(_handleSmartPaste(peerTitle: _latestPeerTitle, isSelf: _latestIsSelf, initialDelayMs: initialDelayMs));
  }

  KeyEventResult _handleDesktopKeyEvent(FocusNode node, KeyEvent event) {
    if (!checkPlatformIsDesktop()) {
      return KeyEventResult.ignored;
    }
    if (_isPasteShortcut(event)) {
      _triggerSmartPasteDebounced();
      return KeyEventResult.handled;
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
    } on PlatformException catch (e) {
      if (e.code == 'CANCELED') {
        return;
      }
      if (mounted) {
        _showToast('选择文件失败：${e.message ?? e.code}');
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
        final permissionState = await PhotoManager.requestPermissionExtend(
          requestOption: const PermissionRequestOption(
            androidPermission: AndroidPermission(
              type: RequestType.image,
              mediaLocation: true,
            ),
          ),
        );
        if (!permissionState.hasAccess) {
          if (mounted) {
            _showToast('请先在系统设置中授予相册访问权限');
          }
          return;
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

  /// Smart `Ctrl+V` / `Cmd+V` / Windows `Win+V` handler inside the input field:
  /// - If clipboard holds local files or a standalone screenshot image -> shows frosted preview dialog for one-click send.
  /// - Otherwise -> reads plain text (with retry for Windows `Win+V` lock) and inserts cleanly at cursor.
  Future<void> _handleSmartPaste({
    required String peerTitle,
    required bool isSelf,
    int initialDelayMs = 0,
  }) async {
    if (initialDelayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: initialDelayMs));
      if (!mounted) return;
    }
    final payload = await readSystemClipboard(mediaOnly: false);
    if (!mounted) return;

    if (payload.hasMediaOrFiles) {
      final confirmed = await showClipboardPastePreviewDialog(
        context: context,
        payload: payload,
        targetTitle: peerTitle,
        isSelf: isSelf,
      );
      if (confirmed != true || !mounted) return;
      final files = await buildCrossFilesFromClipboardPayload(payload);
      if (files.isNotEmpty) {
        await _sendPickedFiles(files);
      }
      return;
    }

    final pastedText = payload.text ?? await readSystemClipboardText();
    if (pastedText == null || pastedText.isEmpty || !mounted) {
      return;
    }
    final value = _inputController.value;
    final selection = value.selection;
    final rawStart = selection.isValid ? selection.start : value.text.length;
    final rawEnd = selection.isValid ? selection.end : value.text.length;
    final start = math.min(rawStart, rawEnd).clamp(0, value.text.length);
    final end = math.max(rawStart, rawEnd).clamp(0, value.text.length);
    final nextText = value.text.replaceRange(start, end, pastedText);
    _inputController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + pastedText.length),
    );
  }

  /// One-tap clipboard send button on the floating bottom bar:
  /// Reads current system clipboard (text, URL, screenshot image, or files) and sends immediately.
  Future<void> _sendClipboardImmediately() async {
    final payload = await readSystemClipboard(mediaOnly: false);
    if (!mounted) return;

    if (payload.isEmpty) {
      _showToast('剪贴板暂无可发送的文本、图片或文件');
      return;
    }

    if (payload.hasMediaOrFiles) {
      final files = await buildCrossFilesFromClipboardPayload(payload);
      if (files.isNotEmpty) {
        await _sendPickedFiles(files);
        return;
      }
    }

    if (payload.hasText) {
      final nearbyDevices = ref.read(nearbyDevicesProvider).allDevices;
      final chatState = ref.read(chatProvider);
      final fallbackDevice = _resolveTargetDevice(nearbyDevices, chatState);

      await ref
          .notifier(offlineQueueProvider)
          .sendTextMessage(
            peerFingerprint: widget.peerFingerprint,
            text: payload.text!,
            fallbackDevice: fallbackDevice,
          );
      unawaited(_scrollToBottom());
    }
  }

  Future<void> _pasteFromClipboard() async {
    final payload = await readSystemClipboard(mediaOnly: false);
    if (!mounted) return;

    if (payload.hasMediaOrFiles) {
      final files = await buildCrossFilesFromClipboardPayload(payload);
      if (files.isNotEmpty) {
        await _sendPickedFiles(files);
        return;
      }
    }

    if (payload.hasText) {
      final current = _inputController.text;
      final next = current.isEmpty ? payload.text! : '$current${payload.text!}';
      _inputController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _inputFocusNode.requestFocus();
      return;
    }

    _showToast('剪贴板暂无可粘贴的文本、图片或文件');
  }

  Future<void> _handleDroppedItems(List<XFile> droppedItems) async {
    if (droppedItems.isEmpty) return;

    final resolved = await resolveDroppedItems(droppedItems);
    if (!mounted) return;

    if (resolved.isEmpty) {
      _showToast('拖入的内容中没有可发送的文件或图片');
      return;
    }

    if (resolved.files.isNotEmpty) {
      await _sendPickedFiles(resolved.files);
    }

    if (resolved.linkUrls.isNotEmpty) {
      final nearbyDevices = ref.read(nearbyDevicesProvider).allDevices;
      final chatState = ref.read(chatProvider);
      final fallbackDevice = _resolveTargetDevice(nearbyDevices, chatState);
      for (final url in resolved.linkUrls) {
        await ref
            .notifier(offlineQueueProvider)
            .sendTextMessage(
              peerFingerprint: widget.peerFingerprint,
              text: url,
              fallbackDevice: fallbackDevice,
            );
      }
      unawaited(_scrollToBottom());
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
    invalidateLocalPathExistsCache();
    final currentMessages = ref.read(chatProvider).messagesFor(widget.peerFingerprint);
    final report = scanInvalidFileMessages(currentMessages);
    final confirmed = await showInvalidFileAuditDialog(
      context: context,
      report: report,
    );
    if (confirmed != true || !mounted) {
      return;
    }

    final result = await ref
        .redux(chatProvider)
        .dispatchAsyncTakeResult(
          CleanupInvalidFileMessagesAction(peerFingerprint: widget.peerFingerprint),
        );
    if (!mounted) return;
    if (result.totalCleaned == 0) {
      _showToast('当前会话没有需要清理的失效记录');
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

  Future<void> _mergeIntoOnlinePeer(Device targetOnline) async {
    final oldFingerprint = widget.peerFingerprint;
    if (oldFingerprint == targetOnline.fingerprint) return;

    await ref
        .redux(chatProvider)
        .dispatchAsync(
          MergeChatPeerAction(
            fromFingerprint: oldFingerprint,
            toFingerprint: targetOnline.fingerprint,
          ),
        );

    unawaited(ref.notifier(offlineQueueProvider).onDeviceOnline(targetOnline));

    if (!mounted) return;
    _showToast('已合并到「${targetOnline.alias}」，待发消息将自动发出');
    if (widget.onMergedToPeer != null) {
      widget.onMergedToPeer!(targetOnline);
    } else {
      unawaited(
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => ChatPage(
              peerFingerprint: targetOnline.fingerprint,
              initialDevice: targetOnline,
            ),
          ),
        ),
      );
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
    final isDark = chatTheme.isDark;
    final appearance = ref.watch(chatAppearanceProvider);
    final activePreset = appearance.preset;
    final accentColor = activePreset.accentColor(isDark);
    final sentBubbleColors = activePreset.sentBubbleColors(isDark);
    final chatState = ref.watch(chatProvider);
    final allOnlineDevices = ref.watch(nearbyDevicesProvider.select((s) => s.allDevices));
    final onlineDevice = allOnlineDevices[widget.peerFingerprint];
    final favoriteEntry = ref.watch(
      favoritesProvider.select((list) => list.firstWhereOrNull((f) => f.fingerprint == widget.peerFingerprint)),
    );
    final serverSession = ref.watch(serverProvider.select((s) => s?.session));

    final isSelf = isLocalSelfFingerprint(widget.peerFingerprint);
    final isOnline = isSelf || onlineDevice != null;
    final peerDevice = isSelf
        ? localSelfDevice
        : (onlineDevice ?? chatState.peers[widget.peerFingerprint]?.toDevice() ?? widget.initialDevice ?? localSelfDevice);
    final peerTitle = isSelf ? localSelfAlias : (favoriteEntry?.alias ?? peerDevice.alias);
    _latestPeerTitle = peerTitle;
    _latestIsSelf = isSelf;

    // Detect if a reinstalled/updated peer with the same name is currently online under a new certificate fingerprint.
    Device? matchingOnlinePeer;
    if (!isSelf && !isOnline) {
      final normalizedTitle = peerTitle.trim().toLowerCase();
      final normalizedAlias = peerDevice.alias.trim().toLowerCase();
      matchingOnlinePeer = allOnlineDevices.values.firstWhereOrNull((d) {
        if (d.fingerprint == widget.peerFingerprint || d.fingerprint.isEmpty) return false;
        final candidateAlias = d.alias.trim().toLowerCase();
        return candidateAlias == normalizedTitle || candidateAlias == normalizedAlias;
      });
    }

    // Check if files are currently being silently received from this peer (only watch transfer ticks when active).
    double? activeReceiveProgress;
    int activeReceiveCount = 0;
    if (serverSession != null &&
        serverSession.status == SessionStatus.sending &&
        !isSelf &&
        (serverSession.sender.fingerprint == widget.peerFingerprint ||
            (serverSession.sender.fingerprint.isEmpty && widget.peerFingerprint == anonymousWebFingerprint))) {
      final transferProgress = ref.watch(fileTransferProvider);
      int totalBytes = 0;
      int receivedBytes = 0;
      for (final f in serverSession.files.values) {
        if (f.desiredName == null) continue;
        activeReceiveCount++;
        final sz = f.file.size;
        totalBytes += sz;
        receivedBytes += (transferProgress.getProgress(sessionId: serverSession.sessionId, fileId: f.file.id) * sz).round();
      }
      activeReceiveProgress = totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;
    }

    final allMessages = chatState.messagesFor(widget.peerFingerprint);
    final pinnedMessages = allMessages.where((m) => m.isPinned).toList().reversed.toList();
    final filteredMessages = filterChatMessages(
      messages: allMessages,
      tab: _selectedTab,
      query: _searchController.text,
    );
    final hasActiveFilter = _selectedTab != ChatFilterTab.all || _searchController.text.trim().isNotEmpty;
    final pendingCount = allMessages.where((m) => m.status == ChatMessageStatus.pendingOffline).length;

    // Record existing messages on first paint so only newly arriving messages play the entrance animation.
    if (!_capturedInitialMessages) {
      _capturedInitialMessages = true;
      for (final m in allMessages) {
        _seenMessageIds.add(m.id);
      }
    }

    final topInset = MediaQuery.viewPaddingOf(context).top;
    // Use MediaQuery.paddingOf so when the mobile/iPad software keyboard opens, the bottom safe-area
    // inset collapses cleanly to 0 instead of leaving a dead gap above the keyboard.
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    const headerPillHeight = 56.0;
    const segmentedBarHeight = 42.0;
    final searchBarHeight = _searchExpanded ? 44.0 : 0.0;
    final pinnedBannerHeight = pinnedMessages.isNotEmpty ? 50.0 : 0.0;
    final mergeBannerHeight = matchingOnlinePeer != null ? 62.0 : 0.0;
    final headerTotalHeight = topInset + headerPillHeight + segmentedBarHeight + searchBarHeight + pinnedBannerHeight + mergeBannerHeight;
    final listBottomPadding = (_pendingAttachments.isNotEmpty ? 132.0 : 94.0) + bottomInset;

    final isDesktop = checkPlatformIsDesktop();

    final scaffold = Scaffold(
      backgroundColor: widget.showWallpaper ? chatTheme.scaffoldBackground : Colors.transparent,
      body: Stack(
        children: [
            // 0. Authentic Telegram SVG pattern / custom wallpaper background
            if (widget.showWallpaper)
              Positioned.fill(
                child: TelegramWallpaper(
                  key: ValueKey('${activePreset.id}-${appearance.customWallpaperPath ?? ''}'),
                  preset: activePreset,
                  isDark: isDark,
                  customWallpaperPath: appearance.customWallpaperPath,
                  patternOpacity: appearance.patternOpacity,
                ),
              ),

            // 1. Scrollable message timeline (scrolls behind floating Liquid Glass pills)
            Positioned.fill(
              child: allMessages.isEmpty
                  ? _EmptyChatPlaceholder(
                      isSelf: isSelf,
                      isOnline: isOnline,
                      peerTitle: peerTitle,
                      topPadding: headerTotalHeight,
                      bottomPadding: listBottomPadding,
                    )
                  : filteredMessages.isEmpty
                  ? _FilteredEmptyPlaceholder(
                      selectedTab: _selectedTab,
                      query: _searchController.text,
                      topPadding: headerTotalHeight,
                      bottomPadding: listBottomPadding,
                      onReset: () {
                        setState(() {
                          _selectedTab = ChatFilterTab.all;
                          _searchController.clear();
                        });
                      },
                    )
                  : DesktopSmoothScroll(
                      controller: _scrollController,
                      reverse: true,
                      child: ListView.builder(
                        controller: _scrollController,
                        reverse: true,
                        physics: platformChatScrollPhysics(),
                        cacheExtent: 600,
                        padding: EdgeInsets.only(
                          top: headerTotalHeight + 12,
                          bottom: listBottomPadding,
                        ),
                        itemCount: filteredMessages.length,
                        itemBuilder: (context, reversedIndex) {
                        final chronologicalIndex = filteredMessages.length - 1 - reversedIndex;
                        final message = filteredMessages[chronologicalIndex];
                        final prevMessage = chronologicalIndex > 0 ? filteredMessages[chronologicalIndex - 1] : null;
                        final nextMessage = chronologicalIndex < filteredMessages.length - 1 ? filteredMessages[chronologicalIndex + 1] : null;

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

                        final canResend =
                            !isSelf &&
                            message.isSent &&
                            (message.status == ChatMessageStatus.failed || message.status == ChatMessageStatus.pendingOffline);

                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 920),
                            child: ChatMessageItem(
                              key: _keyForMessage(message.id),
                              message: message,
                              showTimestamp: showTimestamp,
                              groupedWithPrevious: groupedWithPrevious,
                              groupedWithNext: groupedWithNext,
                              animateEntrance: shouldAnimate,
                              isHighlighted: _highlightedMessageId == message.id,
                              sentBubbleGradient: sentBubbleColors,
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
                              onRetry: canResend ? () => unawaited(_handleResendMessage(message)) : null,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
            ),

            // 2. Telegram Floating Liquid Glass top pills + segmented filter + collapsible search + pinned banner
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 920),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(10, topInset + 8, 10, 0),
                    child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        if (!widget.embedded) ...[
                          ChatGlassContainer(
                            borderRadius: BorderRadius.circular(22),
                            boxShadow: chatTheme.cardShadow,
                            child: _GlassCircleIconButton(
                              icon: LucideIcons.chevronLeft,
                              tooltip: '返回',
                              iconColor: chatTheme.primaryText,
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        // Center floating device capsule pill (tap to rename device)
                        Expanded(
                          child: GestureDetector(
                            onTap: isSelf
                                ? null
                                : () => unawaited(
                                    showRenamePeerDialog(
                                      context,
                                      ref,
                                      device: peerDevice,
                                      currentName: peerTitle,
                                    ),
                                  ),
                            child: MouseRegion(
                              cursor: isSelf ? SystemMouseCursors.basic : SystemMouseCursors.click,
                              child: ChatGlassContainer(
                                borderRadius: BorderRadius.circular(24),
                                boxShadow: chatTheme.cardShadow,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                child: Row(
                                  children: [
                                    _PeerAvatarBadge(
                                      isSelf: isSelf,
                                      deviceType: peerDevice.deviceType,
                                      isOnline: isOnline,
                                      accentOverride: accentColor,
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
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w700,
                                              color: chatTheme.primaryText,
                                              height: 1.18,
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
                                    if (!isSelf)
                                      Icon(
                                        LucideIcons.pencil,
                                        size: 13,
                                        color: chatTheme.secondaryText.withValues(alpha: 0.7),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Right floating search & options pill group
                        ChatGlassContainer(
                          borderRadius: BorderRadius.circular(22),
                          boxShadow: chatTheme.cardShadow,
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _GlassCircleIconButton(
                                icon: LucideIcons.search,
                                iconSize: 17,
                                iconColor: (_searchExpanded || _searchController.text.trim().isNotEmpty)
                                    ? accentColor
                                    : chatTheme.primaryText,
                                tooltip: _searchExpanded ? '收起搜索' : '搜索聊天记录',
                                onPressed: _toggleSearchBar,
                              ),
                              PopupMenuButton<String>(
                                tooltip: '会话选项',
                                color: chatTheme.cardBackground,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(color: chatTheme.cardBorder, width: ChatThemeData.hairlineBorderWidth),
                                ),
                                onSelected: (value) {
                                  if (value == 'themes') {
                                    unawaited(
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(builder: (_) => const ChatThemesPage()),
                                      ),
                                    );
                                  } else if (value == 'rename' && !isSelf) {
                                    unawaited(
                                      showRenamePeerDialog(
                                        context,
                                        ref,
                                        device: peerDevice,
                                        currentName: peerTitle,
                                      ),
                                    );
                                  } else if (value == 'cleanup') {
                                    unawaited(_cleanupInvalidFiles());
                                  } else if (value == 'clear') {
                                    unawaited(_confirmClearHistory());
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem<String>(
                                    value: 'themes',
                                    child: Row(
                                      children: [
                                        Icon(LucideIcons.palette, size: 15, color: accentColor),
                                        const SizedBox(width: 10),
                                        Text('浏览主题与壁纸', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
                                      ],
                                    ),
                                  ),
                                  if (!isSelf)
                                    PopupMenuItem<String>(
                                      value: 'rename',
                                      child: Row(
                                        children: [
                                          Icon(LucideIcons.pencil, size: 15, color: chatTheme.primaryText),
                                          const SizedBox(width: 10),
                                          Text('修改设备备注名', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
                                        ],
                                      ),
                                    ),
                                  PopupMenuItem<String>(
                                    value: 'cleanup',
                                    child: Row(
                                      children: [
                                        Icon(LucideIcons.fileX, size: 15, color: chatTheme.primaryText),
                                        const SizedBox(width: 10),
                                        Text('清理失效文件记录', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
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
                                  child: Icon(LucideIcons.ellipsisVertical, size: 18, color: chatTheme.primaryText),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    // Collapsible Spotlight-style search bar pill
                    AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: _searchExpanded
                          ? Padding(
                              padding: const EdgeInsets.only(top: 7),
                              child: ChatGlassContainer(
                                enableBlur: false,
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: chatTheme.cardShadow,
                                padding: const EdgeInsets.all(3),
                                child: ChatSearchBar(
                                  controller: _searchController,
                                  focusNode: _searchFocusNode,
                                  matchCount: hasActiveFilter ? filteredMessages.length : null,
                                  onClear: () => _searchController.clear(),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    // High-opacity frosted Segmented Control capsule so scrolled message timestamps
                    // never bleed through tab labels while keeping zero GPU blur overhead at 120Hz.
                    Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: ChatGlassContainer(
                        enableBlur: false,
                        colorOverride: isDark ? const Color(0xEB181B22) : const Color(0xF2FFFFFF),
                        borderRadius: BorderRadius.circular(13),
                        padding: const EdgeInsets.all(2),
                        child: ChatSegmentedControl(
                          selectedTab: _selectedTab,
                          onChanged: (tab) => setState(() => _selectedTab = tab),
                        ),
                      ),
                    ),
                    if (pinnedMessages.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: ChatPinnedBanner(
                            pinnedMessages: pinnedMessages,
                            activeIndex: _pinnedBannerIndex,
                            onTapBanner: () => unawaited(_scrollToPinnedMessage(allMessages, pinnedMessages)),
                            onUnpinActive: () {
                              final safeIndex = _pinnedBannerIndex.clamp(0, pinnedMessages.length - 1);
                              final activePinned = pinnedMessages[safeIndex];
                              unawaited(
                                ref
                                    .redux(chatProvider)
                                    .dispatchAsync(
                                      TogglePinChatMessageAction(
                                        peerFingerprint: widget.peerFingerprint,
                                        messageId: activePinned.id,
                                      ),
                                    ),
                              );
                            },
                          ),
                        ),
                      ),
                    if (matchingOnlinePeer != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: ChatGlassContainer(
                          enableBlur: false,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: chatTheme.cardShadow,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              Icon(LucideIcons.gitMerge, size: 16, color: chatTheme.onlineGreen),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '检测到同名在线设备「${matchingOnlinePeer.alias}」',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: chatTheme.primaryText,
                                      ),
                                    ),
                                    Text(
                                      pendingCount > 0 ? '点右侧按钮合并历史记录，并立即发出 $pendingCount 条待发消息' : '可能是重装更新了证书，点右侧按钮合并记录',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 11, color: chatTheme.secondaryText),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: accentColor,
                                  foregroundColor: Colors.white,
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                                ),
                                onPressed: () => unawaited(_mergeIntoOnlinePeer(matchingOnlinePeer!)),
                                child: Text(
                                  pendingCount > 0 ? '合并并发送' : '一键合并',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
                ),
              ),
            ),

            // 2.5 Floating Telegram scroll-to-bottom button
            if (_showScrollToBottom)
              Positioned(
                right: 16,
                bottom: listBottomPadding + 6,
                child: ChatGlassContainer(
                  enableBlur: false,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: chatTheme.floatingBarShadow,
                  child: Material(
                    color: Colors.transparent,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => unawaited(_scrollToBottom()),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(LucideIcons.arrowDown, size: 18, color: chatTheme.primaryText),
                      ),
                    ),
                  ),
                ).animate().fadeIn(duration: 150.ms).scale(begin: const Offset(0.86, 0.86), duration: 150.ms),
              ),

            // 3. Floating Telegram Liquid Glass composer bar at bottom
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 920),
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
                    if (activeReceiveProgress != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: ChatGlassContainer(
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: chatTheme.cardShadow,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  value: activeReceiveProgress > 0 ? activeReceiveProgress : null,
                                  color: accentColor,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '正在静默接收 $activeReceiveCount 个文件 · ${(activeReceiveProgress * 100).round()}%',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: chatTheme.primaryText,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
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
                          // Left "+" attachment button & minimalist one-tap clipboard send button
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Tooltip(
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
                                const SizedBox(width: 5),
                                Tooltip(
                                  message: '一键发送剪贴板内容',
                                  child: Material(
                                    color: chatTheme.isDark ? Colors.white.withValues(alpha: 0.10) : Colors.black.withValues(alpha: 0.06),
                                    shape: const CircleBorder(),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () => unawaited(_sendClipboardImmediately()),
                                      child: SizedBox(
                                        width: 34,
                                        height: 34,
                                        child: Icon(LucideIcons.clipboard, size: 16, color: chatTheme.primaryText),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          // Center borderless input field with Ctrl+V / Cmd+V screenshot & file paste support
                          Expanded(
                            child: Actions(
                              actions: <Type, Action<Intent>>{
                                PasteTextIntent: CallbackAction<PasteTextIntent>(
                                  onInvoke: (_) {
                                    unawaited(_handleSmartPaste(peerTitle: peerTitle, isSelf: isSelf));
                                    return null;
                                  },
                                ),
                              },
                              child: TextField(
                                controller: _inputController,
                                focusNode: _inputFocusNode,
                                minLines: 1,
                                maxLines: 5,
                                textInputAction: isDesktop ? TextInputAction.newline : TextInputAction.send,
                                onSubmitted: isDesktop ? null : (_) => unawaited(_handleSend()),
                                style: TextStyle(
                                  fontSize: 15,
                                  color: chatTheme.primaryText,
                                  height: 1.35,
                                ),
                                cursorColor: chatTheme.accentBlue,
                                decoration: InputDecoration(
                                  hintText: isOnline ? null : '离线待发...',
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
              ),
            ),

            // 4. Full-screen macOS frosted glass drag-in overlay (desktop only)
            if (isDesktop && _isDraggingFiles)
              Positioned.fill(
                child: IgnorePointer(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: Container(
                      color: chatTheme.isDark ? const Color(0x991C1C1E) : Colors.white.withValues(alpha: 0.58),
                      alignment: Alignment.center,
                      child: ChatGlassContainer(
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: chatTheme.accentBlue.withValues(alpha: 0.75), width: 1.5),
                        boxShadow: chatTheme.floatingBarShadow,
                        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: chatTheme.accentBlue.withValues(alpha: chatTheme.isDark ? 0.24 : 0.14),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              alignment: Alignment.center,
                              child: Icon(LucideIcons.paperclip, size: 24, color: chatTheme.accentBlue),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              isSelf ? '松手即可保存到本地备忘' : '松手即可发送到 $peerTitle',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: chatTheme.primaryText,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '支持文件、文件夹及浏览器图片',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: chatTheme.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ).animate().fadeIn(duration: 150.ms, curve: Curves.easeOut),
              ),
          ],
        ),
      );

    if (!isDesktop) {
      return scaffold;
    }

    return DropTarget(
      onDragEntered: (_) {
        if (WindowsPasteChannel.instance.isDraggingOut) return;
        setState(() => _isDraggingFiles = true);
      },
      onDragExited: (_) {
        if (_isDraggingFiles) {
          setState(() => _isDraggingFiles = false);
        }
      },
      onDragDone: (details) async {
        if (_isDraggingFiles) {
          setState(() => _isDraggingFiles = false);
        }
        if (WindowsPasteChannel.instance.isDraggingOut) return;
        await _handleDroppedItems(details.files);
      },
      child: scaffold,
    );
  }
}

class _PeerAvatarBadge extends StatelessWidget {
  final bool isSelf;
  final DeviceType deviceType;
  final bool isOnline;
  final Color? accentOverride;

  const _PeerAvatarBadge({
    required this.isSelf,
    required this.deviceType,
    required this.isOnline,
    this.accentOverride,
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

    final accentColor = isSelf
        ? (accentOverride ?? chatTheme.accentBlue)
        : (isOnline ? chatTheme.onlineGreen : chatTheme.secondaryText);

    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: chatTheme.isDark ? 0.24 : 0.16),
        shape: BoxShape.circle,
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
  final double iconSize;
  final Color? iconColor;

  const _GlassCircleIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.iconSize = 22,
    this.iconColor,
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
            child: Icon(icon, size: iconSize, color: iconColor ?? chatTheme.accentBlue),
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

class _FilteredEmptyPlaceholder extends StatelessWidget {
  final ChatFilterTab selectedTab;
  final String query;
  final double topPadding;
  final double bottomPadding;
  final VoidCallback onReset;

  const _FilteredEmptyPlaceholder({
    required this.selectedTab,
    required this.query,
    required this.topPadding,
    required this.bottomPadding,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final trimmed = query.trim();
    final description = trimmed.isNotEmpty
        ? '在「${selectedTab.label}」下未找到包含 “$trimmed” 的消息'
        : '当前会话暂无「${selectedTab.label}」分类的消息';

    return Padding(
      padding: EdgeInsets.fromLTRB(32, topPadding + 24, 32, bottomPadding + 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: chatTheme.timestampText.withValues(alpha: chatTheme.isDark ? 0.18 : 0.10),
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.center,
              child: Icon(LucideIcons.search, size: 22, color: chatTheme.timestampText),
            ),
            const SizedBox(height: 12),
            Text(
              '没有匹配的消息',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: chatTheme.primaryText,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              description,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: chatTheme.secondaryText),
            ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: onReset,
              style: TextButton.styleFrom(
                foregroundColor: chatTheme.accentBlue,
                backgroundColor: chatTheme.accentBlue.withValues(alpha: chatTheme.isDark ? 0.16 : 0.10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              ),
              child: const Text('重置筛选', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
            ),
          ],
        ),
      ),
    );
  }
}
