import 'package:flutter/foundation.dart';

import '../core/utils/formatters.dart';

/// A single ThingsBoard time-series data point.
@immutable
class TelemetryPoint {
  final int ts;
  final dynamic value;

  const TelemetryPoint({
    required this.ts,
    required this.value,
  });

  double? get numericValue => Formatters.tryParseDouble(value);

  bool get isNumeric => numericValue != null;

  String get formattedValue => Formatters.formatTelemetryValue(value);
}

/// Parses ThingsBoard REST timeseries response:
/// `{ "temperature": [{"ts": 1709900400000, "value": "21.4"}] }`.
Map<String, List<TelemetryPoint>> parseRestTimeseriesResponse(dynamic data) {
  if (data is! Map<String, dynamic>) {
    throw const FormatException('Expected JSON object for timeseries response');
  }

  final result = <String, List<TelemetryPoint>>{};
  for (final entry in data.entries) {
    final rawList = entry.value;
    if (rawList is! List) continue;
    final points = <TelemetryPoint>[];
    for (final item in rawList) {
      if (item is Map<String, dynamic>) {
        final rawTs = item['ts'];
        final ts = rawTs is int
            ? rawTs
            : (rawTs is num ? rawTs.toInt() : int.tryParse('$rawTs'));
        if (ts != null) {
          points.add(TelemetryPoint(ts: ts, value: item['value']));
        }
      }
    }
    points.sort((a, b) => a.ts.compareTo(b.ts));
    result[entry.key] = points;
  }
  return result;
}

/// Latest telemetry snapshot for a single device.
@immutable
class DeviceLatestTelemetry {
  final Map<String, TelemetryPoint> values;

  const DeviceLatestTelemetry([this.values = const {}]);

  bool get isEmpty => values.isEmpty;
  bool get isNotEmpty => values.isNotEmpty;

  int? get latestTimestamp {
    int? maxTs;
    for (final point in values.values) {
      if (maxTs == null || point.ts > maxTs) {
        maxTs = point.ts;
      }
    }
    return maxTs;
  }

  List<String> get numericKeys {
    final keys = values.entries
        .where((e) => e.value.isNumeric)
        .map((e) => e.key)
        .toList()
      ..sort();
    return keys;
  }

  List<MapEntry<String, TelemetryPoint>> get sortedEntries {
    final entries = values.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries;
  }

  /// Picks up to [maxCount] representative entries (prioritizing numeric metrics)
  /// for compact dashboard device cards.
  List<MapEntry<String, TelemetryPoint>> topHighlights({int maxCount = 2}) {
    final numeric = values.entries.where((e) => e.value.isNumeric).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    if (numeric.length >= maxCount) {
      return numeric.take(maxCount).toList();
    }
    final others = values.entries.where((e) => !e.value.isNumeric).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return [...numeric, ...others].take(maxCount).toList();
  }

  DeviceLatestTelemetry merge(Map<String, TelemetryPoint> updates) {
    if (updates.isEmpty) return this;
    final next = Map<String, TelemetryPoint>.from(values);
    for (final entry in updates.entries) {
      final existing = next[entry.key];
      if (existing == null || entry.value.ts >= existing.ts) {
        next[entry.key] = entry.value;
      }
    }
    return DeviceLatestTelemetry(next);
  }
}
