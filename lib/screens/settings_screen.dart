import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/config/app_settings.dart';
import '../providers/auth_provider.dart';
import '../providers/devices_provider.dart';
import '../providers/settings_provider.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _urlController;
  late TextEditingController _timeoutController;
  late TextEditingController _attackKeyController;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _urlController = TextEditingController(text: settings.baseUrl);
    _timeoutController = TextEditingController(
      text: settings.heartbeatTimeoutSeconds.toString(),
    );
    _attackKeyController =
        TextEditingController(text: settings.attackPredictionKey);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _timeoutController.dispose();
    _attackKeyController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final notifier = ref.read(settingsProvider.notifier);
    await notifier.updateBaseUrl(_urlController.text);
    final timeout = int.tryParse(_timeoutController.text.trim()) ??
        AppSettings.defaultHeartbeatTimeoutSeconds;
    await notifier.updateHeartbeatTimeout(timeout);
    await notifier.updateAttackPredictionKey(_attackKeyController.text);
    await ref.read(devicesProvider.notifier).refresh();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final auth = ref.watch(authProvider);

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (auth.user != null) ...[
            Card(
              child: ListTile(
                leading: const Icon(Icons.person),
                title: Text(auth.user!.displayName),
                subtitle: Text(
                  auth.isDemoMode
                      ? 'Demo Preview Mode'
                      : auth.user!.email,
                ),
                trailing: TextButton(
                  onPressed: () => ref.read(authProvider.notifier).signOut(),
                  child: Text(auth.isDemoMode ? 'Exit Demo' : 'Sign Out'),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'ThingsBoard Edge Settings',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _urlController,
                      decoration: const InputDecoration(
                        labelText: 'Edge Base URL',
                        hintText: 'http://192.168.1.100:8080',
                      ),
                      keyboardType: TextInputType.url,
                      validator: AppSettings.validateUrl,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _timeoutController,
                      decoration: const InputDecoration(
                        labelText: 'Offline Timeout (seconds)',
                        hintText: '15',
                      ),
                      keyboardType: TextInputType.number,
                      validator: (v) {
                        final n = int.tryParse(v?.trim() ?? '');
                        if (n == null || n < 5 || n > 3600) {
                          return 'Enter 5 - 3600 seconds';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _attackKeyController,
                      decoration: const InputDecoration(
                        labelText: 'Attack Prediction Key (optional)',
                        hintText: 'Auto-detect (e.g. attack_prediction)',
                        helperText:
                            'Leave blank to auto-detect from Rule Chain telemetry/attributes',
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Always enforce offline timeout'),
                      value: settings.enforceHeartbeatTimeout,
                      onChanged: (val) => ref
                          .read(settingsProvider.notifier)
                          .setEnforceHeartbeatTimeout(val),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: _save,
                      child: const Text('Save Settings'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
