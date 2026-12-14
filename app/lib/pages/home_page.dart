import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/config/chat_theme.dart';
import 'package:localsend_app/config/init.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/pages/chat_page.dart';
import 'package:localsend_app/pages/home_page_controller.dart';
import 'package:localsend_app/pages/tabs/settings_tab.dart';
import 'package:localsend_app/provider/chat/chat_appearance_provider.dart';
import 'package:localsend_app/provider/chat/chat_peers_provider.dart';
import 'package:localsend_app/provider/chat/clipboard_sync_provider.dart';
import 'package:localsend_app/provider/chat/offline_queue_provider.dart';
import 'package:localsend_app/provider/network/scan_facade.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_app/util/native/cross_file_converters.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/chat/chat_contacts_sidebar.dart';
import 'package:localsend_app/widget/chat/telegram_wallpaper.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/util/transfer_notification.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Kept for full backwards compatibility with CLI arguments, share intents, and existing tests.
enum HomeTab {
  receive(Icons.wifi),
  send(Icons.send),
  settings(Icons.settings)
  ;

  const HomeTab(this.icon);

  final IconData icon;

  String get label {
    switch (this) {
      case HomeTab.receive:
        return t.receiveTab.title;
      case HomeTab.send:
        return t.sendTab.title;
      case HomeTab.settings:
        return t.settingsTab.title;
    }
  }
}

/// Unified Telegram-style Contacts + Chat Master-Detail shell.
/// - Desktop (`>= 760px`): Left contacts sidebar + Right embedded `ChatPage`.
/// - Mobile (`< 760px`): Contacts list home; tapping a contact pushes full-screen `ChatPage`.
/// - Automatically triggers LAN discovery on startup and app resume, with zero Receive/Send tabs.
class HomePage extends StatefulWidget {
  final HomeTab initialTab;

  /// It is important for the initializing step
  /// because the first init clears the cache
  final bool appStart;

  const HomePage({
    required this.initialTab,
    required this.appStart,
    super.key,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with Refena, WidgetsBindingObserver {
  String? _selectedPeerFp;
  Device? _manualDevice;
  bool _dragAndDropIndicator = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    ensureRef((ref) async {
      ref.redux(homePageControllerProvider).dispatch(ChangeTabAction(widget.initialTab));
      await postInit(context, ref, widget.appStart);
      if (mounted) {
        unawaited(_refreshLanDiscovery());
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshLanDiscovery());
      try {
        if (ref.read(chatAppearanceProvider).backgroundKeepAlive) {
          TransferNotification.setKeepAlive(true);
        }
        ref.notifier(offlineQueueProvider).ensureRetryHeartbeat();
        if (checkPlatform([TargetPlatform.android])) {
          // Android 10+ allows reading clipboard immediately when foregrounded:
          // auto-sync newly copied text to paired online PCs.
          unawaited(
            Future<void>.delayed(const Duration(milliseconds: 220), () async {
              await ref.notifier(clipboardSyncProvider).syncLocalClipboardIfChanged();
            }),
          );
        }
      } catch (_) {}
    }
  }

  Future<void> _refreshLanDiscovery() async {
    try {
      await ref.global.dispatchAsync(StartSmartScan());
    } catch (_) {
      // Safe fallback when discovery providers are unavailable in isolated tests.
    }
  }

  void _openPeer({
    required bool isSplitView,
    required String peerFingerprint,
    Device? device,
  }) {
    final pendingFiles = ref.read(selectedSendingFilesProvider);
    if (isSplitView) {
      setState(() {
        _selectedPeerFp = peerFingerprint;
        _manualDevice = device;
      });
      return;
    }

    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatPage(
            peerFingerprint: peerFingerprint,
            initialDevice: device,
            initialFiles: pendingFiles,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Translations.of(context); // rebuild on locale change
    final vm = context.watch(homePageControllerProvider);
    final peers = ref.watch(chatPeersProvider);
    final pendingFiles = ref.watch(selectedSendingFilesProvider);
    final appearance = ref.watch(chatAppearanceProvider);
    final chatTheme = ChatThemeData.of(context);

    if (vm.currentTab == HomeTab.settings) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => vm.changeTab(HomeTab.receive),
          ),
          title: Text(t.settingsTab.title),
        ),
        body: const SettingsTab(),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isSplitView = constraints.maxWidth >= 760;
        final selectedEntry = _selectedPeerFp != null
            ? peers.firstWhereOrNull((p) => p.device.fingerprint == _selectedPeerFp)
            : null;
        final fallbackEntry = selectedEntry ?? (_manualDevice == null ? peers.firstOrNull : null);
        final effectivePeerFp = selectedEntry?.device.fingerprint ??
            (_manualDevice != null ? _selectedPeerFp : fallbackEntry?.device.fingerprint);
        final activeDevice = selectedEntry?.device ?? _manualDevice ?? fallbackEntry?.device;

        final sidebar = ChatContactsSidebar(
          selectedPeerFingerprint: isSplitView ? effectivePeerFp : null,
          floatingCard: isSplitView,
          onSelectPeer: (entry) => _openPeer(
            isSplitView: isSplitView,
            peerFingerprint: entry.device.fingerprint,
            device: entry.device,
          ),
          onConnectManualDevice: (device) => _openPeer(
            isSplitView: isSplitView,
            peerFingerprint: device.fingerprint,
            device: device,
          ),
          onDeletedPeer: (deletedFp) {
            if (_selectedPeerFp == deletedFp && mounted) {
              setState(() {
                _selectedPeerFp = null;
                _manualDevice = null;
              });
            }
          },
        );

        Widget content;
        if (isSplitView) {
          content = Scaffold(
            backgroundColor: chatTheme.isDark ? appearance.preset.darkCanvas : chatTheme.scaffoldBackground,
            body: Stack(
              children: [
                // Full-bleed Telegram wallpaper spanning the entire window (zero edge seams!)
                Positioned.fill(
                  child: TelegramWallpaper(
                    key: ValueKey('home-wp-${appearance.preset.id}-${appearance.customWallpaperPath ?? ''}'),
                    preset: appearance.preset,
                    isDark: chatTheme.isDark,
                    customWallpaperPath: appearance.customWallpaperPath,
                    patternOpacity: appearance.patternOpacity,
                  ),
                ),
                Row(
                  children: [
                    SizedBox(
                      width: 316,
                      child: sidebar,
                    ),
                    Expanded(
                      child: effectivePeerFp == null
                          ? Center(
                              child: ChatGlassContainer(
                                enableBlur: false,
                                borderRadius: BorderRadius.circular(20),
                                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '正在等待局域网设备上线',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: chatTheme.primaryText,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      '在手机或另一台设备打开 LocalSend 后，将自动出现在左侧列表',
                                      style: TextStyle(fontSize: 12.5, color: chatTheme.secondaryText),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ChatPage(
                              key: ValueKey('split-chat-$effectivePeerFp'),
                              peerFingerprint: effectivePeerFp,
                              initialDevice: activeDevice,
                              initialFiles: pendingFiles,
                              embedded: true,
                              showWallpaper: false,
                              onMergedToPeer: (mergedDevice) {
                                if (!mounted) return;
                                setState(() {
                                  _selectedPeerFp = mergedDevice.fingerprint;
                                  _manualDevice = mergedDevice;
                                });
                              },
                            ),
                    ),
                  ],
                ),
              ],
            ),
          );
        } else {
          content = Scaffold(
            body: sidebar,
          );
        }

        // Keep desktop file drop on mobile-width or sidebar areas seamless without interfering with ChatPage's own DropTarget.
        if (!checkPlatformIsDesktop() || isSplitView) {
          return content;
        }

        return DropTarget(
          onDragEntered: (_) => setState(() => _dragAndDropIndicator = true),
          onDragExited: (_) => setState(() => _dragAndDropIndicator = false),
          onDragDone: (event) async {
            setState(() => _dragAndDropIndicator = false);
            final droppedDirectories = event.files.where((file) => Directory(file.path).existsSync()).toList();
            final droppedFiles = event.files.where((file) => !Directory(file.path).existsSync()).toList();

            for (final directory in droppedDirectories) {
              await ref.redux(selectedSendingFilesProvider).dispatchAsync(AddDirectoryAction(directory.path));
            }
            if (droppedFiles.isNotEmpty) {
              await ref
                  .redux(selectedSendingFilesProvider)
                  .dispatchAsync(
                    AddFilesAction(
                      files: droppedFiles,
                      converter: CrossFileConverters.convertXFile,
                    ),
                  );
            }
          },
          child: Stack(
            children: [
              content,
              if (_dragAndDropIndicator)
                Positioned.fill(
                  child: Container(
                    color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.92),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.file_download, size: 84),
                        const SizedBox(height: 18),
                        Text(t.sendTab.placeItems, style: Theme.of(context).textTheme.titleLarge),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
