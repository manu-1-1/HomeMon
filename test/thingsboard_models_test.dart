import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:homemon/core/config/app_settings.dart';
import 'package:homemon/core/utils/attack_prediction_helper.dart';
import 'package:homemon/core/utils/connectivity_helper.dart';
import 'package:homemon/models/connection_status.dart';
import 'package:homemon/models/device_model.dart';
import 'package:homemon/models/telemetry_model.dart';
import 'package:homemon/services/thingsboard_ws_service.dart';

class _FakeWebSocketSink implements WebSocketSink {
  final List<String> sentMessages = <String>[];
  final Completer<void> _done = Completer<void>();

  @override
  void add(dynamic data) {
    sentMessages.add(data.toString());
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<dynamic> addStream(Stream<dynamic> stream) async {
    await for (final item in stream) {
      add(item);
    }
  }

  @override
  Future<dynamic> close([int? closeCode, String? closeReason]) async {
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<dynamic> get done => _done.future;
}

class _FakeWebSocketChannel implements WebSocketChannel {
  final StreamController<dynamic> incoming = StreamController<dynamic>();
  final _FakeWebSocketSink fakeSink = _FakeWebSocketSink();

  @override
  Future<void> get ready => Future<void>.value();

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  WebSocketSink get sink => fakeSink;

  @override
  Stream<dynamic> get stream => incoming.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('AppSettings', () {
    test('normalizes base URL and builds ws URI', () {
      const settings = AppSettings(baseUrl: ' 192.168.1.100:8080/ ');
      expect(settings.normalizedBaseUrl, 'http://192.168.1.100:8080');
      expect(
        settings.webSocketUri.toString(),
        'ws://192.168.1.100:8080/api/ws',
      );

      const httpsSettings = AppSettings(baseUrl: 'https://edge.local:8443/');
      expect(
        httpsSettings.webSocketUri.toString(),
        'wss://edge.local:8443/api/ws',
      );
    });
  });

  group('ThingsBoard Models', () {
    test('parses DeviceInfo payload', () {
      final device = TbDeviceInfo.fromJson({
        'id': {'entityType': 'DEVICE', 'id': 'dev-uuid-1'},
        'name': 'LivingRoom-DHT22',
        'type': 'sensor',
        'deviceProfileName': 'DHT22 Profile',
        'active': true,
        'lastActivityTime': 1740483600000,
      });

      expect(device.id, 'dev-uuid-1');
      expect(device.name, 'LivingRoom-DHT22');
      expect(device.displayType, 'DHT22 Profile');
      expect(device.active, isTrue);
      expect(device.lastActivityTime, 1740483600000);
    });

    test('parses REST timeseries and merges live telemetry', () {
      final parsed = parseRestTimeseriesResponse({
        'temperature': [
          {'ts': 1000, 'value': '22.4'},
          {'ts': 2000, 'value': '23.1'},
        ],
        'status': [
          {'ts': 1500, 'value': 'OK'},
        ],
      });

      expect(parsed['temperature']?.length, 2);
      expect(parsed['temperature']?.last.numericValue, 23.1);

      final latest = DeviceLatestTelemetry({
        'temperature': parsed['temperature']!.last,
        'status': parsed['status']!.last,
      });
      expect(latest.latestTimestamp, 2000);
      expect(latest.numericKeys, ['temperature']);

      final merged = latest.merge({
        'temperature': const TelemetryPoint(ts: 3000, value: '24.5'),
      });
      expect(merged.values['temperature']?.formattedValue, '24.50');
      expect(merged.latestTimestamp, 3000);
    });
  });

  group('AttackPredictionHelper', () {
    test('detects normal and attack predictions from telemetry and attributes',
        () {
      final normal = AttackPredictionHelper.extract(
        telemetry: const DeviceLatestTelemetry({
          'attack_prediction': TelemetryPoint(ts: 1000, value: 'Normal'),
          'attack_confidence': TelemetryPoint(ts: 1000, value: '0.96'),
        }),
      );
      expect(normal.hasData, isTrue);
      expect(normal.isAttack, isFalse);
      expect(normal.label, 'Normal');
      expect(normal.confidenceText, '96%');

      final ddos = AttackPredictionHelper.extract(
        telemetry: const DeviceLatestTelemetry(),
        attributes: const {'prediction': 'DDoS', 'probability': 0.91},
      );
      expect(ddos.hasData, isTrue);
      expect(ddos.isAttack, isTrue);
      expect(ddos.label, 'DDoS');
      expect(ddos.confidenceText, '91%');

      final custom = AttackPredictionHelper.extract(
        telemetry: const DeviceLatestTelemetry({
          'ml_result': TelemetryPoint(ts: 2000, value: '1'),
        }),
        customKey: 'ml_result',
      );
      expect(custom.hasData, isTrue);
      expect(custom.isAttack, isTrue);
    });
  });

  group('ConnectivityHelper', () {
    test('uses ThingsBoard active status when available and not overridden', () {
      const device = TbDeviceInfo(
        id: 'd1',
        name: 'Sensor 1',
        type: 'sensor',
        active: false,
      );
      final res = ConnectivityHelper.evaluate(
        device: device,
        latestTelemetryTs: DateTime.now().millisecondsSinceEpoch,
        timeoutSeconds: 15,
      );
      expect(res.isOnline, isFalse);
      expect(res.source, ConnectivitySource.thingsboardActive);
    });

    test('falls back to configurable heartbeat timeout when active is null',
        () {
      const device = TbDeviceInfo(
        id: 'd2',
        name: 'Sensor 2',
        type: 'sensor',
        active: null,
      );
      final now = DateTime(2026, 12, 21, 12, 0, 30);

      final recent = ConnectivityHelper.evaluate(
        device: device,
        latestTelemetryTs: now
            .subtract(const Duration(seconds: 10))
            .millisecondsSinceEpoch,
        timeoutSeconds: 15,
        now: now,
      );
      expect(recent.isOnline, isTrue);
      expect(recent.source, ConnectivitySource.heartbeatTimeout);

      final stale = ConnectivityHelper.evaluate(
        device: device,
        latestTelemetryTs: now
            .subtract(const Duration(seconds: 20))
            .millisecondsSinceEpoch,
        timeoutSeconds: 15,
        now: now,
      );
      expect(stale.isOnline, isFalse);
    });

    test('never assumes registered device without telemetry or active is online',
        () {
      const device = TbDeviceInfo(
        id: 'd3',
        name: 'Sensor 3',
        type: 'sensor',
      );
      final res = ConnectivityHelper.evaluate(
        device: device,
        timeoutSeconds: 15,
      );
      expect(res.isOnline, isFalse);
    });
  });

  group('ThingsBoardWsService', () {
    test('authenticates, subscribes, and emits incoming telemetry updates',
        () async {
      late _FakeWebSocketChannel fakeChannel;
      final ws = ThingsBoardWsService(
        channelFactory: (_) {
          fakeChannel = _FakeWebSocketChannel();
          return fakeChannel;
        },
      );

      final events = <WsTelemetryEvent>[];
      final sub = ws.telemetryStream.listen(events.add);

      await ws.connectAndSubscribe(
        wsUri: Uri.parse('ws://192.168.1.100:8080/api/ws'),
        token: 'jwt-abc',
        deviceIds: {'dev-1'},
      );

      expect(ws.currentStatus, WsConnectionStatus.connected);
      expect(fakeChannel.fakeSink.sentMessages.length, 2);

      final authMsg =
          jsonDecode(fakeChannel.fakeSink.sentMessages[0]) as Map<String, dynamic>;
      expect(authMsg['authCmd']['token'], 'jwt-abc');

      final subMsg =
          jsonDecode(fakeChannel.fakeSink.sentMessages[1]) as Map<String, dynamic>;
      final tsSubCmd = (subMsg['tsSubCmds'] as List).first as Map<String, dynamic>;
      expect(tsSubCmd['entityId'], 'dev-1');
      final cmdId = tsSubCmd['cmdId'] as int;

      fakeChannel.incoming.add(
        jsonEncode({
          'subscriptionId': cmdId,
          'errorCode': 0,
          'data': {
            'temperature': [
              [1740483605000, '26.8']
            ],
          },
        }),
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(events.length, 1);
      expect(events.first.deviceId, 'dev-1');
      expect(events.first.updates['temperature']?.numericValue, 26.8);

      await sub.cancel();
      await ws.dispose();
    });
  });
}
