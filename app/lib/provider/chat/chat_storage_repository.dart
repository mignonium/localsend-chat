import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:localsend_app/model/chat/chat_message.dart';
import 'package:localsend_app/model/chat/chat_peer_info.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

final _logger = Logger('ChatStorageRepository');

/// Refena provider holding the initialized [ChatStorageRepository].
/// Defaults to an in-memory instance so isolated unit tests continue to work
/// without needing to override the storage provider.
final chatStorageRepositoryProvider = Provider<ChatStorageRepository>((ref) {
  return ChatStorageRepository.inMemory();
});

/// Snapshot loaded from disk on startup.
class ChatStorageSnapshot {
  final Map<String, List<ChatMessage>> messagesByPeer;
  final Map<String, ChatPeerInfo> peers;

  const ChatStorageSnapshot({
    required this.messagesByPeer,
    required this.peers,
  });
}

/// Lightweight cross-platform persistent store grouped by `peerFingerprint`.
///
/// Layout under `<baseDir>/chat_history/`:
/// - `peers.json`: metadata for every historical peer
/// - `sessions/<key>.json`: chronological list of [ChatMessage] for one `peerFingerprint`
class ChatStorageRepository {
  final Directory? _rootDir;
  final bool _isInMemory;
  final Map<String, Future<void>> _writeQueues = {};

  ChatStorageRepository._({
    required Directory? rootDir,
    required bool isInMemory,
  }) : _rootDir = rootDir,
       _isInMemory = isInMemory;

  /// Creates an in-memory no-op repository (for tests or fallback).
  factory ChatStorageRepository.inMemory() {
    return ChatStorageRepository._(rootDir: null, isInMemory: true);
  }

  /// Creates a disk-backed repository rooted at [directory] (useful for tests & portable mode).
  factory ChatStorageRepository.atDirectory(Directory directory) {
    return ChatStorageRepository._(rootDir: directory, isInMemory: false);
  }

  /// Initializes the repository under the platform's application support directory
  /// (or alongside the executable when running in Windows/desktop portable mode).
  static Future<ChatStorageRepository> initialize({bool portableMode = false}) async {
    try {
      Directory baseDir;
      if (portableMode) {
        final exePath = Platform.resolvedExecutable;
        baseDir = exePath.isNotEmpty ? File(exePath).parent : Directory.current;
      } else {
        baseDir = await getApplicationSupportDirectory();
      }
      final rootDir = Directory(p.join(baseDir.path, 'chat_history'));
      final sessionsDir = Directory(p.join(rootDir.path, 'sessions'));
      await sessionsDir.create(recursive: true);
      return ChatStorageRepository._(rootDir: rootDir, isInMemory: false);
    } catch (e, st) {
      _logger.warning('Failed to initialize disk chat storage; falling back to memory', e, st);
      return ChatStorageRepository.inMemory();
    }
  }

  Directory get _sessionsDir => Directory(p.join(_rootDir!.path, 'sessions'));
  File get _peersFile => File(p.join(_rootDir!.path, 'peers.json'));
  File get _appearanceFile => File(p.join(_rootDir!.path, 'appearance.json'));

  /// Generates a filesystem-safe deterministic filename for any [peerFingerprint].
  String _sessionFileName(String peerFingerprint) {
    final safe = peerFingerprint.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (safe.isNotEmpty && safe.length <= 48 && safe == peerFingerprint) {
      return '$safe.json';
    }
    final digest = sha256.convert(utf8.encode(peerFingerprint)).toString().substring(0, 24);
    final prefix = safe.isEmpty ? 'peer' : safe.substring(0, safe.length > 16 ? 16 : safe.length);
    return '${prefix}_$digest.json';
  }

  File _sessionFile(String peerFingerprint) {
    return File(p.join(_sessionsDir.path, _sessionFileName(peerFingerprint)));
  }

  /// Loads all persisted peers and message lists grouped by `peerFingerprint`.
  Future<ChatStorageSnapshot> loadAll() async {
    if (_isInMemory || _rootDir == null) {
      return const ChatStorageSnapshot(messagesByPeer: {}, peers: {});
    }

    final peers = <String, ChatPeerInfo>{};
    final messagesByPeer = <String, List<ChatMessage>>{};

    try {
      if (await _peersFile.exists()) {
        final raw = await _peersFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final peer = ChatPeerInfo.fromJson(Map<String, dynamic>.from(item));
              if (peer.peerFingerprint.isNotEmpty) {
                peers[peer.peerFingerprint] = peer;
              }
            }
          }
        }
      }
    } catch (e, st) {
      _logger.warning('Failed to read chat peers file', e, st);
    }

    try {
      if (await _sessionsDir.exists()) {
        await for (final entity in _sessionsDir.list()) {
          if (entity is! File || !entity.path.endsWith('.json')) {
            continue;
          }
          try {
            final raw = await entity.readAsString();
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              final peerFp = decoded['peerFingerprint'] as String?;
              final listRaw = decoded['messages'];
              if (peerFp != null && peerFp.isNotEmpty && listRaw is List) {
                final list = listRaw
                    .whereType<Map>()
                    .map((m) => ChatMessage.fromJson(Map<String, dynamic>.from(m)))
                    .toList()
                  ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
                messagesByPeer[peerFp] = List<ChatMessage>.unmodifiable(list);
              }
            } else if (decoded is List) {
              final list = decoded
                  .whereType<Map>()
                  .map((m) => ChatMessage.fromJson(Map<String, dynamic>.from(m)))
                  .toList()
                ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
              if (list.isNotEmpty) {
                final peerFp = list.first.peerFingerprint;
                messagesByPeer[peerFp] = List<ChatMessage>.unmodifiable(list);
              }
            }
          } catch (e) {
            _logger.warning('Skipping corrupted chat session file ${entity.path}', e);
          }
        }
      }
    } catch (e, st) {
      _logger.warning('Failed to scan chat sessions directory', e, st);
    }

    return ChatStorageSnapshot(
      messagesByPeer: messagesByPeer,
      peers: peers,
    );
  }

  /// Persists the message list for a single [peerFingerprint].
  Future<void> savePeerMessages(String peerFingerprint, List<ChatMessage> messages) {
    if (_isInMemory || _rootDir == null) {
      return Future.value();
    }
    return _enqueueWrite('session:$peerFingerprint', () async {
      await _sessionsDir.create(recursive: true);
      final file = _sessionFile(peerFingerprint);
      final payload = jsonEncode({
        'peerFingerprint': peerFingerprint,
        'messages': messages.map((m) => m.toJson()).toList(),
      });
      await _atomicWrite(file, payload);
    });
  }

  /// Deletes the persisted session file for [peerFingerprint].
  Future<void> deletePeerMessages(String peerFingerprint) {
    if (_isInMemory || _rootDir == null) {
      return Future.value();
    }
    return _enqueueWrite('session:$peerFingerprint', () async {
      final file = _sessionFile(peerFingerprint);
      if (await file.exists()) {
        await file.delete();
      }
    });
  }

  /// Persists the historical peers index.
  Future<void> savePeers(Map<String, ChatPeerInfo> peers) {
    final rootDir = _rootDir;
    if (_isInMemory || rootDir == null) {
      return Future.value();
    }
    return _enqueueWrite('peers', () async {
      await rootDir.create(recursive: true);
      final payload = jsonEncode(peers.values.map((p) => p.toJson()).toList());
      await _atomicWrite(_peersFile, payload);
    });
  }

  /// Loads persisted appearance/wallpaper JSON, or null if absent.
  Future<String?> loadAppearanceJson() async {
    final rootDir = _rootDir;
    if (_isInMemory || rootDir == null) {
      return null;
    }
    try {
      if (await _appearanceFile.exists()) {
        return await _appearanceFile.readAsString();
      }
    } catch (e) {
      _logger.warning('Failed to read chat appearance settings', e);
    }
    return null;
  }

  /// Saves appearance/wallpaper JSON atomically.
  Future<void> saveAppearanceJson(String jsonContent) {
    final rootDir = _rootDir;
    if (_isInMemory || rootDir == null) {
      return Future.value();
    }
    return _enqueueWrite('appearance', () async {
      await rootDir.create(recursive: true);
      await _atomicWrite(_appearanceFile, jsonContent);
    });
  }

  Future<void> _enqueueWrite(String key, Future<void> Function() task) {
    final prev = _writeQueues[key] ?? Future.value();
    final next = prev.catchError((_) {}).then((_) => task());
    _writeQueues[key] = next;
    return next;
  }

  Future<void> _atomicWrite(File target, String contents) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(contents, flush: true);
    try {
      if (Platform.isWindows && await target.exists()) {
        await target.delete();
      }
      await tmp.rename(target.path);
    } catch (_) {
      // Fallback when rename across locks fails.
      await target.writeAsString(contents, flush: true);
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
    }
  }
}
