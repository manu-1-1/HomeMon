import '../../models/telemetry_model.dart';

class AttackPredictionInfo {
  final bool hasData;
  final bool isAttack;
  final String label;
  final String? confidenceText;
  final String? sourceKey;
  final int? timestampMs;

  const AttackPredictionInfo({
    required this.hasData,
    required this.isAttack,
    required this.label,
    this.confidenceText,
    this.sourceKey,
    this.timestampMs,
  });

  const AttackPredictionInfo.none()
      : hasData = false,
        isAttack = false,
        label = 'No data',
        confidenceText = null,
        sourceKey = null,
        timestampMs = null;
}

/// Extracts attack prediction state produced by a ThingsBoard Rule Chain
/// (from device telemetry or attributes).
class AttackPredictionHelper {
  AttackPredictionHelper._();

  static const List<String> _preferredKeys = [
    'attack_prediction',
    'attackprediction',
    'prediction',
    'attack_type',
    'attacktype',
    'attack_detected',
    'attackdetected',
    'is_attack',
    'isattack',
    'attack',
    'threat',
    'anomaly',
    'predicted_class',
    'attack_label',
  ];

  static const List<String> _confidenceKeys = [
    'attack_confidence',
    'confidence',
    'attack_probability',
    'probability',
    'attack_score',
    'score',
  ];

  static AttackPredictionInfo extract({
    required DeviceLatestTelemetry telemetry,
    Map<String, dynamic> attributes = const {},
    String? customKey,
  }) {
    // Combine telemetry points and attribute values into a lookup map.
    final combined = <String, _RawField>{};
    for (final entry in attributes.entries) {
      combined[entry.key] = _RawField(entry.key, entry.value, null);
    }
    for (final entry in telemetry.values.entries) {
      combined[entry.key] =
          _RawField(entry.key, entry.value.value, entry.value.ts);
    }

    if (combined.isEmpty) {
      return const AttackPredictionInfo.none();
    }

    _RawField? matched = _findByKey(combined, customKey);
    if (matched == null) {
      for (final candidate in _preferredKeys) {
        matched = _findByKey(combined, candidate);
        if (matched != null) break;
      }
    }
    if (matched == null) {
      for (final entry in combined.entries) {
        final lower = entry.key.toLowerCase();
        if ((lower.contains('attack') || lower.contains('predict')) &&
            !lower.contains('confidence') &&
            !lower.contains('prob') &&
            !lower.contains('score')) {
          matched = entry.value;
          break;
        }
      }
    }

    if (matched == null || matched.value == null) {
      return const AttackPredictionInfo.none();
    }

    final confidence = _findConfidence(combined);
    final parsed = _interpretPrediction(matched.value);

    return AttackPredictionInfo(
      hasData: true,
      isAttack: parsed.isAttack,
      label: parsed.label,
      confidenceText: confidence,
      sourceKey: matched.key,
      timestampMs: matched.ts,
    );
  }

  static _RawField? _findByKey(Map<String, _RawField> map, String? key) {
    if (key == null || key.trim().isEmpty) return null;
    final target = key.trim().toLowerCase();
    for (final entry in map.entries) {
      if (entry.key.toLowerCase() == target) {
        return entry.value;
      }
    }
    return null;
  }

  static String? _findConfidence(Map<String, _RawField> map) {
    for (final key in _confidenceKeys) {
      final field = _findByKey(map, key);
      if (field != null && field.value != null) {
        final numVal = double.tryParse(field.value.toString().trim());
        if (numVal != null) {
          if (numVal >= 0 && numVal <= 1.0) {
            return '${(numVal * 100).toStringAsFixed(0)}%';
          }
          return numVal.toStringAsFixed(2);
        }
        return field.value.toString();
      }
    }
    return null;
  }

  static ({bool isAttack, String label}) _interpretPrediction(dynamic raw) {
    if (raw is bool) {
      return (
        isAttack: raw,
        label: raw ? 'Attack Detected' : 'Normal',
      );
    }

    final text = raw.toString().trim();
    final lower = text.toLowerCase();

    if (lower == '0' ||
        lower == 'false' ||
        lower == 'normal' ||
        lower == 'benign' ||
        lower == 'safe' ||
        lower == 'none' ||
        lower == 'no' ||
        lower == 'ok') {
      return (
        isAttack: false,
        label: (lower == '0' || lower == 'false') ? 'Normal' : text,
      );
    }

    if (lower == '1' || lower == 'true') {
      return (isAttack: true, label: 'Attack Detected');
    }

    final numVal = double.tryParse(text);
    if (numVal != null) {
      final attack = numVal >= 0.5;
      return (
        isAttack: attack,
        label: attack ? 'Attack ($text)' : 'Normal ($text)',
      );
    }

    // Any other non-empty class string (e.g. "DDoS", "MITM", "PortScan").
    return (isAttack: true, label: text);
  }
}

class _RawField {
  final String key;
  final dynamic value;
  final int? ts;

  const _RawField(this.key, this.value, this.ts);
}
