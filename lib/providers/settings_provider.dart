import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_settings.dart';

/// SharedPreferences instance overridden at app startup in `main.dart`.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('sharedPreferencesProvider must be overridden');
});

class SettingsNotifier extends Notifier<AppSettings> {
  static const _keyBaseUrl = 'tb_base_url';
  static const _keyHeartbeatTimeout = 'tb_heartbeat_timeout_s';
  static const _keyEnforceHeartbeat = 'tb_enforce_heartbeat';
  static const _keyAttackPrediction = 'tb_attack_prediction_key';

  @override
  AppSettings build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return AppSettings(
      baseUrl: prefs.getString(_keyBaseUrl) ?? AppSettings.defaultBaseUrl,
      heartbeatTimeoutSeconds: prefs.getInt(_keyHeartbeatTimeout) ??
          AppSettings.defaultHeartbeatTimeoutSeconds,
      enforceHeartbeatTimeout: prefs.getBool(_keyEnforceHeartbeat) ?? false,
      attackPredictionKey: prefs.getString(_keyAttackPrediction) ?? '',
    );
  }

  Future<void> updateBaseUrl(String rawUrl) async {
    final normalized = AppSettings.normalizeUrl(rawUrl);
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_keyBaseUrl, normalized);
    state = state.copyWith(baseUrl: normalized);
  }

  Future<void> updateHeartbeatTimeout(int seconds) async {
    final clamped = seconds.clamp(5, 3600);
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setInt(_keyHeartbeatTimeout, clamped);
    state = state.copyWith(heartbeatTimeoutSeconds: clamped);
  }

  Future<void> setEnforceHeartbeatTimeout(bool enforce) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setBool(_keyEnforceHeartbeat, enforce);
    state = state.copyWith(enforceHeartbeatTimeout: enforce);
  }

  Future<void> updateAttackPredictionKey(String key) async {
    final cleaned = key.trim();
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_keyAttackPrediction, cleaned);
    state = state.copyWith(attackPredictionKey: cleaned);
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
