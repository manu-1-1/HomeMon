import '../../models/device_model.dart';

enum ConnectivitySource {
  thingsboardActive,
  heartbeatTimeout,
}

class DeviceConnectivityResult {
  final bool isOnline;
  final ConnectivitySource source;
  final int? lastCommunicationMs;

  const DeviceConnectivityResult({
    required this.isOnline,
    required this.source,
    required this.lastCommunicationMs,
  });
}

/// Evaluates whether a device is online using ThingsBoard's `active` status
/// when available, or falling back to a configurable telemetry heartbeat timeout.
class ConnectivityHelper {
  ConnectivityHelper._();

  static DeviceConnectivityResult evaluate({
    required TbDeviceInfo device,
    int? latestTelemetryTs,
    required int timeoutSeconds,
    bool enforceHeartbeatTimeout = false,
    DateTime? now,
  }) {
    final lastActivity =
        (device.lastActivityTime != null && device.lastActivityTime! > 0)
            ? device.lastActivityTime
            : null;
    final telemetryTs =
        (latestTelemetryTs != null && latestTelemetryTs > 0)
            ? latestTelemetryTs
            : null;

    int? lastComm;
    if (lastActivity != null && telemetryTs != null) {
      lastComm = lastActivity > telemetryTs ? lastActivity : telemetryTs;
    } else {
      lastComm = telemetryTs ?? lastActivity;
    }

    if (!enforceHeartbeatTimeout && device.active != null) {
      return DeviceConnectivityResult(
        isOnline: device.active!,
        source: ConnectivitySource.thingsboardActive,
        lastCommunicationMs: lastComm,
      );
    }

    if (lastComm == null) {
      return const DeviceConnectivityResult(
        isOnline: false,
        source: ConnectivitySource.heartbeatTimeout,
        lastCommunicationMs: null,
      );
    }

    final currentMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final elapsedMs = currentMs - lastComm;
    final isWithinTimeout = elapsedMs <= timeoutSeconds * 1000;

    return DeviceConnectivityResult(
      isOnline: isWithinTimeout,
      source: ConnectivitySource.heartbeatTimeout,
      lastCommunicationMs: lastComm,
    );
  }
}
