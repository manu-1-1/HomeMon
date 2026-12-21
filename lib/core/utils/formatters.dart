import 'package:intl/intl.dart';

/// Formatting helpers for timestamps and telemetry values.
class Formatters {
  Formatters._();

  static final DateFormat _dateTimeFmt = DateFormat('yyyy-MM-dd HH:mm:ss');
  static final DateFormat _timeFmt = DateFormat('HH:mm:ss');

  static String formatTimestamp(int? epochMs) {
    if (epochMs == null || epochMs <= 0) return 'Never';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
    return _dateTimeFmt.format(dt);
  }

  static String formatShortTime(int? epochMs) {
    if (epochMs == null || epochMs <= 0) return '--:--:--';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
    return _timeFmt.format(dt);
  }

  static String formatRelativeTime(int? epochMs, {DateTime? now}) {
    if (epochMs == null || epochMs <= 0) return 'No data';
    final current = now ?? DateTime.now();
    final diff = current.difference(
      DateTime.fromMillisecondsSinceEpoch(epochMs),
    );
    if (diff.isNegative || diff.inSeconds < 2) return 'Just now';
    if (diff.inSeconds < 60) return '${diff.inSeconds}s ago';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  static String formatTelemetryValue(dynamic value) {
    if (value == null) return '--';
    if (value is num) {
      if (value is int || value == value.roundToDouble()) {
        return value.toInt().toString();
      }
      return value.toStringAsFixed(2);
    }
    final str = value.toString().trim();
    final parsed = double.tryParse(str);
    if (parsed != null) {
      if (parsed == parsed.roundToDouble() && !str.contains('.')) {
        return parsed.toInt().toString();
      }
      return parsed.toStringAsFixed(2);
    }
    return str;
  }

  static double? tryParseDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString().trim());
  }
}
