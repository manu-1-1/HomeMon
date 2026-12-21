import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/auth_models.dart';

/// Persists ThingsBoard JWT access and refresh tokens securely on device.
class TokenStorage {
  static const _keyToken = 'tb_jwt_token';
  static const _keyRefreshToken = 'tb_jwt_refresh_token';

  final FlutterSecureStorage _storage;

  const TokenStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  Future<AuthTokens?> readTokens() async {
    final token = await _storage.read(key: _keyToken);
    final refreshToken = await _storage.read(key: _keyRefreshToken);
    if (token == null || token.isEmpty || refreshToken == null || refreshToken.isEmpty) {
      return null;
    }
    return AuthTokens(token: token, refreshToken: refreshToken);
  }

  Future<void> saveTokens(AuthTokens tokens) async {
    await _storage.write(key: _keyToken, value: tokens.token);
    await _storage.write(key: _keyRefreshToken, value: tokens.refreshToken);
  }

  Future<void> clearTokens() async {
    await _storage.delete(key: _keyToken);
    await _storage.delete(key: _keyRefreshToken);
  }
}
