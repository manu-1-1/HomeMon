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
import 'devices_provider.dart';
import 'settings_provider.dart';

enum TelemetryTimeWindow {
  min5('5m', Duration(minutes: 5)),
  min15('15m', Duration(minutes: 15)),
  hour1('1h', Duration(hours: 1)),
  hour6('6h', Duration(hours: 6)),
  hour24('24h', Duration(hours: 24));

  final String label;
  final Duration duration;

  const TelemetryTimeWindow(this.label, this.duration);
}

@immutable
class DeviceDetailsState {
  final bool isLoading;
  final bool isChartLoading;
  final TbDeviceInfo? device;
  final bool isOnline;
  final int? lastCommunicationMs;
  final WsConnectionStatus wsStatus;
  final DeviceLatestTelemetry latestTelemetry;
  final Map<String, dynamic> attributes;
  final AttackPredictionInfo attackPrediction;
  final List<String> numericKeys;
  final String? selectedKey;
  final TelemetryTimeWindow timeWindow;
  final List<TelemetryPoint> historyPoints;
  final String? errorMessage;
  final String? chartErrorMessage;

  const DeviceDetailsState({
    this.isLoading = true,
    this.isChartLoading = false,
    this.device,
    this.isOnline = false,
    this.lastCommunicationMs,
    this.wsStatus = WsConnectionStatus.disconnected,
    this.latestTelemetry = const DeviceLatestTelemetry(),
    this.attributes = const {},
    this.attackPrediction = const AttackPredictionInfo.none(),
    this.numericKeys = const [],
    this.selectedKey,
    this.timeWindow = TelemetryTimeWindow.min15,
    this.historyPoints = const [],
    this.errorMessage,
    this.chartErrorMessage,
  });

  DeviceDetailsState copyWith({
    bool? isLoading,
    bool? isChartLoading,
    TbDeviceInfo? device,
    bool? isOnline,
    int? lastCommunicationMs,
    WsConnectionStatus? wsStatus,
    DeviceLatestTelemetry? latestTelemetry,
    Map<String, dynamic>? attributes,
    AttackPredictionInfo? attackPrediction,
    List<String>? numericKeys,
    String? selectedKey,
    TelemetryTimeWindow? timeWindow,
    List<TelemetryPoint>? historyPoints,
    String? errorMessage,
    String? chartErrorMessage,
    bool clearError = false,
    bool clearChartError = false,
  }) {
    return DeviceDetailsState(
      isLoading: isLoading ?? this.isLoading,
      isChartLoading: isChartLoading ?? this.isChartLoading,
      device: device ?? this.device,
      isOnline: isOnline ?? this.isOnline,
      lastCommunicationMs: lastCommunicationMs ?? this.lastCommunicationMs,
      wsStatus: wsStatus ?? this.wsStatus,
      latestTelemetry: latestTelemetry ?? this.latestTelemetry,
      attributes: attributes ?? this.attributes,
      attackPrediction: attackPrediction ?? this.attackPrediction,
      numericKeys: numericKeys ?? this.numericKeys,
      selectedKey: selectedKey ?? this.selectedKey,
      timeWindow: timeWindow ?? this.timeWindow,
      historyPoints: historyPoints ?? this.historyPoints,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      chartErrorMessage: clearChartError
          ? null
          : (chartErrorMessage ?? this.chartErrorMessage),
    );
  }
}

class DeviceDetailsNotifier extends Notifier<DeviceDetailsState> {
  final String deviceId;

  DeviceDetailsNotifier(this.deviceId);

  StreamSubscription<WsConnectionStatus>? _wsStatusSub;
  StreamSubscription<WsTelemetryEvent>? _wsTelemetrySub;
  StreamSubscription<WsAttributeEvent>? _wsAttrSub;
  Timer? _heartbeatTimer;
  Timer? _demoTimer;
  int _demoTick = 0;

  @override
  DeviceDetailsState build() {
    final ws = ref.read(thingsBoardWsProvider);
    _wsStatusSub = ws.statusStream.listen((status) {
      state = state.copyWith(wsStatus: status);
    });
    _wsTelemetrySub = ws.telemetryStream.listen(_onWsTelemetry);
    _wsAttrSub = ws.attributeStream.listen(_onWsAttributes);

    _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _reevaluateConnectivity();
    });

    ref.onDispose(() {
      _wsStatusSub?.cancel();
      _wsTelemetrySub?.cancel();
      _wsAttrSub?.cancel();
      _heartbeatTimer?.cancel();
      _demoTimer?.cancel();
    });

    final cached = ref
        .read(devicesProvider)
        .devices
        .where((d) => d.device.id == deviceId)
        .firstOrNull;

    Future.microtask(refresh);

    return DeviceDetailsState(
      isLoading: cached == null,
      device: cached?.device,
      isOnline: cached?.isOnline ?? false,
      lastCommunicationMs: cached?.lastCommunicationMs,
      wsStatus: ws.currentStatus,
      latestTelemetry: cached?.latestTelemetry ?? const DeviceLatestTelemetry(),
      attributes: cached?.attributes ?? const {},
      attackPrediction:
          cached?.attackPrediction ?? const AttackPredictionInfo.none(),
      numericKeys: cached?.latestTelemetry.numericKeys ?? const [],
      selectedKey: cached?.latestTelemetry.numericKeys.firstOrNull,
    );
  }

  Future<void> refresh() async {
    if (ref.read(authProvider).isDemoMode) {
      _loadDemoDetails();
      return;
    }
    state = state.copyWith(isLoading: true, clearError: true);

    final api = ref.read(thingsBoardApiProvider);
    final settings = ref.read(settingsProvider);

    try {
      final results = await Future.wait([
        api.getDeviceInfo(deviceId),
        api.getLatestTelemetry(deviceId),
        api.getTelemetryKeys(deviceId).catchError((_) => <String>[]),
        api.getAllAttributes(deviceId).catchError((_) => <String, dynamic>{}),
      ]);

      final device = results[0] as TbDeviceInfo;
      final latest = results[1] as DeviceLatestTelemetry;
      final allKeys = results[2] as List<String>;
      final attrs = results[3] as Map<String, dynamic>;

      final numeric = <String>{
        ...latest.numericKeys,
        for (final k in allKeys)
          if (latest.values[k] == null || latest.values[k]!.isNumeric) k,
      }.toList()
        ..sort();

      final conn = ConnectivityHelper.evaluate(
        device: device,
        latestTelemetryTs: latest.latestTimestamp,
        timeoutSeconds: settings.heartbeatTimeoutSeconds,
        enforceHeartbeatTimeout: settings.enforceHeartbeatTimeout,
      );

      final prediction = AttackPredictionHelper.extract(
        telemetry: latest,
        attributes: attrs,
        customKey: settings.attackPredictionKey,
      );

      final selectedKey = (state.selectedKey != null &&
              numeric.contains(state.selectedKey))
          ? state.selectedKey
          : numeric.firstOrNull;

      state = state.copyWith(
        isLoading: false,
        device: device,
        isOnline: conn.isOnline,
        lastCommunicationMs: conn.lastCommunicationMs,
        latestTelemetry: latest,
        attributes: attrs,
        attackPrediction: prediction,
        numericKeys: numeric,
        selectedKey: selectedKey,
        clearError: true,
      );

      final auth = ref.read(authProvider);
      final token = api.currentTokens?.token ?? auth.tokens?.token;
      if (token != null && token.isNotEmpty) {
        final existingIds = ref
            .read(devicesProvider)
            .devices
            .map((e) => e.device.id)
            .toSet();
        await ref.read(thingsBoardWsProvider).connectAndSubscribe(
          wsUri: settings.webSocketUri,
          token: token,
          deviceIds: {...existingIds, deviceId},
        );
      }

      if (selectedKey != null) {
        await _loadHistory(selectedKey, state.timeWindow);
      } else {
        state = state.copyWith(historyPoints: const []);
      }
    } on ThingsBoardException catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> selectKey(String key) async {
    if (key == state.selectedKey) return;
    state = state.copyWith(selectedKey: key);
    await _loadHistory(key, state.timeWindow);
  }

  Future<void> selectTimeWindow(TelemetryTimeWindow window) async {
    if (window == state.timeWindow) return;
    state = state.copyWith(timeWindow: window);
    final key = state.selectedKey;
    if (key != null) {
      await _loadHistory(key, window);
    }
  }

  Future<void> _loadHistory(String key, TelemetryTimeWindow window) async {
    if (ref.read(authProvider).isDemoMode) {
      state = state.copyWith(
        isChartLoading: false,
        historyPoints: _generateDemoHistory(key, window),
        clearChartError: true,
      );
      return;
    }
    state = state.copyWith(isChartLoading: true, clearChartError: true);

    final api = ref.read(thingsBoardApiProvider);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final startMs = nowMs - window.duration.inMilliseconds;

    try {
      final map = await api.getHistoricalTelemetry(
        deviceId,
        keys: [key],
        startTs: startMs,
        endTs: nowMs,
        limit: 200,
      );
      final rawPoints = map[key] ?? const <TelemetryPoint>[];
      final numericPoints = rawPoints.where((p) => p.isNumeric).toList();

      state = state.copyWith(
        isChartLoading: false,
        historyPoints: numericPoints,
        clearChartError: true,
      );
    } on ThingsBoardException catch (e) {
      state = state.copyWith(
        isChartLoading: false,
        chartErrorMessage: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        isChartLoading: false,
        chartErrorMessage: e.toString(),
      );
    }
  }

  void _onWsTelemetry(WsTelemetryEvent event) {
    if (event.deviceId != deviceId || event.updates.isEmpty) return;

    final merged = state.latestTelemetry.merge(event.updates);
    final settings = ref.read(settingsProvider);
    final device = state.device;

    bool isOnline = state.isOnline;
    int? lastComm = merged.latestTimestamp ?? state.lastCommunicationMs;
    if (device != null) {
      final conn = ConnectivityHelper.evaluate(
        device: device,
        latestTelemetryTs: merged.latestTimestamp,
        timeoutSeconds: settings.heartbeatTimeoutSeconds,
        enforceHeartbeatTimeout: settings.enforceHeartbeatTimeout,
      );
      isOnline = conn.isOnline;
      lastComm = conn.lastCommunicationMs;
    }

    final prediction = AttackPredictionHelper.extract(
      telemetry: merged,
      attributes: state.attributes,
      customKey: settings.attackPredictionKey,
    );

    final updatedKeys = <String>{
      ...state.numericKeys,
      ...merged.numericKeys,
    }.toList()
      ..sort();

    final activeKey = state.selectedKey ?? updatedKeys.firstOrNull;
    var history = state.historyPoints;

    if (activeKey != null && event.updates.containsKey(activeKey)) {
      final incoming = event.updates[activeKey]!;
      if (incoming.isNumeric) {
        final cutoffMs = DateTime.now().millisecondsSinceEpoch -
            state.timeWindow.duration.inMilliseconds;
        final nextHistory = history
            .where((p) => p.ts >= cutoffMs && p.ts != incoming.ts)
            .toList()
          ..add(incoming)
          ..sort((a, b) => a.ts.compareTo(b.ts));
        history = nextHistory;
      }
    }

    state = state.copyWith(
      latestTelemetry: merged,
      isOnline: isOnline,
      lastCommunicationMs: lastComm,
      attackPrediction: prediction,
      numericKeys: updatedKeys,
      selectedKey: activeKey,
      historyPoints: history,
    );
  }

  void _onWsAttributes(WsAttributeEvent event) {
    if (event.deviceId != deviceId || event.attributes.isEmpty) return;
    final mergedAttrs = {...state.attributes, ...event.attributes};
    final settings = ref.read(settingsProvider);
    final prediction = AttackPredictionHelper.extract(
      telemetry: state.latestTelemetry,
      attributes: mergedAttrs,
      customKey: settings.attackPredictionKey,
    );
    state = state.copyWith(
      attributes: mergedAttrs,
      attackPrediction: prediction,
    );
  }

  void _reevaluateConnectivity() {
    final device = state.device;
    if (device == null) return;
    final settings = ref.read(settingsProvider);
    final conn = ConnectivityHelper.evaluate(
      device: device,
      latestTelemetryTs: state.latestTelemetry.latestTimestamp,
      timeoutSeconds: settings.heartbeatTimeoutSeconds,
      enforceHeartbeatTimeout: settings.enforceHeartbeatTimeout,
    );
    if (conn.isOnline != state.isOnline) {
      state = state.copyWith(
        isOnline: conn.isOnline,
        lastCommunicationMs: conn.lastCommunicationMs,
      );
    }
  }

  void _loadDemoDetails() {
    final key = state.selectedKey ?? state.numericKeys.firstOrNull;
    state = state.copyWith(
      isLoading: false,
      wsStatus: WsConnectionStatus.connected,
      selectedKey: key,
      historyPoints:
          key != null ? _generateDemoHistory(key, state.timeWindow) : const [],
      clearError: true,
    );

    _demoTimer?.cancel();
    if (!state.isOnline) return;
    _demoTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!ref.read(authProvider).isDemoMode) {
        _demoTimer?.cancel();
        return;
      }
      _demoTick++;
      final ts = DateTime.now().millisecondsSinceEpoch;
      final updates = <String, TelemetryPoint>{};
      for (final k in state.numericKeys) {
        if (k == 'attack_confidence') continue;
        final base = _demoBaseValue(k);
        final val = base + math.sin((_demoTick + k.length) * 0.45) * (base * 0.05);
        updates[k] = TelemetryPoint(ts: ts, value: val.toStringAsFixed(2));
      }
      if (updates.isNotEmpty) {
        _onWsTelemetry(WsTelemetryEvent(deviceId: deviceId, updates: updates));
      }
    });
  }

  List<TelemetryPoint> _generateDemoHistory(
    String key,
    TelemetryTimeWindow window,
  ) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final totalMs = window.duration.inMilliseconds;
    const count = 24;
    final step = totalMs ~/ count;
    final base = _demoBaseValue(key);
    return List.generate(count, (i) {
      final ts = nowMs - totalMs + (i * step);
      final val = base + math.sin(i * 0.45) * (base * 0.06);
      return TelemetryPoint(ts: ts, value: val.toStringAsFixed(2));
    });
  }

  double _demoBaseValue(String key) {
    switch (key) {
      case 'temperature':
        return 24.2;
      case 'humidity':
        return 51.5;
      case 'voltage':
        return deviceId.contains('garage') ? 231.0 : 3.29;
      case 'power':
        return 410.0;
      case 'current':
        return 1.78;
      case 'moisture':
        return 38.0;
      case 'attack_confidence':
        return deviceId.contains('garage') ? 0.91 : 0.96;
      default:
        return 25.0;
    }
  }
}

final deviceDetailsProvider = NotifierProvider.family
    .autoDispose<DeviceDetailsNotifier, DeviceDetailsState, String>(
  DeviceDetailsNotifier.new,
);
