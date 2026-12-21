import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/auth_models.dart';
import '../models/connection_status.dart';
import '../services/thingsboard_api_service.dart';
import '../services/thingsboard_exception.dart';
import '../services/token_storage.dart';
import 'settings_provider.dart';

final tokenStorageProvider = Provider<TokenStorage>((ref) {
  return const TokenStorage();
});

final thingsBoardApiProvider = Provider<ThingsBoardApiService>((ref) {
  final settings = ref.read(settingsProvider);
  final tokenStorage = ref.read(tokenStorageProvider);

  final service = ThingsBoardApiService(
    baseUrl: settings.normalizedBaseUrl,
    tokenStorage: tokenStorage,
    onSessionExpired: () {
      ref.read(authProvider.notifier).handleSessionExpired();
    },
  );

  ref.listen(settingsProvider, (prev, next) {
    if (prev?.normalizedBaseUrl != next.normalizedBaseUrl) {
      service.updateBaseUrl(next.normalizedBaseUrl);
    }
  });

  return service;
});

@immutable
class AuthState {
  final bool isInitializing;
  final bool isLoading;
  final bool isDemoMode;
  final TbUser? user;
  final AuthTokens? tokens;
  final EdgeConnectionStatus connectionStatus;
  final String? errorMessage;

  const AuthState({
    this.isInitializing = true,
    this.isLoading = false,
    this.isDemoMode = false,
    this.user,
    this.tokens,
    this.connectionStatus = EdgeConnectionStatus.disconnected,
    this.errorMessage,
  });

  bool get isAuthenticated => isDemoMode || (user != null && tokens != null);

  AuthState copyWith({
    bool? isInitializing,
    bool? isLoading,
    bool? isDemoMode,
    TbUser? user,
    AuthTokens? tokens,
    EdgeConnectionStatus? connectionStatus,
    String? errorMessage,
    bool clearUser = false,
    bool clearTokens = false,
    bool clearError = false,
  }) {
    return AuthState(
      isInitializing: isInitializing ?? this.isInitializing,
      isLoading: isLoading ?? this.isLoading,
      isDemoMode: isDemoMode ?? this.isDemoMode,
      user: clearUser ? null : (user ?? this.user),
      tokens: clearTokens ? null : (tokens ?? this.tokens),
      connectionStatus: connectionStatus ?? this.connectionStatus,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class AuthNotifier extends Notifier<AuthState> {
  @override
  AuthState build() {
    Future.microtask(_restoreSession);
    return const AuthState(isInitializing: true);
  }

  Future<void> _restoreSession() async {
    final tokenStorage = ref.read(tokenStorageProvider);
    final api = ref.read(thingsBoardApiProvider);

    try {
      final saved = await tokenStorage.readTokens();
      if (saved == null) {
        state = const AuthState(
          isInitializing: false,
          connectionStatus: EdgeConnectionStatus.disconnected,
        );
        return;
      }

      api.setTokens(saved);
      final user = await api.getCurrentUser();
      state = AuthState(
        isInitializing: false,
        user: user,
        tokens: saved,
        connectionStatus: EdgeConnectionStatus.connected,
      );
    } on ThingsBoardException catch (e) {
      if (e.kind == ThingsBoardErrorKind.unauthorized) {
        await tokenStorage.clearTokens();
        api.setTokens(null);
        state = AuthState(
          isInitializing: false,
          connectionStatus: EdgeConnectionStatus.authError,
          errorMessage: 'Session expired. Please sign in again.',
        );
      } else {
        // Keep tokens when Pi is temporarily unreachable so user can retry or update URL.
        state = AuthState(
          isInitializing: false,
          connectionStatus: e.kind == ThingsBoardErrorKind.unreachable
              ? EdgeConnectionStatus.unreachable
              : EdgeConnectionStatus.error,
          errorMessage: e.message,
        );
      }
    } catch (_) {
      state = const AuthState(
        isInitializing: false,
        connectionStatus: EdgeConnectionStatus.error,
        errorMessage: 'Unable to restore previous session.',
      );
    }
  }

  Future<void> signIn({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    state = state.copyWith(
      isLoading: true,
      connectionStatus: EdgeConnectionStatus.connecting,
      clearError: true,
    );

    try {
      await ref.read(settingsProvider.notifier).updateBaseUrl(baseUrl);
      final api = ref.read(thingsBoardApiProvider);
      api.updateBaseUrl(ref.read(settingsProvider).normalizedBaseUrl);

      final tokens = await api.login(username: username, password: password);
      final user = await api.getCurrentUser();

      state = AuthState(
        isInitializing: false,
        isLoading: false,
        user: user,
        tokens: tokens,
        connectionStatus: EdgeConnectionStatus.connected,
      );
    } on ThingsBoardException catch (e) {
      state = state.copyWith(
        isInitializing: false,
        isLoading: false,
        clearUser: true,
        clearTokens: true,
        connectionStatus: e.kind == ThingsBoardErrorKind.unreachable
            ? EdgeConnectionStatus.unreachable
            : (e.kind == ThingsBoardErrorKind.unauthorized
                ? EdgeConnectionStatus.authError
                : EdgeConnectionStatus.error),
        errorMessage: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        isInitializing: false,
        isLoading: false,
        clearUser: true,
        clearTokens: true,
        connectionStatus: EdgeConnectionStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> retrySessionRestore() async {
    state = state.copyWith(isInitializing: true, clearError: true);
    await _restoreSession();
  }

  /// Enters local UI preview mode without requiring a ThingsBoard Edge server.
  void enterDemoMode() {
    state = const AuthState(
      isInitializing: false,
      isLoading: false,
      isDemoMode: true,
      user: TbUser(
        id: 'demo-user',
        email: 'demo@thinqguard.local',
        firstName: 'Demo',
        lastName: 'Preview',
        authority: UserAuthority.customerUser,
      ),
      connectionStatus: EdgeConnectionStatus.connected,
    );
  }

  Future<void> signOut() async {
    final tokenStorage = ref.read(tokenStorageProvider);
    final api = ref.read(thingsBoardApiProvider);
    await tokenStorage.clearTokens();
    api.setTokens(null);
    state = const AuthState(
      isInitializing: false,
      connectionStatus: EdgeConnectionStatus.disconnected,
    );
  }

  void handleSessionExpired() {
    ref.read(thingsBoardApiProvider).setTokens(null);
    state = const AuthState(
      isInitializing: false,
      connectionStatus: EdgeConnectionStatus.authError,
      errorMessage: 'Session expired. Please sign in again.',
    );
  }
}

final authProvider =
    NotifierProvider<AuthNotifier, AuthState>(AuthNotifier.new);
