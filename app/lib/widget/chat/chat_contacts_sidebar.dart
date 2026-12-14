import 'dart:async';

import 'package:flutter/material.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/pages/chat_themes_page.dart';
import 'package:localsend_app/pages/receive_history_page.dart';
import 'package:localsend_app/pages/tabs/settings_tab.dart';
import 'package:localsend_app/provider/chat/chat_appearance_provider.dart';
import 'package:localsend_app/provider/chat/chat_peers_provider.dart';
import 'package:localsend_app/provider/chat/chat_provider.dart';
import 'package:localsend_app/provider/chat/clipboard_sync_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/util/chat_share_helper.dart';
import 'package:localsend_app/util/ip_helper.dart';
import 'package:localsend_app/widget/chat/desktop_smooth_scroll.dart';
import 'package:localsend_app/widget/dialogs/address_input_dialog.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Telegram-style Contacts / Sessions list used as the left sidebar on desktop
/// and as the main home screen on mobile (completely replacing the old Receive/Send tabs).
class ChatContactsSidebar extends StatefulWidget {
  final String? selectedPeerFingerprint;
  final ValueChanged<ChatPeerEntry> onSelectPeer;
  final ValueChanged<Device>? onConnectManualDevice;
  final ValueChanged<String>? onDeletedPeer;

  /// When `true` (desktop split-view), renders as an official Telegram Web A floating rounded card
  /// over the full-bleed wallpaper instead of a rigid flush column.
  final bool floatingCard;

  const ChatContactsSidebar({
    required this.selectedPeerFingerprint,
    required this.onSelectPeer,
    this.onConnectManualDevice,
    this.onDeletedPeer,
    this.floatingCard = false,
    super.key,
  });

  @override
  State<ChatContactsSidebar> createState() => _ChatContactsSidebarState();
}

class _ChatContactsSidebarState extends State<ChatContactsSidebar> with Refena {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _listController = ScrollController();
  bool _isScanning = false;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _listController.dispose();
    super.dispose();
  }

  void _onSearchChanged() => setState(() {});

  Future<void> _triggerManualScan() async {
    if (_isScanning) return;
    setState(() => _isScanning = true);
    try {
      await ref.global.dispatchAsync(StartSmartScan());
    } catch (_) {
      // Fallback: ignore if scan provider is unavailable in tests
    } finally {
      if (mounted) {
        await Future<void>.delayed(const Duration(milliseconds: 450));
        if (mounted) {
          setState(() => _isScanning = false);
        }
      }
    }
  }

  Future<void> _openAddressDialog() async {
    final device = await showDialog<Device?>(
      context: context,
      builder: (_) => const AddressInputDialog(),
    );
    if (device != null && mounted) {
      widget.onConnectManualDevice?.call(device);
    }
  }

  Future<void> _showPeerContextSheet(ChatPeerEntry entry) async {
    final chatTheme = ChatThemeData.of(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Container(
            decoration: BoxDecoration(
              color: chatTheme.cardBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: chatTheme.glassBorder, width: 0.6),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: chatTheme.primaryText),
                        ),
                      ),
                      Text(
                        entry.isOnline ? '在线' : '离线',
                        style: TextStyle(
                          fontSize: 12,
                          color: entry.isOnline ? chatTheme.onlineGreen : chatTheme.offlineAmber,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(LucideIcons.pencil, size: 18, color: chatTheme.primaryText),
                  title: Text('修改设备备注名', style: TextStyle(fontSize: 14, color: chatTheme.primaryText)),
                  onTap: () => Navigator.of(sheetCtx).pop('rename'),
                ),
                if (!entry.isOnline)
                  ListTile(
                    leading: Icon(LucideIcons.trash2, size: 18, color: chatTheme.failedRed),
                    title: Text('删除该离线设备及记录', style: TextStyle(fontSize: 14, color: chatTheme.failedRed)),
                    subtitle: Text(
                      '清理重装 App 残留的旧设备，不会删除本地原始文件',
                      style: TextStyle(fontSize: 11.5, color: chatTheme.secondaryText),
                    ),
                    onTap: () => Navigator.of(sheetCtx).pop('delete'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    if (!mounted || action == null) return;
    if (action == 'rename') {
      await showRenamePeerDialog(
        context,
        ref,
        device: entry.device,
        currentName: entry.displayName,
      );
    } else if (action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: chatTheme.cardBackground,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text('删除离线设备', style: TextStyle(color: chatTheme.primaryText, fontSize: 17, fontWeight: FontWeight.w600)),
          content: Text(
            '确定移除离线设备「${entry.displayName}」及其聊天/待发记录吗？（本地已保存的原始文件不会被删除）',
            style: TextStyle(color: chatTheme.secondaryText, fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text('取消', style: TextStyle(color: chatTheme.secondaryText)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: Text('删除', style: TextStyle(color: chatTheme.failedRed, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await ref.redux(chatProvider).dispatchAsync(DeleteOfflinePeerAction(entry.device.fingerprint));
        widget.onDeletedPeer?.call(entry.device.fingerprint);
      }
    }
  }

  Future<void> _syncClipboardNow() async {
    final count = await ref.notifier(clipboardSyncProvider).syncLocalClipboardIfChanged(force: true);
    if (!mounted) return;
    final msg = count > 0 ? '已将当前剪贴板同步至 $count 台在线设备' : '暂无可同步的剪贴板文本，或当前无在线设备';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xE622262E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          content: Text(msg, style: const TextStyle(color: Colors.white, fontSize: 13)),
          duration: const Duration(milliseconds: 1800),
        ),
      );
  }

  void _openSettingsPage() {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (ctx) => Scaffold(
            appBar: AppBar(
              title: const Text('设置'),
              centerTitle: false,
            ),
            body: const SettingsTab(),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final isDark = chatTheme.isDark;
    final appearance = ref.watch(chatAppearanceProvider);
    final accent = appearance.preset.accentColor(isDark);
    final sentGradient = appearance.preset.sentBubbleColors(isDark);
    final peers = ref.watch(chatPeersProvider);
    final settings = ref.watch(settingsProvider);
    final localIps = ref.watch(localIpProvider).localIps;
    final pendingFiles = ref.watch(selectedSendingFilesProvider);

    final query = _searchController.text.trim().toLowerCase();
    final filteredPeers = query.isEmpty
        ? peers
        : peers.where((entry) {
            if (entry.displayName.toLowerCase().contains(query)) return true;
            if ((entry.device.deviceModel ?? '').toLowerCase().contains(query)) return true;
            if ((entry.device.ip ?? '').toLowerCase().contains(query)) return true;
            final lastText = _previewTextForMessage(entry.lastMessage).toLowerCase();
            return lastText.contains(query);
          }).toList(growable: false);

    final primaryIp = localIps.firstOrNull;
    final ipTag = primaryIp != null ? '#${primaryIp.visualId}' : null;
    final silentLabel = switch (appearance.silentReceiveMode) {
      ChatSilentReceiveMode.all => '静默直收',
      ChatSilentReceiveMode.favoritesOnly => '收藏直收',
      ChatSilentReceiveMode.askEveryTime => '弹窗确认',
    };

    final sidebarBg = widget.floatingCard
        ? (isDark ? const Color(0xEB15171D) : const Color(0xF0FFFFFF))
        : (isDark ? const Color(0xFF141820) : const Color(0xFFF6F7FA));
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final topPadding = widget.floatingCard ? 0.0 : topInset;

    return Container(
      margin: widget.floatingCard ? EdgeInsets.fromLTRB(12, topInset + 8, 0, 12) : EdgeInsets.zero,
      decoration: widget.floatingCard
          ? BoxDecoration(
              color: sidebarBg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isDark ? Colors.white.withValues(alpha: 0.11) : Colors.black.withValues(alpha: 0.08),
                width: 0.7,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.48 : 0.12),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            )
          : BoxDecoration(color: sidebarBg),
      clipBehavior: widget.floatingCard ? Clip.antiAlias : Clip.none,
      child: Column(
        children: [
          // Top Telegram-style self identity + quick controls header
          Padding(
            padding: EdgeInsets.fromLTRB(14, topPadding + 10, 10, 8),
            child: Row(
              children: [
                // Own online badge + alias + #IP
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: sentGradient,
                    ),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Icon(LucideIcons.send, size: 17, color: Colors.white),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              settings.alias,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: chatTheme.primaryText,
                                height: 1.15,
                              ),
                            ),
                          ),
                          if (ipTag != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: isDark ? 0.22 : 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                ipTag,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: accent,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: chatTheme.onlineGreen,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              '本机在线 · $silentLabel',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: chatTheme.secondaryText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _SidebarIconButton(
                  icon: LucideIcons.refreshCw,
                  tooltip: '扫描局域网设备',
                  spinning: _isScanning,
                  onTap: () => unawaited(_triggerManualScan()),
                ),
                PopupMenuButton<String>(
                  tooltip: '更多功能',
                  color: chatTheme.cardBackground,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: chatTheme.cardBorder, width: 0.6),
                  ),
                  onSelected: (value) {
                    if (value == 'sync_clipboard') {
                      unawaited(_syncClipboardNow());
                    } else if (value == 'toggle_clipboard_sync') {
                      unawaited(
                        ref.redux(chatAppearanceProvider).dispatchAsync(
                          SetClipboardSyncAction(!appearance.clipboardSyncEnabled),
                        ),
                      );
                    } else if (value == 'ip') {
                      unawaited(_openAddressDialog());
                    } else if (value == 'history') {
                      unawaited(
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => const ReceiveHistoryPage()),
                        ),
                      );
                    } else if (value == 'themes') {
                      unawaited(
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => const ChatThemesPage()),
                        ),
                      );
                    } else if (value == 'settings') {
                      _openSettingsPage();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem<String>(
                      value: 'sync_clipboard',
                      child: Row(
                        children: [
                          Icon(LucideIcons.clipboardCopy, size: 15, color: accent),
                          const SizedBox(width: 10),
                          Text('同步剪贴板到在线设备', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'toggle_clipboard_sync',
                      child: Row(
                        children: [
                          Icon(
                            appearance.clipboardSyncEnabled ? LucideIcons.check : LucideIcons.clipboardX,
                            size: 15,
                            color: appearance.clipboardSyncEnabled ? chatTheme.onlineGreen : chatTheme.secondaryText,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            appearance.clipboardSyncEnabled ? '剪贴板互通：已开启' : '剪贴板互通：已关闭',
                            style: TextStyle(fontSize: 13, color: chatTheme.primaryText),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    PopupMenuItem<String>(
                      value: 'ip',
                      child: Row(
                        children: [
                          Icon(LucideIcons.globe, size: 15, color: chatTheme.primaryText),
                          const SizedBox(width: 10),
                          Text('通过 IP 连接设备', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'themes',
                      child: Row(
                        children: [
                          Icon(LucideIcons.palette, size: 15, color: accent),
                          const SizedBox(width: 10),
                          Text('浏览主题与壁纸', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'history',
                      child: Row(
                        children: [
                          Icon(LucideIcons.history, size: 15, color: chatTheme.primaryText),
                          const SizedBox(width: 10),
                          Text('原始接收日志', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'settings',
                      child: Row(
                        children: [
                          Icon(LucideIcons.settings, size: 15, color: chatTheme.primaryText),
                          const SizedBox(width: 10),
                          Text('通用设置', style: TextStyle(fontSize: 13, color: chatTheme.primaryText)),
                        ],
                      ),
                    ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(7),
                    child: Icon(LucideIcons.ellipsisVertical, size: 18, color: chatTheme.primaryText),
                  ),
                ),
              ],
            ),
          ),

          // Telegram pill search input
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.07) : Colors.black.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  Icon(LucideIcons.search, size: 15, color: chatTheme.timestampText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      style: TextStyle(fontSize: 13.5, color: chatTheme.primaryText),
                      cursorColor: accent,
                      decoration: InputDecoration(
                        hintText: '搜索设备或聊天内容...',
                        hintStyle: TextStyle(fontSize: 13.5, color: chatTheme.timestampText),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                    ),
                  ),
                  if (_searchController.text.isNotEmpty)
                    GestureDetector(
                      onTap: () => _searchController.clear(),
                      child: Icon(LucideIcons.x, size: 14, color: chatTheme.secondaryText),
                    ),
                ],
              ),
            ),
          ),

          // External shared files banner (e.g. shared from Android gallery or desktop drag)
          if (pendingFiles.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: accent.withValues(alpha: 0.35), width: 0.7),
                ),
                child: Row(
                  children: [
                    Icon(LucideIcons.paperclip, size: 15, color: accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '已选 ${pendingFiles.length} 个文件 · 点击下方设备发送',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: chatTheme.primaryText),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => ref.redux(selectedSendingFilesProvider).dispatch(ClearSelectionAction()),
                      child: Icon(LucideIcons.x, size: 15, color: chatTheme.secondaryText),
                    ),
                  ],
                ),
              ),
            ),

          // Unified contacts / sessions list
          Expanded(
            child: DesktopSmoothScroll(
              controller: _listController,
              reverse: false,
              child: ListView.builder(
                controller: _listController,
                physics: platformChatScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(8, 2, 8, 16),
                itemCount: filteredPeers.length,
                itemBuilder: (context, index) {
                  final entry = filteredPeers[index];
                  final isSelected = widget.selectedPeerFingerprint == entry.device.fingerprint;
                  return _TelegramContactRow(
                    entry: entry,
                    isSelected: isSelected,
                    accentColor: accent,
                    sentGradient: sentGradient,
                    onTap: () => widget.onSelectPeer(entry),
                    onContextAction: entry.isSelf
                        ? null
                        : () => unawaited(_showPeerContextSheet(entry)),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TelegramContactRow extends StatelessWidget {
  final ChatPeerEntry entry;
  final bool isSelected;
  final Color accentColor;
  final List<Color> sentGradient;
  final VoidCallback onTap;
  final VoidCallback? onContextAction;

  const _TelegramContactRow({
    required this.entry,
    required this.isSelected,
    required this.accentColor,
    required this.sentGradient,
    required this.onTap,
    this.onContextAction,
  });

  @override
  Widget build(BuildContext context) {
    final chatTheme = ChatThemeData.of(context);
    final isDark = chatTheme.isDark;

    final String subtitleText;
    if (entry.pendingOfflineCount > 0 && !entry.isOnline) {
      subtitleText = '待发 ${entry.pendingOfflineCount} 条 · 上线后自动发送';
    } else if (entry.lastMessage != null) {
      subtitleText = _previewTextForMessage(entry.lastMessage);
    } else if (entry.isSelf) {
      subtitleText = '本地个人备忘 · 离线可用';
    } else if (entry.isOnline) {
      final ip = entry.device.ip;
      subtitleText = (ip != null && ip.isNotEmpty) ? '在线 · $ip' : '局域网在线 · 点击聊天';
    } else {
      subtitleText = '离线设备 · 支持离线待发';
    }

    final timeStr = entry.lastMessage != null ? _formatContactTime(entry.lastMessage!.timestamp.toLocal()) : '';
    final rowBg = isSelected
        ? (isDark ? accentColor.withValues(alpha: 0.24) : accentColor.withValues(alpha: 0.13))
        : Colors.transparent;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: rowBg,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onContextAction,
          onSecondaryTap: onContextAction,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: [
                // Circular Telegram Avatar + online/offline status dot
                SizedBox(
                  width: 48,
                  height: 48,
                  child: Stack(
                    children: [
                      _ContactAvatar(
                        entry: entry,
                        sentGradient: sentGradient,
                      ),
                      if (!entry.isSelf)
                        Positioned(
                          right: 1,
                          bottom: 1,
                          child: Container(
                            width: 13,
                            height: 13,
                            decoration: BoxDecoration(
                              color: entry.isOnline ? chatTheme.onlineGreen : chatTheme.offlineAmber,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isDark ? const Color(0xFF141820) : const Color(0xFFF6F7FA),
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 11),
                // Name + Last message preview
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          if (entry.isSelf) ...[
                            Icon(LucideIcons.pin, size: 12, color: accentColor),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              entry.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: chatTheme.primaryText,
                                height: 1.2,
                              ),
                            ),
                          ),
                          if (timeStr.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Text(
                              timeStr,
                              style: TextStyle(
                                fontSize: 11,
                                color: entry.unreadCount > 0 ? accentColor : chatTheme.timestampText,
                                fontWeight: entry.unreadCount > 0 ? FontWeight.w600 : FontWeight.w400,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              subtitleText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: entry.pendingOfflineCount > 0 && !entry.isOnline
                                    ? chatTheme.offlineAmber
                                    : chatTheme.secondaryText,
                                height: 1.2,
                              ),
                            ),
                          ),
                          if (entry.unreadCount > 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: accentColor,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                entry.unreadCount > 99 ? '99+' : '${entry.unreadCount}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ] else if (entry.pendingOfflineCount > 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: chatTheme.offlineAmber.withValues(alpha: isDark ? 0.22 : 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${entry.pendingOfflineCount}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: chatTheme.offlineAmber,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ContactAvatar extends StatelessWidget {
  final ChatPeerEntry entry;
  final List<Color> sentGradient;

  const _ContactAvatar({
    required this.entry,
    required this.sentGradient,
  });

  @override
  Widget build(BuildContext context) {
    if (entry.isSelf) {
      return Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: sentGradient,
          ),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: const Icon(LucideIcons.bookmark, size: 21, color: Colors.white),
      );
    }

    final icon = switch (entry.device.deviceType) {
      DeviceType.mobile => LucideIcons.smartphone,
      DeviceType.desktop => LucideIcons.laptop,
      DeviceType.web => LucideIcons.globe,
      DeviceType.headless || DeviceType.server => LucideIcons.monitor,
    };

    final palette = _avatarPaletteFor(entry.device.fingerprint, isOnline: entry.isOnline);
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette,
        ),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 21, color: Colors.white),
    );
  }
}

List<Color> _avatarPaletteFor(String key, {required bool isOnline}) {
  if (!isOnline) {
    return const [Color(0xFF5A6270), Color(0xFF3E4550)];
  }
  const palettes = [
    [Color(0xFF4BA3F7), Color(0xFF2B7CE9)],
    [Color(0xFF56C271), Color(0xFF2EA04E)],
    [Color(0xFF9B6BFF), Color(0xFF6B4FE0)],
    [Color(0xFFFF8F4C), Color(0xFFE8632C)],
    [Color(0xFF42C4C4), Color(0xFF2294A8)],
    [Color(0xFFEA679B), Color(0xFFC7467B)],
  ];
  final hash = key.codeUnits.fold<int>(0, (acc, c) => (acc * 31 + c) & 0x7fffffff);
  return palettes[hash % palettes.length];
}

class _SidebarIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool spinning;

  const _SidebarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.spinning = false,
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
          onTap: onTap,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Center(
              child: spinning
                  ? SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2, color: chatTheme.accentBlue),
                    )
                  : Icon(icon, size: 17, color: chatTheme.primaryText),
            ),
          ),
        ),
      ),
    );
  }
}

String _previewTextForMessage(ChatMessage? msg) {
  if (msg == null) return '';
  return switch (msg.type) {
    ChatMessageType.text => msg.textContent.replaceAll('\n', ' '),
    ChatMessageType.link => '[链接] ${msg.linkMeta?.title ?? msg.textContent}',
    ChatMessageType.image => '[图片] ${msg.fileName ?? ''}'.trim(),
    ChatMessageType.imageGroup => '[${msg.content.length} 张图片]',
    ChatMessageType.file => '[文件] ${msg.fileName ?? ''}'.trim(),
  };
}

String _formatContactTime(DateTime localTime) {
  final now = DateTime.now();
  final todayStart = DateTime(now.year, now.month, now.day);
  final msgDayStart = DateTime(localTime.year, localTime.month, localTime.day);
  final dayDiff = todayStart.difference(msgDayStart).inDays;
  final hh = localTime.hour.toString().padLeft(2, '0');
  final mm = localTime.minute.toString().padLeft(2, '0');

  if (dayDiff == 0) {
    return '$hh:$mm';
  }
  if (dayDiff == 1) {
    return '昨天';
  }
  return '${localTime.month}/${localTime.day}';
}
