import 'package:flutter/foundation.dart';

/// Device information returned by ThingsBoard `/api/tenant/deviceInfos`,
/// `/api/customer/{customerId}/deviceInfos`, and `/api/device/info/{deviceId}`.
@immutable
class TbDeviceInfo {
  final String id;
  final String name;
  final String type;
  final String? label;
  final String? deviceProfileName;
  final String? customerTitle;
  final int? createdTime;
  final bool? active;
  final int? lastActivityTime;
  final int? lastConnectTime;
  final int? lastDisconnectTime;

  const TbDeviceInfo({
    required this.id,
    required this.name,
    required this.type,
    this.label,
    this.deviceProfileName,
    this.customerTitle,
    this.createdTime,
    this.active,
    this.lastActivityTime,
    this.lastConnectTime,
    this.lastDisconnectTime,
  });

  String get displayType =>
      (deviceProfileName != null && deviceProfileName!.trim().isNotEmpty)
          ? deviceProfileName!
          : type;

  factory TbDeviceInfo.fromJson(Map<String, dynamic> json) {
    final idRaw = json['id'];
    final id = idRaw is Map<String, dynamic>
        ? (idRaw['id'] as String? ?? '')
        : (idRaw?.toString() ?? '');
    final name = json['name'] as String?;
    if (id.isEmpty || name == null) {
      throw const FormatException('Invalid DeviceInfo payload from ThingsBoard');
    }

    int? parseInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    bool? parseBool(dynamic v) {
      if (v is bool) return v;
      if (v is String) {
        if (v.toLowerCase() == 'true') return true;
        if (v.toLowerCase() == 'false') return false;
      }
      return null;
    }

    return TbDeviceInfo(
      id: id,
      name: name,
      type: (json['type'] as String?) ?? 'default',
      label: json['label'] as String?,
      deviceProfileName: json['deviceProfileName'] as String?,
      customerTitle: json['customerTitle'] as String?,
      createdTime: parseInt(json['createdTime']),
      active: parseBool(json['active']),
      lastActivityTime: parseInt(json['lastActivityTime']),
      lastConnectTime: parseInt(json['lastConnectTime']),
      lastDisconnectTime: parseInt(json['lastDisconnectTime']),
    );
  }
}
