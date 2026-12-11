import 'package:localsend_app/model/chat/chat_peer_info.dart';
import 'package:localsend_isolates/constants.dart';
import 'package:localsend_isolates/model/device.dart';

/// Reserved fingerprint for the built-in offline personal memo device.
const String localSelfFingerprint = 'local_self';

/// Default display name for the built-in personal memo device.
const String localSelfAlias = '文件传输助手 / 我自己';

/// Fallback peer fingerprint for anonymous browser uploads (no client TLS cert).
const String anonymousWebFingerprint = 'anonymous_web';

/// Virtual local device pinned to the top of the device list.
///
/// Uses a sentinel [ip] (`'local_self'`) so existing Hero tags (`device-${device.ip}`)
/// remain unique and never collide with WebRTC devices (`ip == null`) or LAN IPs.
const Device localSelfDevice = Device(
  signalingId: null,
  ip: localSelfFingerprint,
  version: protocolVersion,
  port: 0,
  https: false,
  fingerprint: localSelfFingerprint,
  alias: localSelfAlias,
  deviceModel: '本地备忘',
  deviceType: DeviceType.desktop,
  download: false,
  channels: [],
);

bool isLocalSelfFingerprint(String? fingerprint) => fingerprint == localSelfFingerprint;

bool isLocalSelfDevice(Device device) => device.fingerprint == localSelfFingerprint;

ChatPeerInfo buildLocalSelfPeerInfo({DateTime? lastMessageAt}) {
  return ChatPeerInfo(
    peerFingerprint: localSelfFingerprint,
    alias: localSelfAlias,
    deviceModel: '本地备忘',
    deviceType: DeviceType.desktop,
    lastIp: localSelfFingerprint,
    lastPort: 0,
    lastHttps: false,
    version: protocolVersion,
    lastSeenAt: DateTime.now().toUtc(),
    lastMessageAt: lastMessageAt,
  );
}
