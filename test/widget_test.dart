import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:homemon/main.dart';
import 'package:homemon/models/auth_models.dart';
import 'package:homemon/providers/auth_provider.dart';
import 'package:homemon/providers/settings_provider.dart';
import 'package:homemon/services/token_storage.dart';

class _MemoryTokenStorage extends TokenStorage {
  AuthTokens? _tokens;

  @override
  Future<AuthTokens?> readTokens() async => _tokens;

  @override
  Future<void> saveTokens(AuthTokens tokens) async {
    _tokens = tokens;
  }

  @override
  Future<void> clearTokens() async {
    _tokens = null;
  }
}

void main() {
  testWidgets('HomeMonApp shows LoginScreen when unauthenticated',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          tokenStorageProvider.overrideWithValue(_MemoryTokenStorage()),
        ],
        child: const HomeMonApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ThinQGuard'), findsOneWidget);
    expect(find.text('Connect & Sign In'), findsOneWidget);
    expect(find.text('Preview UI (Demo Mode)'), findsOneWidget);

    await tester.tap(find.text('Preview UI (Demo Mode)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('DEMO'), findsOneWidget);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Devices'), findsWidgets);
    expect(
      find.text('Attack Prediction: 1 Threat(s) Detected'),
      findsOneWidget,
    );

    // Tap Settings and exit Demo Mode cleanly so periodic demo timers cancel.
    await tester.tap(find.text('Settings'));
    await tester.pump();
    await tester.tap(find.text('Exit Demo'));
    await tester.pump();
  });
}
