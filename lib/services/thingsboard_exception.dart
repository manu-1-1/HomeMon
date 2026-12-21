import 'package:dio/dio.dart';

enum ThingsBoardErrorKind {
  unreachable,
  unauthorized,
  forbidden,
  notFound,
  invalidResponse,
  serverError,
  cancelled,
}

class ThingsBoardException implements Exception {
  final ThingsBoardErrorKind kind;
  final String message;
  final int? statusCode;
  final Object? cause;

  const ThingsBoardException(
    this.kind,
    this.message, {
    this.statusCode,
    this.cause,
  });

  factory ThingsBoardException.fromDioException(DioException e, {String? baseUrl}) {
    if (e.type == DioExceptionType.cancel) {
      return ThingsBoardException(
        ThingsBoardErrorKind.cancelled,
        'Request cancelled',
        cause: e,
      );
    }

    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError) {
      final hostHint = baseUrl != null ? ' ($baseUrl)' : '';
      return ThingsBoardException(
        ThingsBoardErrorKind.unreachable,
        'Cannot reach Raspberry Pi / ThingsBoard Edge$hostHint. Check local Wi-Fi and server URL.',
        cause: e,
      );
    }

    final status = e.response?.statusCode;
    final data = e.response?.data;
    String? serverMsg;
    if (data is Map<String, dynamic>) {
      serverMsg = data['message'] as String?;
    }

    if (status == 401) {
      return ThingsBoardException(
        ThingsBoardErrorKind.unauthorized,
        serverMsg ?? 'Authentication failed or session expired.',
        statusCode: status,
        cause: e,
      );
    }
    if (status == 403) {
      return ThingsBoardException(
        ThingsBoardErrorKind.forbidden,
        serverMsg ?? 'Access denied by ThingsBoard Edge.',
        statusCode: status,
        cause: e,
      );
    }
    if (status == 404) {
      return ThingsBoardException(
        ThingsBoardErrorKind.notFound,
        serverMsg ?? 'Requested endpoint or resource was not found on ThingsBoard Edge.',
        statusCode: status,
        cause: e,
      );
    }
    if (status != null && status >= 500) {
      return ThingsBoardException(
        ThingsBoardErrorKind.serverError,
        serverMsg ?? 'ThingsBoard Edge returned a server error (HTTP $status).',
        statusCode: status,
        cause: e,
      );
    }

    return ThingsBoardException(
      ThingsBoardErrorKind.invalidResponse,
      serverMsg ?? e.message ?? 'Unexpected error communicating with ThingsBoard Edge.',
      statusCode: status,
      cause: e,
    );
  }

  @override
  String toString() => message;
}
