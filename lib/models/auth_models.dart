import 'package:flutter/foundation.dart';

/// JWT access and refresh tokens returned by ThingsBoard `/api/auth/login` and `/api/auth/token`.
@immutable
class AuthTokens {
  final String token;
  final String refreshToken;

  const AuthTokens({
    required this.token,
    required this.refreshToken,
  });

  factory AuthTokens.fromJson(Map<String, dynamic> json) {
    final token = json['token'] as String?;
    final refreshToken = json['refreshToken'] as String?;
    if (token == null || token.isEmpty || refreshToken == null || refreshToken.isEmpty) {
      throw const FormatException('Invalid auth token payload from ThingsBoard');
    }
    return AuthTokens(token: token, refreshToken: refreshToken);
  }
}

enum UserAuthority {
  sysAdmin,
  tenantAdmin,
  customerUser,
  unknown;

  static UserAuthority fromString(String? raw) {
    switch (raw) {
      case 'SYS_ADMIN':
        return UserAuthority.sysAdmin;
      case 'TENANT_ADMIN':
        return UserAuthority.tenantAdmin;
      case 'CUSTOMER_USER':
        return UserAuthority.customerUser;
      default:
        return UserAuthority.unknown;
    }
  }
}

/// Authenticated user returned by ThingsBoard `GET /api/auth/user`.
@immutable
class TbUser {
  final String id;
  final String email;
  final String? firstName;
  final String? lastName;
  final UserAuthority authority;
  final String? customerId;
  final String? tenantId;

  const TbUser({
    required this.id,
    required this.email,
    required this.authority,
    this.firstName,
    this.lastName,
    this.customerId,
    this.tenantId,
  });

  String get displayName {
    final parts = [firstName, lastName]
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    return parts.isNotEmpty ? parts.join(' ') : email;
  }

  factory TbUser.fromJson(Map<String, dynamic> json) {
    final idObj = json['id'];
    final id = idObj is Map ? (idObj['id'] as String? ?? '') : (idObj?.toString() ?? '');
    final email = json['email'] as String?;
    if (id.isEmpty || email == null) {
      throw const FormatException('Invalid user payload from ThingsBoard');
    }

    String? extractEntityId(dynamic raw) {
      if (raw is Map<String, dynamic>) {
        final v = raw['id'] as String?;
        // ThingsBoard uses all-zero UUID for unassigned customerId on tenant admins.
        if (v == null || v.isEmpty || v == '13814000-1dd2-11b2-8080-808080808080') {
          return null;
        }
        return v;
      }
      return null;
    }

    return TbUser(
      id: id,
      email: email,
      firstName: json['firstName'] as String?,
      lastName: json['lastName'] as String?,
      authority: UserAuthority.fromString(json['authority'] as String?),
      customerId: extractEntityId(json['customerId']),
      tenantId: extractEntityId(json['tenantId']),
    );
  }
}
