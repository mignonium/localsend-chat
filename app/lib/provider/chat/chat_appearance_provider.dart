import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:localsend_app/config/telegram_themes.dart';
import 'package:localsend_app/provider/chat/chat_storage_repository.dart';
import 'package:localsend_isolates/util/transfer_notification.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// Controls how incoming LAN messages/files are accepted in chat mode.
enum ChatSilentReceiveMode {
  /// Personal mode (default): silently receive all texts, images, and files directly into chat with zero popups.
  all('all', '全部静默直收（个人自用推荐）'),

  /// Only favorite/renamed devices receive silently; unknown devices show confirmation.
  favoritesOnly('favorites_only', '仅常用设备静默直收'),

  /// Classic LocalSend confirmation dialog for every transfer.
  askEveryTime('ask_every_time', '每次弹窗确认（原版模式）')
  ;

  final String wireValue;
  final String label;

  const ChatSilentReceiveMode(this.wireValue, this.label);

  static ChatSilentReceiveMode fromWire(String? value) {
    return ChatSilentReceiveMode.values.firstWhereOrNull((e) => e.wireValue == value || e.name == value) ?? ChatSilentReceiveMode.all;
  }
}

/// Persistent visual & chat-behavior preferences (Telegram theme, wallpaper, opacity, silent receive).
class ChatAppearanceState {
  final String themeId;
  final String? customWallpaperPath;
  final double patternOpacity;
  final ChatSilentReceiveMode silentReceiveMode;
  final bool backgroundKeepAlive;
  final bool clipboardSyncEnabled;

  const ChatAppearanceState({
    this.themeId = defaultTelegramThemeId,
    this.customWallpaperPath,
    this.patternOpacity = 0.20,
    this.silentReceiveMode = ChatSilentReceiveMode.all,
    this.backgroundKeepAlive = true,
    this.clipboardSyncEnabled = true,
  });

  TelegramThemePreset get preset => resolveTelegramTheme(themeId);

  bool get hasValidCustomWallpaper {
    final path = customWallpaperPath;
    if (path == null || path.isEmpty) return false;
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  ChatAppearanceState copyWith({
    String? themeId,
    String? customWallpaperPath,
    bool clearCustomWallpaper = false,
    double? patternOpacity,
    ChatSilentReceiveMode? silentReceiveMode,
    bool? backgroundKeepAlive,
    bool? clipboardSyncEnabled,
  }) {
    return ChatAppearanceState(
      themeId: themeId ?? this.themeId,
      customWallpaperPath: clearCustomWallpaper ? null : (customWallpaperPath ?? this.customWallpaperPath),
      patternOpacity: patternOpacity ?? this.patternOpacity,
      silentReceiveMode: silentReceiveMode ?? this.silentReceiveMode,
      backgroundKeepAlive: backgroundKeepAlive ?? this.backgroundKeepAlive,
      clipboardSyncEnabled: clipboardSyncEnabled ?? this.clipboardSyncEnabled,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'themeId': themeId,
      if (customWallpaperPath != null) 'customWallpaperPath': customWallpaperPath,
      'patternOpacity': patternOpacity,
      'silentReceiveMode': silentReceiveMode.wireValue,
      'backgroundKeepAlive': backgroundKeepAlive,
      'clipboardSyncEnabled': clipboardSyncEnabled,
    };
  }

  factory ChatAppearanceState.fromJson(Map<String, dynamic> json) {
    return ChatAppearanceState(
      themeId: json['themeId'] as String? ?? defaultTelegramThemeId,
      customWallpaperPath: json['customWallpaperPath'] as String?,
      patternOpacity: ((json['patternOpacity'] as num?)?.toDouble() ?? 0.20).clamp(0.05, 0.45),
      silentReceiveMode: ChatSilentReceiveMode.fromWire(json['silentReceiveMode'] as String?),
      backgroundKeepAlive: json['backgroundKeepAlive'] as bool? ?? true,
      clipboardSyncEnabled: json['clipboardSyncEnabled'] as bool? ?? true,
    );
  }
}

final chatAppearanceProvider = ReduxProvider<ChatAppearanceService, ChatAppearanceState>((ref) {
  return ChatAppearanceService(ref.read(chatStorageRepositoryProvider));
});

class ChatAppearanceService extends ReduxNotifier<ChatAppearanceState> {
  final ChatStorageRepository _repository;

  ChatAppearanceService(this._repository);

  @override
  ChatAppearanceState init() => const ChatAppearanceState();
}

class LoadChatAppearanceAction extends AsyncReduxAction<ChatAppearanceService, ChatAppearanceState> {
  @override
  Future<ChatAppearanceState> reduce() async {
    final raw = await notifier._repository.loadAppearanceJson();
    if (raw == null || raw.isEmpty) {
      return state;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return ChatAppearanceState.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return state;
  }
}

class SelectTelegramThemeAction extends AsyncReduxAction<ChatAppearanceService, ChatAppearanceState> {
  final String themeId;
  final bool clearCustomWallpaper;

  SelectTelegramThemeAction(this.themeId, {this.clearCustomWallpaper = true});

  @override
  Future<ChatAppearanceState> reduce() async {
    final next = state.copyWith(
      themeId: themeId,
      clearCustomWallpaper: clearCustomWallpaper,
    );
    await notifier._repository.saveAppearanceJson(jsonEncode(next.toJson()));
    return next;
  }
}

class SetCustomWallpaperAction extends AsyncReduxAction<ChatAppearanceService, ChatAppearanceState> {
  final String? imagePath;

  SetCustomWallpaperAction(this.imagePath);

  @override
  Future<ChatAppearanceState> reduce() async {
    final next = imagePath == null || imagePath!.isEmpty
        ? state.copyWith(clearCustomWallpaper: true)
        : state.copyWith(customWallpaperPath: imagePath);
    await notifier._repository.saveAppearanceJson(jsonEncode(next.toJson()));
    return next;
  }
}

class SetPatternOpacityAction extends AsyncReduxAction<ChatAppearanceService, ChatAppearanceState> {
  final double opacity;

  SetPatternOpacityAction(this.opacity);

  @override
  Future<ChatAppearanceState> reduce() async {
    final next = state.copyWith(patternOpacity: opacity.clamp(0.05, 0.45));
    await notifier._repository.saveAppearanceJson(jsonEncode(next.toJson()));
    return next;
  }
}

class SetSilentReceiveModeAction extends AsyncReduxAction<ChatAppearanceService, ChatAppearanceState> {
  final ChatSilentReceiveMode mode;

  SetSilentReceiveModeAction(this.mode);

  @override
  Future<ChatAppearanceState> reduce() async {
    final next = state.copyWith(silentReceiveMode: mode);
    await notifier._repository.saveAppearanceJson(jsonEncode(next.toJson()));
    return next;
  }
}

class SetBackgroundKeepAliveAction extends AsyncReduxAction<ChatAppearanceService, ChatAppearanceState> {
  final bool enabled;

  SetBackgroundKeepAliveAction(this.enabled);

  @override
  Future<ChatAppearanceState> reduce() async {
    final next = state.copyWith(backgroundKeepAlive: enabled);
    await notifier._repository.saveAppearanceJson(jsonEncode(next.toJson()));
    TransferNotification.setKeepAlive(enabled);
    return next;
  }
}

class SetClipboardSyncAction extends AsyncReduxAction<ChatAppearanceService, ChatAppearanceState> {
  final bool enabled;

  SetClipboardSyncAction(this.enabled);

  @override
  Future<ChatAppearanceState> reduce() async {
    final next = state.copyWith(clipboardSyncEnabled: enabled);
    await notifier._repository.saveAppearanceJson(jsonEncode(next.toJson()));
    return next;
  }
}
