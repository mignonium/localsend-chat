import 'package:collection/collection.dart';
import 'package:localsend_isolates/constants.dart';
import 'package:localsend_isolates/model/device.dart';

/// Persisted metadata of a historical peer so offline devices remain addressable
/// for viewing chat history and queuing offline messages.
class ChatPeerInfo {
  final String peerFingerprint;
  final String alias;
  final String? deviceModel;
  final DeviceType deviceType;
  final String? lastIp;
  final int lastPort;
  final bool lastHttps;
  final String version;
  final DateTime? lastSeenAt;
  final DateTime? lastMessageAt;

  const ChatPeerInfo({
    required this.peerFingerprint,
    required this.alias,
    this.deviceModel,
    this.deviceType = DeviceType.desktop,
    this.lastIp,
    this.lastPort = defaultPort,
    this.lastHttps = true,
    this.version = protocolVersion,
    this.lastSeenAt,
    this.lastMessageAt,
  });

  factory ChatPeerInfo.fromDevice(
    Device device, {
    DateTime? lastSeenAt,
    DateTime? lastMessageAt,
  }) {
    return ChatPeerInfo(
      peerFingerprint: device.fingerprint,
      alias: device.alias,
      deviceModel: device.deviceModel,
      deviceType: device.deviceType,
      lastIp: device.ip,
      lastPort: device.port > 0 ? device.port : defaultPort,
      lastHttps: device.https,
      version: device.version.isNotEmpty ? device.version : protocolVersion,
      lastSeenAt: lastSeenAt ?? DateTime.now().toUtc(),
      lastMessageAt: lastMessageAt,
    );
  }

  Device toDevice() {
    return Device(
      signalingId: null,
      ip: lastIp,
      version: version,
      port: lastPort,
      https: lastHttps,
      fingerprint: peerFingerprint,
      alias: alias,
      deviceModel: deviceModel,
      deviceType: deviceType,
      download: false,
      channels: const [],
    );
  }

  ChatPeerInfo copyWith({
    String? peerFingerprint,
    String? alias,
    String? deviceModel,
    DeviceType? deviceType,
    String? lastIp,
    int? lastPort,
    bool? lastHttps,
    String? version,
    DateTime? lastSeenAt,
    DateTime? lastMessageAt,
  }) {
    return ChatPeerInfo(
      peerFingerprint: peerFingerprint ?? this.peerFingerprint,
      alias: alias ?? this.alias,
      deviceModel: deviceModel ?? this.deviceModel,
      deviceType: deviceType ?? this.deviceType,
      lastIp: lastIp ?? this.lastIp,
      lastPort: lastPort ?? this.lastPort,
      lastHttps: lastHttps ?? this.lastHttps,
      version: version ?? this.version,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'peerFingerprint': peerFingerprint,
      'alias': alias,
      if (deviceModel != null) 'deviceModel': deviceModel,
      'deviceType': deviceType.name,
      if (lastIp != null) 'lastIp': lastIp,
      'lastPort': lastPort,
      'lastHttps': lastHttps,
      'version': version,
      if (lastSeenAt != null) 'lastSeenAt': lastSeenAt!.toUtc().toIso8601String(),
      if (lastMessageAt != null) 'lastMessageAt': lastMessageAt!.toUtc().toIso8601String(),
    };
  }

  factory ChatPeerInfo.fromJson(Map<String, dynamic> json) {
    final deviceTypeName = json['deviceType'] as String?;
    final lastSeenRaw = json['lastSeenAt'];
    final lastMsgRaw = json['lastMessageAt'];
    return ChatPeerInfo(
      peerFingerprint: json['peerFingerprint'] as String? ?? '',
      alias: json['alias'] as String? ?? '',
      deviceModel: json['deviceModel'] as String?,
      deviceType: DeviceType.values.firstWhereOrNull((e) => e.name == deviceTypeName) ?? DeviceType.desktop,
      lastIp: json['lastIp'] as String?,
      lastPort: (json['lastPort'] as num?)?.toInt() ?? defaultPort,
      lastHttps: json['lastHttps'] != false,
      version: json['version'] as String? ?? protocolVersion,
      lastSeenAt: lastSeenRaw is String ? DateTime.tryParse(lastSeenRaw)?.toUtc() : null,
      lastMessageAt: lastMsgRaw is String ? DateTime.tryParse(lastMsgRaw)?.toUtc() : null,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChatPeerInfo &&
        other.peerFingerprint == peerFingerprint &&
        other.alias == alias &&
        other.deviceModel == deviceModel &&
        other.deviceType == deviceType &&
        other.lastIp == lastIp &&
        other.lastPort == lastPort &&
        other.lastHttps == lastHttps &&
        other.version == version &&
        other.lastSeenAt == lastSeenAt &&
        other.lastMessageAt == lastMessageAt;
  }

  @override
  int get hashCode => Object.hash(peerFingerprint, alias, deviceModel, deviceType, lastIp, lastPort, lastHttps, version, lastSeenAt, lastMessageAt);
}
