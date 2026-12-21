import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/connection_status.dart';
import '../models/telemetry_model.dart';

@immutable
class WsTelemetryEvent {
  final String deviceId;
  final Map<String, TelemetryPoint> updates;

  const WsTelemetryEvent({
    required this.deviceId,
    required this.updates,
  });
}

@immutable
class WsAttributeEvent {
  final String deviceId;
  final Map<String, dynamic> attributes;

  const WsAttributeEvent({
    required this.deviceId,
    required this.attributes,
  });
}

enum _SubKind { telemetry, attributes }

class _SubscriptionTarget {
  final String deviceId;
  final _SubKind kind;

  const _SubscriptionTarget(this.deviceId, this.kind);
}

typedef WebSocketChannelFactory = WebSocketChannel Function(Uri uri);

/// ThingsBoard `/api/ws` real-time telemetry & attribute WebSocket client
/// with automatic exponential-backoff reconnection.
class ThingsBoardWsService {
  final WebSocketChannelFactory _channelFactory;
  final StreamController<WsConnectionStatus> _statusController =
      StreamController<WsConnectionStatus>.broadcast();
  final StreamController<WsTelemetryEvent> _telemetryController =
      StreamController<WsTelemetryEvent>.broadcast();
  final StreamController<WsAttributeEvent> _attributeController =
      StreamController<WsAttributeEvent>.broadcast();

  WsConnectionStatus _status = WsConnectionStatus.disconnected;
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _reconnectTimer;
  Timer? _keepAliveTimer;

  Uri? _wsUri;
  String? _token;
  final Set<String> _subscribedDeviceIds = <String>{};
  final Map<int, _SubscriptionTarget> _cmdTargets = <int, _SubscriptionTarget>{};
  int _nextCmdId = 1;
  int _reconnectAttempt = 0;
  bool _disposed = false;
  bool _intentionallyDisconnected = false;

  ThingsBoardWsService({WebSocketChannelFactory? channelFactory})
      : _channelFactory = channelFactory ?? WebSocketChannel.connect;

  WsConnectionStatus get currentStatus => _status;
  Stream<WsConnectionStatus> get statusStream => _statusController.stream;
  Stream<WsTelemetryEvent> get telemetryStream => _telemetryController.stream;
  Stream<WsAttributeEvent> get attributeStream => _attributeController.stream;

  void _setStatus(WsConnectionStatus next) {
    if (_disposed || _status == next) return;
    _status = next;
    _statusController.add(next);
  }

  /// Connects (or updates credentials/URI) and subscribes to [deviceIds].
  Future<void> connectAndSubscribe({
    required Uri wsUri,
    required String token,
    required Set<String> deviceIds,
  }) async {
    if (_disposed) return;
    _intentionallyDisconnected = false;

    final uriChanged = _wsUri != wsUri || _token != token;
    _wsUri = wsUri;
    _token = token;

    final devicesChanged =
        _subscribedDeviceIds.length != deviceIds.length ||
            !_subscribedDeviceIds.containsAll(deviceIds);
    _subscribedDeviceIds
      ..clear()
      ..addAll(deviceIds);

    if (uriChanged || _channel == null) {
      await _openConnection();
    } else if (devicesChanged && _status == WsConnectionStatus.connected) {
      _sendSubscriptions();
    }
  }

  /// Updates the set of subscribed device IDs on an active connection.
  void updateSubscriptions(Set<String> deviceIds) {
    if (_disposed) return;
    final changed =
        _subscribedDeviceIds.length != deviceIds.length ||
            !_subscribedDeviceIds.containsAll(deviceIds);
    if (!changed) return;

    _subscribedDeviceIds
      ..clear()
      ..addAll(deviceIds);

    if (_channel != null && _status == WsConnectionStatus.connected) {
      _sendSubscriptions();
    }
  }

  Future<void> reconnectNow() async {
    if (_disposed || _wsUri == null || _token == null) return;
    _intentionallyDisconnected = false;
    _reconnectAttempt = 0;
    await _openConnection();
  }

  Future<void> _openConnection() async {
    _reconnectTimer?.cancel();
    _keepAliveTimer?.cancel();
    await _closeSocketOnly();

    final uri = _wsUri;
    final token = _token;
    if (uri == null || token == null || token.isEmpty) {
      _setStatus(WsConnectionStatus.disconnected);
      return;
    }

    _setStatus(
      _reconnectAttempt == 0
          ? WsConnectionStatus.connecting
          : WsConnectionStatus.reconnecting,
    );

    try {
      final channel = _channelFactory(uri);
      _channel = channel;
      await channel.ready;
      if (_disposed || _intentionallyDisconnected) {
        await channel.sink.close();
        return;
      }

      _socketSub = channel.stream.listen(
        _handleMessage,
        onError: (_) => _handleDisconnect(),
        onDone: _handleDisconnect,
        cancelOnError: true,
      );

      // Authenticate over WebSocket first.
      _sendJson({
        'authCmd': {
          'cmdId': 0,
          'token': token,
        },
      });

      _reconnectAttempt = 0;
      _setStatus(WsConnectionStatus.connected);
      _sendSubscriptions();

      // ThingsBoard WebSocket closes after ~90s inactivity; re-send empty command
      // payload every 45s to keep the socket alive.
      _keepAliveTimer = Timer.periodic(
        const Duration(seconds: 45),
        (_) {
          if (_status == WsConnectionStatus.connected && _channel != null) {
            _sendJson({'tsSubCmds': const [], 'attrSubCmds': const []});
          }
        },
      );
    } catch (_) {
      _handleDisconnect();
    }
  }

  void _sendSubscriptions() {
    if (_channel == null || _subscribedDeviceIds.isEmpty) return;

    // Unsubscribe previous commands before registering current targets.
    if (_cmdTargets.isNotEmpty) {
      final unsubTs = <Map<String, dynamic>>[];
      final unsubAttr = <Map<String, dynamic>>[];
      for (final entry in _cmdTargets.entries) {
        if (entry.value.kind == _SubKind.telemetry) {
          unsubTs.add({'cmdId': entry.key, 'unsubscribe': true});
        } else {
          unsubAttr.add({'cmdId': entry.key, 'unsubscribe': true});
        }
      }
      _sendJson({
        if (unsubTs.isNotEmpty) 'tsSubCmds': unsubTs,
        if (unsubAttr.isNotEmpty) 'attrSubCmds': unsubAttr,
      });
      _cmdTargets.clear();
    }

    final tsSubCmds = <Map<String, dynamic>>[];
    final attrSubCmds = <Map<String, dynamic>>[];

    for (final deviceId in _subscribedDeviceIds) {
      final tsCmdId = _nextCmdId++;
      _cmdTargets[tsCmdId] = _SubscriptionTarget(deviceId, _SubKind.telemetry);
      tsSubCmds.add({
        'cmdId': tsCmdId,
        'entityType': 'DEVICE',
        'entityId': deviceId,
        'scope': 'LATEST_TELEMETRY',
      });

      final attrCmdId = _nextCmdId++;
      _cmdTargets[attrCmdId] =
          _SubscriptionTarget(deviceId, _SubKind.attributes);
      attrSubCmds.add({
        'cmdId': attrCmdId,
        'entityType': 'DEVICE',
        'entityId': deviceId,
        'scope': 'SERVER_SCOPE',
      });
    }

    _sendJson({
      'tsSubCmds': tsSubCmds,
      'attrSubCmds': attrSubCmds,
    });
  }

  void _sendJson(Map<String, dynamic> payload) {
    try {
      _channel?.sink.add(jsonEncode(payload));
    } catch (_) {
      _handleDisconnect();
    }
  }

  void _handleMessage(dynamic raw) {
    if (_disposed || raw is! String) return;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;

      final errorCode = decoded['errorCode'];
      if (errorCode is int && errorCode != 0) {
        _setStatus(WsConnectionStatus.error);
        return;
      }

      final subscriptionId = decoded['subscriptionId'];
      if (subscriptionId is! int) return;
      final target = _cmdTargets[subscriptionId];
      if (target == null) return;

      final data = decoded['data'];
      if (data is! Map<String, dynamic> || data.isEmpty) return;

      if (target.kind == _SubKind.telemetry) {
        final updates = <String, TelemetryPoint>{};
        for (final entry in data.entries) {
          final series = entry.value;
          if (series is List && series.isNotEmpty) {
            final last = series.last;
            if (last is List && last.length >= 2) {
              final rawTs = last[0];
              final ts = rawTs is int
                  ? rawTs
                  : (rawTs is num ? rawTs.toInt() : int.tryParse('$rawTs'));
              if (ts != null) {
                updates[entry.key] = TelemetryPoint(ts: ts, value: last[1]);
              }
            }
          }
        }
        if (updates.isNotEmpty) {
          _telemetryController.add(
            WsTelemetryEvent(deviceId: target.deviceId, updates: updates),
          );
        }
      } else {
        final attrs = <String, dynamic>{};
        for (final entry in data.entries) {
          final series = entry.value;
          if (series is List && series.isNotEmpty) {
            final last = series.last;
            if (last is List && last.length >= 2) {
              attrs[entry.key] = last[1];
            }
          }
        }
        if (attrs.isNotEmpty) {
          _attributeController.add(
            WsAttributeEvent(deviceId: target.deviceId, attributes: attrs),
          );
        }
      }
    } catch (_) {
      // Ignore malformed WS frames without tearing down the stream.
    }
  }

  void _handleDisconnect() {
    if (_disposed || _intentionallyDisconnected) return;
    _keepAliveTimer?.cancel();
    _closeSocketOnly();

    _setStatus(WsConnectionStatus.reconnecting);
    _reconnectAttempt++;

    // Exponential backoff: 1s, 2s, 4s, 8s, 16s, capped at 30s.
    final seconds = (1 << (_reconnectAttempt - 1)).clamp(1, 30);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: seconds), () {
      if (!_disposed && !_intentionallyDisconnected) {
        _openConnection();
      }
    });
  }

  Future<void> disconnect() async {
    _intentionallyDisconnected = true;
    _reconnectTimer?.cancel();
    _keepAliveTimer?.cancel();
    _cmdTargets.clear();
    await _closeSocketOnly();
    _setStatus(WsConnectionStatus.disconnected);
  }

  Future<void> _closeSocketOnly() async {
    final sub = _socketSub;
    _socketSub = null;
    await sub?.cancel();
    final ch = _channel;
    _channel = null;
    try {
      await ch?.sink.close();
    } catch (_) {}
  }

  Future<void> dispose() async {
    _disposed = true;
    await disconnect();
    await _statusController.close();
    await _telemetryController.close();
    await _attributeController.close();
  }
}
