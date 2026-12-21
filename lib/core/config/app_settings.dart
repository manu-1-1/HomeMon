import 'package:flutter/foundation.dart';

/// Persisted user configuration for connecting to local ThingsBoard Edge.
@immutable
class AppSettings {
  static const String defaultBaseUrl = 'http://192.168.1.100:8080';
  static const int defaultHeartbeatTimeoutSeconds = 15;

  final String baseUrl;
  final int heartbeatTimeoutSeconds;
  final bool enforceHeartbeatTimeout;
  final String attackPredictionKey;

  const AppSettings({
    this.baseUrl = defaultBaseUrl,
    this.heartbeatTimeoutSeconds = defaultHeartbeatTimeoutSeconds,
    this.enforceHeartbeatTimeout = false,
    this.attackPredictionKey = '',
  });

  String get normalizedBaseUrl => normalizeUrl(baseUrl);

  /// Derives the ThingsBoard WebSocket URI (`ws://` or `wss://` + `/api/ws`).
  Uri get webSocketUri {
    final httpUri = Uri.parse(normalizedBaseUrl);
    final wsScheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
    final basePath = httpUri.path.endsWith('/')
        ? httpUri.path.substring(0, httpUri.path.length - 1)
        : httpUri.path;
    return httpUri.replace(
      scheme: wsScheme,
      path: '$basePath/api/ws',
      query: null,
      fragment: null,
    );
  }

  AppSettings copyWith({
    String? baseUrl,
    int? heartbeatTimeoutSeconds,
    bool? enforceHeartbeatTimeout,
    String? attackPredictionKey,
  }) {
    return AppSettings(
      baseUrl: baseUrl ?? this.baseUrl,
      heartbeatTimeoutSeconds:
          heartbeatTimeoutSeconds ?? this.heartbeatTimeoutSeconds,
      enforceHeartbeatTimeout:
          enforceHeartbeatTimeout ?? this.enforceHeartbeatTimeout,
      attackPredictionKey: attackPredictionKey ?? this.attackPredictionKey,
    );
  }

  static String normalizeUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultBaseUrl;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static String? validateUrl(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return 'Enter your ThingsBoard Edge URL (e.g. http://192.168.1.100:8080)';
    }
    final normalized = normalizeUrl(raw);
    final uri = Uri.tryParse(normalized);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return 'Invalid URL. Example: http://192.168.1.100:8080';
    }
    return null;
  }
}
