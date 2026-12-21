import 'dart:async';

import 'package:dio/dio.dart';

import '../models/auth_models.dart';
import '../models/device_model.dart';
import '../models/telemetry_model.dart';
import 'thingsboard_exception.dart';
import 'token_storage.dart';

/// Dedicated REST API client for ThingsBoard Edge.
class ThingsBoardApiService {
  final Dio _dio;
  final TokenStorage tokenStorage;
  final void Function()? onSessionExpired;

  AuthTokens? _tokens;
  Completer<AuthTokens?>? _refreshCompleter;

  ThingsBoardApiService({
    required String baseUrl,
    required this.tokenStorage,
    this.onSessionExpired,
    Dio? dio,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: baseUrl,
                connectTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 12),
                headers: const {
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                },
              ),
            ) {
    _dio.options.baseUrl = baseUrl;
    _dio.interceptors.add(
      QueuedInterceptorsWrapper(
        onRequest: _onRequest,
        onError: _onError,
      ),
    );
  }

  String get baseUrl => _dio.options.baseUrl;

  void updateBaseUrl(String baseUrl) {
    _dio.options.baseUrl = baseUrl;
  }

  void setTokens(AuthTokens? tokens) {
    _tokens = tokens;
  }

  AuthTokens? get currentTokens => _tokens;

  void _onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final path = options.path;
    final isAuthEndpoint =
        path.endsWith('/api/auth/login') || path.endsWith('/api/auth/token');
    if (!isAuthEndpoint && _tokens != null) {
      options.headers['X-Authorization'] = 'Bearer ${_tokens!.token}';
    }
    handler.next(options);
  }

  Future<void> _onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final path = err.requestOptions.path;
    final isAuthEndpoint =
        path.endsWith('/api/auth/login') || path.endsWith('/api/auth/token');
    final alreadyRetried = err.requestOptions.extra['_retried'] == true;

    if (err.response?.statusCode == 401 && !isAuthEndpoint && !alreadyRetried) {
      final refreshed = await _refreshTokensSafely();
      if (refreshed != null) {
        final req = err.requestOptions;
        req.headers['X-Authorization'] = 'Bearer ${refreshed.token}';
        req.extra['_retried'] = true;
        try {
          final response = await _dio.fetch<dynamic>(req);
          handler.resolve(response);
          return;
        } on DioException catch (retryErr) {
          handler.next(retryErr);
          return;
        }
      } else {
        onSessionExpired?.call();
      }
    }
    handler.next(err);
  }

  Future<AuthTokens?> _refreshTokensSafely() async {
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }
    final refreshToken = _tokens?.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      return null;
    }

    final completer = Completer<AuthTokens?>();
    _refreshCompleter = completer;

    try {
      final response = await _dio.post<dynamic>(
        '/api/auth/token',
        data: {'refreshToken': refreshToken},
      );
      final map = _requireMap(response.data);
      final newTokens = AuthTokens.fromJson(map);
      _tokens = newTokens;
      await tokenStorage.saveTokens(newTokens);
      completer.complete(newTokens);
      return newTokens;
    } catch (_) {
      _tokens = null;
      await tokenStorage.clearTokens();
      completer.complete(null);
      return null;
    } finally {
      _refreshCompleter = null;
    }
  }

  /// Authenticates with `POST /api/auth/login`.
  Future<AuthTokens> login({
    required String username,
    required String password,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        '/api/auth/login',
        data: {
          'username': username.trim(),
          'password': password,
        },
      );
      final map = _requireMap(response.data);
      final tokens = AuthTokens.fromJson(map);
      _tokens = tokens;
      await tokenStorage.saveTokens(tokens);
      return tokens;
    } on DioException catch (e) {
      throw ThingsBoardException.fromDioException(e, baseUrl: baseUrl);
    } on FormatException catch (e) {
      throw ThingsBoardException(
        ThingsBoardErrorKind.invalidResponse,
        e.message,
        cause: e,
      );
    }
  }

  /// Fetches the authenticated user via `GET /api/auth/user`.
  Future<TbUser> getCurrentUser() async {
    try {
      final response = await _dio.get<dynamic>('/api/auth/user');
      return TbUser.fromJson(_requireMap(response.data));
    } on DioException catch (e) {
      throw ThingsBoardException.fromDioException(e, baseUrl: baseUrl);
    } on FormatException catch (e) {
      throw ThingsBoardException(
        ThingsBoardErrorKind.invalidResponse,
        e.message,
        cause: e,
      );
    }
  }

  /// Lists all devices visible to [user] via `/api/tenant/deviceInfos`
  /// or `/api/customer/{customerId}/deviceInfos`.
  Future<List<TbDeviceInfo>> getDevices({
    required TbUser user,
    int pageSize = 100,
    int maxPages = 5,
  }) async {
    final endpoint = (user.authority == UserAuthority.customerUser &&
            user.customerId != null)
        ? '/api/customer/${user.customerId}/deviceInfos'
        : '/api/tenant/deviceInfos';

    final devices = <TbDeviceInfo>[];
    var page = 0;
    var hasNext = true;

    try {
      while (hasNext && page < maxPages) {
        final response = await _dio.get<dynamic>(
          endpoint,
          queryParameters: {
            'pageSize': pageSize,
            'page': page,
            'sortProperty': 'name',
            'sortOrder': 'ASC',
          },
        );
        final map = _requireMap(response.data);
        final data = map['data'];
        if (data is! List) {
          throw const FormatException('Missing "data" array in DeviceInfo response');
        }
        for (final item in data) {
          if (item is Map<String, dynamic>) {
            devices.add(TbDeviceInfo.fromJson(item));
          } else {
            throw const FormatException('Invalid item inside DeviceInfo data array');
          }
        }
        hasNext = map['hasNext'] == true;
        page++;
      }
      return devices;
    } on DioException catch (e) {
      throw ThingsBoardException.fromDioException(e, baseUrl: baseUrl);
    } on FormatException catch (e) {
      throw ThingsBoardException(
        ThingsBoardErrorKind.invalidResponse,
        e.message,
        cause: e,
      );
    }
  }

  /// Fetches a single device's info via `GET /api/device/info/{deviceId}`.
  Future<TbDeviceInfo> getDeviceInfo(String deviceId) async {
    try {
      final response = await _dio.get<dynamic>('/api/device/info/$deviceId');
      return TbDeviceInfo.fromJson(_requireMap(response.data));
    } on DioException catch (e) {
      throw ThingsBoardException.fromDioException(e, baseUrl: baseUrl);
    } on FormatException catch (e) {
      throw ThingsBoardException(
        ThingsBoardErrorKind.invalidResponse,
        e.message,
        cause: e,
      );
    }
  }

  /// Lists all timeseries telemetry keys for a device via
  /// `GET /api/plugins/telemetry/DEVICE/{deviceId}/keys/timeseries`.
  Future<List<String>> getTelemetryKeys(String deviceId) async {
    try {
      final response = await _dio.get<dynamic>(
        '/api/plugins/telemetry/DEVICE/$deviceId/keys/timeseries',
      );
      final data = response.data;
      if (data is! List) {
        throw const FormatException('Expected array of telemetry keys');
      }
      return data.map((e) => e.toString()).toList();
    } on DioException catch (e) {
      throw ThingsBoardException.fromDioException(e, baseUrl: baseUrl);
    } on FormatException catch (e) {
      throw ThingsBoardException(
        ThingsBoardErrorKind.invalidResponse,
        e.message,
        cause: e,
      );
    }
  }

  /// Fetches latest telemetry values via
  /// `GET /api/plugins/telemetry/DEVICE/{deviceId}/values/timeseries`.
  Future<DeviceLatestTelemetry> getLatestTelemetry(
    String deviceId, {
    List<String>? keys,
  }) async {
    try {
      final query = <String, dynamic>{};
      if (keys != null && keys.isNotEmpty) {
        query['keys'] = keys.join(',');
      }
      final response = await _dio.get<dynamic>(
        '/api/plugins/telemetry/DEVICE/$deviceId/values/timeseries',
        queryParameters: query.isEmpty ? null : query,
      );
      final parsed = parseRestTimeseriesResponse(response.data);
      final latest = <String, TelemetryPoint>{};
      for (final entry in parsed.entries) {
        if (entry.value.isNotEmpty) {
          latest[entry.key] = entry.value.last;
        }
      }
      return DeviceLatestTelemetry(latest);
    } on DioException catch (e) {
      throw ThingsBoardException.fromDioException(e, baseUrl: baseUrl);
    } on FormatException catch (e) {
      throw ThingsBoardException(
        ThingsBoardErrorKind.invalidResponse,
        e.message,
        cause: e,
      );
    }
  }

  /// Fetches historical telemetry values via
  /// `GET /api/plugins/telemetry/DEVICE/{deviceId}/values/timeseries`.
  Future<Map<String, List<TelemetryPoint>>> getHistoricalTelemetry(
    String deviceId, {
    required List<String> keys,
    required int startTs,
    required int endTs,
    int limit = 200,
    String agg = 'NONE',
    int? interval,
    String orderBy = 'ASC',
  }) async {
    if (keys.isEmpty) return const {};
    try {
      final query = <String, dynamic>{
        'keys': keys.join(','),
        'startTs': startTs,
        'endTs': endTs,
        'limit': limit,
        'agg': agg,
        'orderBy': orderBy,
      };
      if (agg != 'NONE' && interval != null) {
        query['interval'] = interval;
      }
      final response = await _dio.get<dynamic>(
        '/api/plugins/telemetry/DEVICE/$deviceId/values/timeseries',
        queryParameters: query,
      );
      return parseRestTimeseriesResponse(response.data);
    } on DioException catch (e) {
      throw ThingsBoardException.fromDioException(e, baseUrl: baseUrl);
    } on FormatException catch (e) {
      throw ThingsBoardException(
        ThingsBoardErrorKind.invalidResponse,
        e.message,
        cause: e,
      );
    }
  }

  /// Fetches SERVER_SCOPE attributes (e.g., `active`, `lastActivityTime`) via
  /// `GET /api/plugins/telemetry/DEVICE/{deviceId}/values/attributes/SERVER_SCOPE`.
  Future<Map<String, dynamic>> getServerAttributes(
    String deviceId, {
    List<String>? keys,
  }) async {
    try {
      final query = <String, dynamic>{};
      if (keys != null && keys.isNotEmpty) {
        query['keys'] = keys.join(',');
      }
      final response = await _dio.get<dynamic>(
        '/api/plugins/telemetry/DEVICE/$deviceId/values/attributes/SERVER_SCOPE',
        queryParameters: query.isEmpty ? null : query,
      );
      final data = response.data;
      if (data is! List) {
        throw const FormatException('Expected array of attributes');
      }
      final result = <String, dynamic>{};
      for (final item in data) {
        if (item is Map<String, dynamic>) {
          final key = item['key'] as String?;
          if (key != null) {
            result[key] = item['value'];
          }
        }
      }
      return result;
    } on DioException catch (e) {
      throw ThingsBoardException.fromDioException(e, baseUrl: baseUrl);
    } on FormatException catch (e) {
      throw ThingsBoardException(
        ThingsBoardErrorKind.invalidResponse,
        e.message,
        cause: e,
      );
    }
  }

  /// Fetches all attributes across all scopes via
  /// `GET /api/plugins/telemetry/DEVICE/{deviceId}/values/attributes`.
  Future<Map<String, dynamic>> getAllAttributes(String deviceId) async {
    try {
      final response = await _dio.get<dynamic>(
        '/api/plugins/telemetry/DEVICE/$deviceId/values/attributes',
      );
      final data = response.data;
      if (data is! List) {
        throw const FormatException('Expected array of attributes');
      }
      final result = <String, dynamic>{};
      for (final item in data) {
        if (item is Map<String, dynamic>) {
          final key = item['key'] as String?;
          if (key != null) {
            result[key] = item['value'];
          }
        }
      }
      return result;
    } on DioException catch (e) {
      throw ThingsBoardException.fromDioException(e, baseUrl: baseUrl);
    } on FormatException catch (e) {
      throw ThingsBoardException(
        ThingsBoardErrorKind.invalidResponse,
        e.message,
        cause: e,
      );
    }
  }

  Map<String, dynamic> _requireMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    throw const FormatException('Expected JSON object from ThingsBoard Edge');
  }
}
