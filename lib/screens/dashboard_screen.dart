import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils/formatters.dart';
import '../models/connection_status.dart';
import '../providers/auth_provider.dart';
import '../providers/devices_provider.dart';
import '../providers/settings_provider.dart';
import 'device_details_screen.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devicesState = ref.watch(devicesProvider);
    final settings = ref.watch(settingsProvider);
    final auth = ref.watch(authProvider);

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Row(
          children: [
            Image.asset(
              'assets/images/logo.png',
              height: 28,
              width: 28,
            ),
            const SizedBox(width: 8),
            const Text('ThinQGuard'),
            if (auth.isDemoMode) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  border: Border.all(color: Colors.blue),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'DEMO',
                  style: TextStyle(fontSize: 11, color: Colors.blue),
                ),
              ),
            ],
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: devicesState.isLoading
                ? null
                : () => ref.read(devicesProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(devicesProvider.notifier).refresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(14),
          children: [
            _SimpleConnectionBox(
              status: devicesState.connectionStatus,
              wsStatus: devicesState.wsStatus,
              baseUrl: settings.normalizedBaseUrl,
              lastUpdated: devicesState.lastUpdated,
              isDemoMode: auth.isDemoMode,
            ),
            if (devicesState.errorMessage != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  border: Border.all(color: Colors.red),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error, color: Colors.red),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        devicesState.errorMessage!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                    TextButton(
                      onPressed: () =>
                          ref.read(devicesProvider.notifier).refresh(),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _CountCard(
                    title: 'Total',
                    count: devicesState.totalCount.toString(),
                    color: Colors.blue,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _CountCard(
                    title: 'Online',
                    count: devicesState.onlineCount.toString(),
                    color: Colors.green,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _CountCard(
                    title: 'Offline',
                    count: devicesState.offlineCount.toString(),
                    color: Colors.red,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _AttackOverviewCard(devicesState: devicesState),
            const SizedBox(height: 16),
            const Text(
              'Devices',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            if (devicesState.isLoading && devicesState.devices.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (devicesState.devices.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'No devices found in ThingsBoard Edge. Pull down to refresh.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else
              ...devicesState.devices.map(
                (item) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _DeviceCard(item: item),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SimpleConnectionBox extends StatelessWidget {
  final EdgeConnectionStatus status;
  final WsConnectionStatus wsStatus;
  final String baseUrl;
  final DateTime? lastUpdated;
  final bool isDemoMode;

  const _SimpleConnectionBox({
    required this.status,
    required this.wsStatus,
    required this.baseUrl,
    required this.lastUpdated,
    required this.isDemoMode,
  });

  @override
  Widget build(BuildContext context) {
    final isOk = status == EdgeConnectionStatus.connected;
    final color = isOk ? Colors.green : Colors.red;
    final label = isDemoMode
        ? 'Demo Mode Active'
        : (isOk ? 'Connected to ThingsBoard Edge' : 'Not Connected ($status)');

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(isOk ? Icons.check_circle : Icons.error_outline,
              color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontWeight: FontWeight.w600, color: color),
                ),
                Text(
                  isDemoMode ? 'Sample local data' : baseUrl,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Text(
            wsStatus == WsConnectionStatus.connected ? 'Live' : 'Polling',
            style: TextStyle(
              fontSize: 12,
              color: wsStatus == WsConnectionStatus.connected
                  ? Colors.green
                  : Colors.grey.shade700,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _CountCard extends StatelessWidget {
  final String title;
  final String count;
  final Color color;

  const _CountCard({
    required this.title,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        child: Column(
          children: [
            Text(
              count,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              title,
              style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttackOverviewCard extends StatelessWidget {
  final DevicesState devicesState;

  const _AttackOverviewCard({required this.devicesState});

  @override
  Widget build(BuildContext context) {
    final attacks = devicesState.attackDetectedCount;
    final available = devicesState.predictionsAvailableCount;

    final Color color;
    final IconData icon;
    final String title;
    final String subtitle;

    if (available == 0) {
      color = Colors.grey;
      icon = Icons.security;
      title = 'Attack Prediction: Waiting for data';
      subtitle =
          'No prediction keys received from ThingsBoard Rule Chain yet.';
    } else if (attacks > 0) {
      color = Colors.red;
      icon = Icons.warning;
      title = 'Attack Prediction: $attacks Threat(s) Detected';
      subtitle =
          'Reported from Render ML model via ThingsBoard Rule Chain.';
    } else {
      color = Colors.green;
      icon = Icons.verified_user;
      title = 'Attack Prediction: All Normal';
      subtitle =
          'Checked $available device(s) from ThingsBoard Rule Chain.';
    }

    return Card(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: attacks > 0 ? Colors.red.shade50 : Colors.white,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  final DeviceViewModel item;

  const _DeviceCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final highlights = item.latestTelemetry
        .topHighlights(maxCount: 2)
        .where((e) => !e.key.toLowerCase().contains('attack'))
        .toList();
    final pred = item.attackPrediction;

    return Card(
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DeviceDetailsScreen(
                deviceId: item.device.id,
                initialName: item.device.name,
              ),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      item.device.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    item.isOnline ? 'Online' : 'Offline',
                    style: TextStyle(
                      color: item.isOnline ? Colors.green : Colors.red,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Type: ${item.device.displayType}  |  Last seen: ${Formatters.formatRelativeTime(item.lastCommunicationMs)}',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
              ),
              const SizedBox(height: 8),
              if (highlights.isEmpty)
                Text(
                  'No telemetry yet',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                )
              else
                Wrap(
                  spacing: 12,
                  children: highlights
                      .map(
                        (e) => Text(
                          '${e.key}: ${e.value.formattedValue}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      )
                      .toList(),
                ),
              const Divider(height: 16),
              Row(
                children: [
                  Icon(
                    pred.isAttack ? Icons.warning : Icons.shield_outlined,
                    size: 16,
                    color: !pred.hasData
                        ? Colors.grey
                        : (pred.isAttack ? Colors.red : Colors.green),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      pred.hasData
                          ? 'Attack Prediction: ${pred.label}${pred.confidenceText != null ? ' (${pred.confidenceText})' : ''}'
                          : 'Attack Prediction: Not available',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: !pred.hasData
                            ? Colors.grey.shade600
                            : (pred.isAttack ? Colors.red : Colors.green),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
