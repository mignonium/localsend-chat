import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:logging/logging.dart';

final _logger = Logger('WindowsSystemProxy');

/// Reads the active Windows WinINET system proxy (e.g. Clash / v2rayN at `127.0.0.1:7890`)
/// and installs a lightweight [HttpOverrides] on Windows so Dart's [HttpClient]
/// (used by OpenGraph link previews and `Image.network` cover/favicon loading)
/// automatically respects the user's system proxy while ALWAYS bypassing LAN/private IPs.
class WindowsSystemProxy {
  WindowsSystemProxy._();

  static String? _cachedProxyDirective;
  static DateTime? _lastCheckedAt;
  static bool _installed = false;
  static Future<void>? _refreshInFlight;

  /// Installs the global [HttpOverrides] on Windows and triggers an immediate
  /// background lookup of the current WinINET proxy settings.
  static Future<void> installIfWindows() async {
    if (_installed || !checkPlatform([TargetPlatform.windows])) {
      return;
    }
    _installed = true;
    await refresh();
    HttpOverrides.global = _WindowsProxyHttpOverrides();
  }

  /// Refreshes the cached Windows system proxy from registry / environment variables.
  static Future<void> refresh() {
    final existing = _refreshInFlight;
    if (existing != null) {
      return existing;
    }
    final future = _refreshInternal().whenComplete(() {
      _refreshInFlight = null;
    });
    _refreshInFlight = future;
    return future;
  }

  static Future<void> _refreshInternal() async {
    _lastCheckedAt = DateTime.now();

    // 1. Respect explicit environment proxy variables first if present.
    final envProxy =
        Platform.environment['HTTPS_PROXY'] ??
        Platform.environment['https_proxy'] ??
        Platform.environment['HTTP_PROXY'] ??
        Platform.environment['http_proxy'];
    final parsedEnv = parseProxyServerString(envProxy);
    if (parsedEnv != null) {
      _cachedProxyDirective = parsedEnv;
      return;
    }

    // 2. Read Windows system proxy from HKCU Internet Settings.
    if (!Platform.isWindows) {
      _cachedProxyDirective = null;
      return;
    }
    try {
      final result = await Process.run(
        'reg',
        const [
          'query',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
        ],
      ).timeout(const Duration(seconds: 2));
      if (result.exitCode != 0) {
        return;
      }
      final stdoutText = result.stdout?.toString() ?? '';
      _cachedProxyDirective = parseWindowsRegistryProxyOutput(stdoutText);
    } catch (e) {
      _logger.fine('Reading Windows system proxy failed: $e');
    }
  }

  /// Resolves the `findProxy` directive for [uri].
  /// Always returns `'DIRECT'` for localhost and private LAN addresses so
  /// LocalSend's local network traffic never touches a proxy.
  static String findProxyForUri(Uri uri) {
    if (isLocalOrPrivateHost(uri.host)) {
      return 'DIRECT';
    }
    final last = _lastCheckedAt;
    if (last == null || DateTime.now().difference(last) > const Duration(seconds: 20)) {
      unawaited(refresh());
    }
    final proxy = _cachedProxyDirective;
    if (proxy == null || proxy.isEmpty) {
      return 'DIRECT';
    }
    return '$proxy; DIRECT';
  }

  /// Parses `reg query` output for `ProxyEnable` and `ProxyServer`.
  @visibleForTesting
  static String? parseWindowsRegistryProxyOutput(String output) {
    final enableMatch = RegExp(r'ProxyEnable\s+REG_DWORD\s+0x([0-9a-fA-F]+)', caseSensitive: false).firstMatch(output);
    if (enableMatch == null) {
      return null;
    }
    final enabled = int.tryParse(enableMatch.group(1)!, radix: 16) ?? 0;
    if (enabled == 0) {
      return null;
    }
    final serverMatch = RegExp(r'ProxyServer\s+REG_SZ\s+(.+)', caseSensitive: false).firstMatch(output);
    if (serverMatch == null) {
      return null;
    }
    return parseProxyServerString(serverMatch.group(1)?.trim());
  }

  /// Normalizes a Windows `ProxyServer` value (e.g. `127.0.0.1:7890`, `http://127.0.0.1:7890`,
  /// or `http=127.0.0.1:7890;https=127.0.0.1:7890`) into a Dart `HttpClient.findProxy` string.
  @visibleForTesting
  static String? parseProxyServerString(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // Handle scheme-specific format: "http=127.0.0.1:7890;https=127.0.0.1:7890"
    if (trimmed.contains('=')) {
      final parts = trimmed.split(';');
      String? httpsHost;
      String? httpHost;
      for (final part in parts) {
        final idx = part.indexOf('=');
        if (idx <= 0) continue;
        final scheme = part.substring(0, idx).trim().toLowerCase();
        final value = _stripScheme(part.substring(idx + 1).trim());
        if (value.isEmpty) continue;
        if (scheme == 'https') {
          httpsHost = value;
        } else if (scheme == 'http') {
          httpHost = value;
        }
      }
      final chosen = httpsHost ?? httpHost;
      return chosen != null ? 'PROXY $chosen' : null;
    }

    final hostPort = _stripScheme(trimmed);
    if (hostPort.isEmpty || !hostPort.contains(':')) {
      return null;
    }
    return 'PROXY $hostPort';
  }

  static String _stripScheme(String value) {
    var v = value.trim();
    if (v.startsWith('http://')) {
      v = v.substring(7);
    } else if (v.startsWith('https://')) {
      v = v.substring(8);
    }
    final slash = v.indexOf('/');
    if (slash != -1) {
      v = v.substring(0, slash);
    }
    return v;
  }

  @visibleForTesting
  static bool isLocalOrPrivateHost(String host) {
    final lower = host.trim().toLowerCase();
    if (lower.isEmpty || lower == 'localhost' || lower == '::1' || lower.endsWith('.local')) {
      return true;
    }
    if (lower.startsWith('127.') || lower.startsWith('10.') || lower.startsWith('192.168.') || lower.startsWith('169.254.')) {
      return true;
    }
    if (lower.startsWith('fe80:') || lower.startsWith('fc') || lower.startsWith('fd')) {
      return true;
    }
    if (lower.startsWith('172.')) {
      final parts = lower.split('.');
      if (parts.length >= 2) {
        final second = int.tryParse(parts[1]);
        if (second != null && second >= 16 && second <= 31) {
          return true;
        }
      }
    }
    return false;
  }
}

class _WindowsProxyHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = WindowsSystemProxy.findProxyForUri;
    return client;
  }
}
