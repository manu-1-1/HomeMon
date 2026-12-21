import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/attack_prediction_helper.dart';
import '../core/utils/connectivity_helper.dart';
import '../models/connection_status.dart';
import '../models/device_model.dart';
import '../models/telemetry_model.dart';
import '../services/thingsboard_exception.dart';
import '../services/thingsboard_ws_service.dart';
import 'auth_provider.dart';
import 'settings_provider.dart';

final thingsBoardWsProvider = Provider<ThingsBoardWsService>((ref) {
  final ws = ThingsBoardWsService();
  ref.onDispose(() {
    ws.dispose();
  });
  return ws;
});

@immutable
class DeviceViewModel {
  final TbDeviceInfo device;
  final bool isOnline;
  final ConnectivitySource connectivitySource;
  final int? lastCommunicationMs;
  final DeviceLatestTelemetry latestTelemetry;
  final Map<String, dynamic> attributes;
  final AttackPredictionInfo attackPrediction;

  const DeviceViewModel({
    required this.device,
    required this.isOnline,
    required this.connectivitySource,
    required this.lastCommunicationMs,
    this.latestTelemetry = const DeviceLatestTelemetry(),
    this.attributes = const {},
    this.attackPrediction = const AttackPredictionInfo.none(),
  });

  DeviceViewModel copyWith({
    TbDeviceInfo? device,
    bool? isOnline,
    ConnectivitySource? connectivitySource,
    int? lastCommunicationMs,
    DeviceLatestTelemetry? latestTelemetry,
    Map<String, dynamic>? attributes,
    AttackPredictionInfo? attackPrediction,
  }) {
    return DeviceViewModel(
      device: device ?? this.device,
      isOnline: isOnline ?? this.isOnline,
      connectivitySource: connectivitySource ?? this.connectivitySource,
      lastCommunicationMs: lastCommunicationMs ?? this.lastCommunicationMs,
      latestTelemetry: latestTelemetry ?? this.latestTelemetry,
      attributes: attributes ?? this.attributes,
      attackPrediction: attackPrediction ?? this.attackPrediction,
    );
  }
}

@immutable
class DevicesState {
  final bool isLoading;
  final List<DeviceViewModel> devices;
  final EdgeConnectionStatus connectionStatus;
  final WsConnectionStatus wsStatus;
  final String? errorMessage;
  final DateTime? lastUpdated;

  const DevicesState({
    this.isLoading = false,
    this.devices = const [],
    this.connectionStatus = EdgeConnectionStatus.disconnected,
    this.wsStatus = WsConnectionStatus.disconnected,
    this.errorMessage,
    this.lastUpdated,
  });

  int get totalCount => devices.length;
  int get onlineCount => devices.where((d) => d.isOnline).length;
  int get offlineCount => devices.where((d) => !d.isOnline).length;
  int get attackDetectedCount =>
      devices.where((d) => d.attackPrediction.isAttack).length;
  int get predictionsAvailableCount =>
      devices.where((d) => d.attackPrediction.hasData).length;

  DevicesState copyWith({
    bool? isLoading,
    List<DeviceViewModel>? devices,
    EdgeConnectionStatus? connectionStatus,
    WsConnectionStatus? wsStatus,
    String? errorMessage,
    DateTime? lastUpdated,
    bool clearError = false,
  }) {
    return DevicesState(
      isLoading: isLoading ?? this.isLoading,
      devices: devices ?? this.devices,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      wsStatus: wsStatus ?? this.wsStatus,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      lastUpdated: lastUpdated ?? this.lastUpdated,
    );
  }
}

class DevicesNotifier extends Notifier<DevicesState> {
  StreamSubscription<WsConnectionStatus>? _wsStatusSub;
  StreamSubscription<WsTelemetryEvent>? _wsTelemetrySub;
  StreamSubscription<WsAttributeEvent>? _wsAttrSub;
  Timer? _heartbeatTimer;
  Timer? _demoTimer;
  int _demoTick = 0;
  bool _listenersAttached = false;

  @override
  DevicesState build() {
    final auth = ref.watch(authProvider);
    ref.watch(settingsProvider);

    _attachListenersOnce();

    ref.onDispose(() {
      _wsStatusSub?.cancel();
      _wsTelemetrySub?.cancel();
      _wsAttrSub?.cancel();
      _heartbeatTimer?.cancel();
      _demoTimer?.cancel();
      _listenersAttached = false;
    });

    if (auth.isAuthenticated) {
      Future.microtask(refresh);
    } else {
      _demoTimer?.cancel();
      Future.microtask(() => ref.read(thingsBoardWsProvider).disconnect());
    }
    return const DevicesState();
  }

  void _attachListenersOnce() {
    if (_listenersAttached) return;
    _listenersAttached = true;

    final ws = ref.read(thingsBoardWsProvider);
    _wsStatusSub = ws.statusStream.listen((status) {
      state = state.copyWith(wsStatus: status);
    });
    _wsTelemetrySub = ws.telemetryStream.listen((event) {
      applyLiveTelemetry(event.deviceId, event.updates);
    });
    _wsAttrSub = ws.attributeStream.listen((event) {
      _applyLiveAttributes(event.deviceId, event.attributes);
    });

    _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _reevaluateConnectivity();
    });
  }

  Future<void> refresh() async {
    final auth = ref.read(authProvider);
    if (auth.isDemoMode) {
      _loadDemoDevices();
      return;
    }
    _demoTimer?.cancel();
    final user = auth.user;
    final tokens = auth.tokens;
    if (user == null || tokens == null) return;

    state = state.copyWith(
      isLoading: true,
      connectionStatus: EdgeConnectionStatus.connecting,
      clearError: true,
    );

    final api = ref.read(thingsBoardApiProvider);
    final settings = ref.read(settingsProvider);

    try {
      final rawDevices = await api.getDevices(user: user);

      final items = <DeviceViewModel>[];
      const batchSize = 6;
      for (var i = 0; i < rawDevices.length; i += batchSize) {
        final batch = rawDevices.sublist(
          i,
          i + batchSize > rawDevices.length ? rawDevices.length : i + batchSize,
        );
        final resolved = await Future.wait(
          batch.map((device) async {
            DeviceLatestTelemetry telemetry = const DeviceLatestTelemetry();
            Map<String, dynamic> attrs = const {};

            try {
              telemetry = await api.getLatestTelemetry(device.id);
            } catch (_) {}

            try {
              attrs = await api.getAllAttributes(device.id);
            } catch (_) {}

            var effectiveDevice = device;
            if (device.active == null &&
                (attrs['active'] is bool || attrs['lastActivityTime'] is num)) {
              effectiveDevice = _copyDeviceWithAttrs(device, attrs);
            }

            final conn = ConnectivityHelper.evaluate(
              device: effectiveDevice,
              latestTelemetryTs: telemetry.latestTimestamp,
              timeoutSeconds: settings.heartbeatTimeoutSeconds,
              enforceHeartbeatTimeout: settings.enforceHeartbeatTimeout,
            );

            final prediction = AttackPredictionHelper.extract(
              telemetry: telemetry,
              attributes: attrs,
              customKey: settings.attackPredictionKey,
            );

            return DeviceViewModel(
              device: effectiveDevice,
              isOnline: conn.isOnline,
              connectivitySource: conn.source,
              lastCommunicationMs: conn.lastCommunicationMs,
              latestTelemetry: telemetry,
              attributes: attrs,
              attackPrediction: prediction,
            );
          }),
        );
        items.addAll(resolved);
      }

      state = state.copyWith(
        isLoading: false,
        devices: items,
        connectionStatus: EdgeConnectionStatus.connected,
        lastUpdated: DateTime.now(),
        clearError: true,
      );

      final ws = ref.read(thingsBoardWsProvider);
      await ws.connectAndSubscribe(
        wsUri: settings.webSocketUri,
        token: api.currentTokens?.token ?? tokens.token,
        deviceIds: items.map((e) => e.device.id).toSet(),
      );
    } on ThingsBoardException catch (e) {
      state = state.copyWith(
        isLoading: false,
        connectionStatus: e.kind == ThingsBoardErrorKind.unreachable
            ? EdgeConnectionStatus.unreachable
            : EdgeConnectionStatus.error,
        errorMessage: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        connectionStatus: EdgeConnectionStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  void reconnectWebSocket() {
    ref.read(thingsBoardWsProvider).reconnectNow();
  }

  void applyLiveTelemetry(
    String deviceId,
    Map<String, TelemetryPoint> updates,
  ) {
    if (updates.isEmpty) return;
    final settings = ref.read(settingsProvider);
    var changed = false;
    final updatedList = state.devices.map((item) {
      if (item.device.id != deviceId) return item;
      changed = true;
      final merged = item.latestTelemetry.merge(updates);
      final conn = ConnectivityHelper.evaluate(
        device: item.device,
        latestTelemetryTs: merged.latestTimestamp,
        timeoutSeconds: settings.heartbeatTimeoutSeconds,
        enforceHeartbeatTimeout: settings.enforceHeartbeatTimeout,
      );
      final prediction = AttackPredictionHelper.extract(
        telemetry: merged,
        attributes: item.attributes,
        customKey: settings.attackPredictionKey,
      );
      return item.copyWith(
        latestTelemetry: merged,
        isOnline: conn.isOnline,
        connectivitySource: conn.source,
        lastCommunicationMs: conn.lastCommunicationMs,
        attackPrediction: prediction,
      );
    }).toList();

    if (changed) {
      state = state.copyWith(
        devices: updatedList,
        lastUpdated: DateTime.now(),
      );
    }
  }

  void _applyLiveAttributes(String deviceId, Map<String, dynamic> attrs) {
    if (attrs.isEmpty) return;
    final settings = ref.read(settingsProvider);
    var changed = false;
    final updatedList = state.devices.map((item) {
      if (item.device.id != deviceId) return item;
      changed = true;
      final mergedAttrs = {...item.attributes, ...attrs};
      final updatedDevice = _copyDeviceWithAttrs(item.device, mergedAttrs);
      final conn = ConnectivityHelper.evaluate(
        device: updatedDevice,
        latestTelemetryTs: item.latestTelemetry.latestTimestamp,
        timeoutSeconds: settings.heartbeatTimeoutSeconds,
        enforceHeartbeatTimeout: settings.enforceHeartbeatTimeout,
      );
      final prediction = AttackPredictionHelper.extract(
        telemetry: item.latestTelemetry,
        attributes: mergedAttrs,
        customKey: settings.attackPredictionKey,
      );
      return item.copyWith(
        device: updatedDevice,
        isOnline: conn.isOnline,
        connectivitySource: conn.source,
        lastCommunicationMs: conn.lastCommunicationMs,
        attributes: mergedAttrs,
        attackPrediction: prediction,
      );
    }).toList();

    if (changed) {
      state = state.copyWith(devices: updatedList);
    }
  }

  void _reevaluateConnectivity() {
    if (state.devices.isEmpty) return;
    final settings = ref.read(settingsProvider);
    var changed = false;
    final updatedList = state.devices.map((item) {
      final conn = ConnectivityHelper.evaluate(
        device: item.device,
        latestTelemetryTs: item.latestTelemetry.latestTimestamp,
        timeoutSeconds: settings.heartbeatTimeoutSeconds,
        enforceHeartbeatTimeout: settings.enforceHeartbeatTimeout,
      );
      if (conn.isOnline != item.isOnline) {
        changed = true;
        return item.copyWith(
          isOnline: conn.isOnline,
          connectivitySource: conn.source,
          lastCommunicationMs: conn.lastCommunicationMs,
        );
      }
      return item;
    }).toList();

    if (changed) {
      state = state.copyWith(devices: updatedList);
    }
  }

  TbDeviceInfo _copyDeviceWithAttrs(
    TbDeviceInfo device,
    Map<String, dynamic> attrs,
  ) {
    bool? active = device.active;
    final rawActive = attrs['active'];
    if (rawActive is bool) {
      active = rawActive;
    } else if (rawActive is String) {
      if (rawActive.toLowerCase() == 'true') active = true;
      if (rawActive.toLowerCase() == 'false') active = false;
    }

    int? lastActivity = device.lastActivityTime;
    final rawLast = attrs['lastActivityTime'];
    if (rawLast is num) {
      lastActivity = rawLast.toInt();
    } else if (rawLast is String) {
      lastActivity = int.tryParse(rawLast) ?? lastActivity;
    }

    return TbDeviceInfo(
      id: device.id,
      name: device.name,
      type: device.type,
      label: device.label,
      deviceProfileName: device.deviceProfileName,
      customerTitle: device.customerTitle,
      createdTime: device.createdTime,
      active: active,
      lastActivityTime: lastActivity,
      lastConnectTime: device.lastConnectTime,
      lastDisconnectTime: device.lastDisconnectTime,
    );
  }

  void _loadDemoDevices() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final demo1Telemetry = DeviceLatestTelemetry({
      'temperature': TelemetryPoint(ts: nowMs - 2000, value: '24.6'),
      'humidity': TelemetryPoint(ts: nowMs - 2000, value: '51.2'),
      'attack_prediction': TelemetryPoint(ts: nowMs - 2000, value: 'Normal'),
      'attack_confidence': TelemetryPoint(ts: nowMs - 2000, value: '0.96'),
    });
    final demo2Telemetry = DeviceLatestTelemetry({
      'power': TelemetryPoint(ts: nowMs - 4000, value: '412.5'),
      'voltage': TelemetryPoint(ts: nowMs - 4000, value: '231.4'),
      'attack_prediction': TelemetryPoint(ts: nowMs - 4000, value: 'DDoS'),
      'attack_confidence': TelemetryPoint(ts: nowMs - 4000, value: '0.91'),
    });
    final demo3Telemetry = DeviceLatestTelemetry({
      'moisture': TelemetryPoint(ts: nowMs - 185000, value: '38.0'),
      'temperature': TelemetryPoint(ts: nowMs - 185000, value: '19.4'),
      'attack_prediction': TelemetryPoint(ts: nowMs - 185000, value: 'Normal'),
    });

    final demoDevices = [
      DeviceViewModel(
        device: TbDeviceInfo(
          id: 'demo-dht22-livingroom',
          name: 'LivingRoom-DHT22',
          type: 'DHT22 Sensor',
          active: true,
          lastActivityTime: nowMs - 2000,
        ),
        isOnline: true,
        connectivitySource: ConnectivitySource.thingsboardActive,
        lastCommunicationMs: nowMs - 2000,
        latestTelemetry: demo1Telemetry,
        attackPrediction:
            AttackPredictionHelper.extract(telemetry: demo1Telemetry),
      ),
      DeviceViewModel(
        device: TbDeviceInfo(
          id: 'demo-garage-power',
          name: 'Garage-PowerNode',
          type: 'Energy Meter',
          active: true,
          lastActivityTime: nowMs - 4000,
        ),
        isOnline: true,
        connectivitySource: ConnectivitySource.thingsboardActive,
        lastCommunicationMs: nowMs - 4000,
        latestTelemetry: demo2Telemetry,
        attackPrediction:
            AttackPredictionHelper.extract(telemetry: demo2Telemetry),
      ),
      DeviceViewModel(
        device: TbDeviceInfo(
          id: 'demo-greenhouse-soil',
          name: 'Greenhouse-Soil',
          type: 'Soil Probe',
          active: false,
          lastActivityTime: nowMs - 185000,
        ),
        isOnline: false,
        connectivitySource: ConnectivitySource.thingsboardActive,
        lastCommunicationMs: nowMs - 185000,
        latestTelemetry: demo3Telemetry,
        attackPrediction:
            AttackPredictionHelper.extract(telemetry: demo3Telemetry),
      ),
    ];

    state = DevicesState(
      isLoading: false,
      devices: demoDevices,
      connectionStatus: EdgeConnectionStatus.connected,
      wsStatus: WsConnectionStatus.connected,
      lastUpdated: DateTime.now(),
    );

    _demoTimer?.cancel();
    _demoTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!ref.read(authProvider).isDemoMode) {
        _demoTimer?.cancel();
        return;
      }
      _demoTick++;
      final ts = DateTime.now().millisecondsSinceEpoch;
      final wave = math.sin(_demoTick * 0.4);
      applyLiveTelemetry('demo-dht22-livingroom', {
        'temperature': TelemetryPoint(
          ts: ts,
          value: (24.5 + wave * 1.4).toStringAsFixed(2),
        ),
        'humidity': TelemetryPoint(
          ts: ts,
          value: (51.0 - wave * 2.1).toStringAsFixed(2),
        ),
      });
      applyLiveTelemetry('demo-garage-power', {
        'power': TelemetryPoint(
          ts: ts,
          value: (410.0 + math.cos(_demoTick * 0.5) * 18.0).toStringAsFixed(1),
        ),
      });
    });
  }
}

final devicesProvider =
    NotifierProvider<DevicesNotifier, DevicesState>(DevicesNotifier.new);
