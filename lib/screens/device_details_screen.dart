import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils/attack_prediction_helper.dart';
import '../core/utils/formatters.dart';
import '../models/connection_status.dart';
import '../models/telemetry_model.dart';
import '../providers/device_details_provider.dart';

class DeviceDetailsScreen extends ConsumerWidget {
  final String deviceId;
  final String initialName;

  const DeviceDetailsScreen({
    super.key,
    required this.deviceId,
    required this.initialName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(deviceDetailsProvider(deviceId));
    final notifier = ref.read(deviceDetailsProvider(deviceId).notifier);
    final device = state.device;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text(device?.name ?? initialName),
        actions: [
          IconButton(
            tooltip: 'Refresh device',
            onPressed: state.isLoading ? null : notifier.refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: notifier.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(14),
          children: [
            if (state.errorMessage != null) ...[
              Container(
                padding: const EdgeInsets.all(10),
                color: Colors.red.shade50,
                child: Text(
                  state.errorMessage!,
                  style: const TextStyle(color: Colors.red),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Card(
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
                            device?.name ?? initialName,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Text(
                          state.isOnline ? 'Online' : 'Offline',
                          style: TextStyle(
                            color: state.isOnline ? Colors.green : Colors.red,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('Type: ${device?.displayType ?? 'Device'}'),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'ID: $deviceId',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.grey,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy Device ID',
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: deviceId));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Device ID copied')),
                            );
                          },
                          icon: const Icon(Icons.copy, size: 18),
                        ),
                      ],
                    ),
                    Text(
                      'Last Communication: ${Formatters.formatTimestamp(state.lastCommunicationMs)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Live Stream: ${state.wsStatus == WsConnectionStatus.connected ? 'Connected' : state.wsStatus.name}',
                      style: TextStyle(
                        fontSize: 12,
                        color: state.wsStatus == WsConnectionStatus.connected
                            ? Colors.green
                            : Colors.grey,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _AttackPredictionCard(prediction: state.attackPrediction),
            const SizedBox(height: 16),
            const Text(
              'Latest Telemetry',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            _TelemetryList(latestTelemetry: state.latestTelemetry),
            const SizedBox(height: 16),
            const Text(
              'Telemetry History Chart',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            _ChartCard(
              state: state,
              onSelectKey: notifier.selectKey,
              onSelectWindow: notifier.selectTimeWindow,
            ),
          ],
        ),
      ),
    );
  }
}

class _AttackPredictionCard extends StatelessWidget {
  final AttackPredictionInfo prediction;

  const _AttackPredictionCard({required this.prediction});

  @override
  Widget build(BuildContext context) {
    final color = !prediction.hasData
        ? Colors.grey
        : (prediction.isAttack ? Colors.red : Colors.green);

    return Card(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: prediction.isAttack ? Colors.red.shade50 : Colors.white,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(
              prediction.isAttack ? Icons.warning : Icons.shield,
              color: color,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Attack Prediction (Rule Chain)',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    prediction.hasData
                        ? '${prediction.label}${prediction.confidenceText != null ? ' • Confidence: ${prediction.confidenceText}' : ''}'
                        : 'Waiting for prediction key from ThingsBoard',
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (prediction.timestampMs != null)
                    Text(
                      'Updated: ${Formatters.formatShortTime(prediction.timestampMs)}',
                      style:
                          TextStyle(fontSize: 12, color: Colors.grey.shade700),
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

class _TelemetryList extends StatelessWidget {
  final DeviceLatestTelemetry latestTelemetry;

  const _TelemetryList({required this.latestTelemetry});

  @override
  Widget build(BuildContext context) {
    final entries = latestTelemetry.sortedEntries;
    if (entries.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('No telemetry received yet.'),
        ),
      );
    }

    return Card(
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            ListTile(
              dense: true,
              title: Text(entries[i].key),
              subtitle: Text(Formatters.formatShortTime(entries[i].value.ts)),
              trailing: Text(
                entries[i].value.formattedValue,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  final DeviceDetailsState state;
  final ValueChanged<String> onSelectKey;
  final ValueChanged<TelemetryTimeWindow> onSelectWindow;

  const _ChartCard({
    required this.state,
    required this.onSelectKey,
    required this.onSelectWindow,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: TelemetryTimeWindow.values.map((window) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(window.label),
                      selected: state.timeWindow == window,
                      onSelected: (_) => onSelectWindow(window),
                    ),
                  );
                }).toList(),
              ),
            ),
            if (state.numericKeys.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: state.numericKeys.map((key) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: Text(key),
                        selected: state.selectedKey == key,
                        onSelected: (_) => onSelectKey(key),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (state.numericKeys.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: Text('No numeric keys to plot.')),
              )
            else if (state.isChartLoading)
              const SizedBox(
                height: 200,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (state.chartErrorMessage != null)
              Text(
                state.chartErrorMessage!,
                style: const TextStyle(color: Colors.red),
              )
            else if (state.historyPoints.isEmpty)
              const SizedBox(
                height: 160,
                child: Center(child: Text('No data points in this range.')),
              )
            else
              SizedBox(
                height: 220,
                child: _SimpleLineChart(points: state.historyPoints),
              ),
          ],
        ),
      ),
    );
  }
}

class _SimpleLineChart extends StatelessWidget {
  final List<TelemetryPoint> points;

  const _SimpleLineChart({required this.points});

  @override
  Widget build(BuildContext context) {
    final spots = <FlSpot>[];
    var minY = double.infinity;
    var maxY = double.negativeInfinity;

    for (final p in points) {
      final y = p.numericValue;
      if (y == null) continue;
      spots.add(FlSpot(p.ts.toDouble(), y));
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }

    if (spots.isEmpty) {
      return const Center(child: Text('No numeric values.'));
    }

    final spanY = (maxY - minY).abs();
    final paddingY = spanY < 0.001 ? 1.0 : spanY * 0.15;
    final minX = spots.first.x;
    final maxX = spots.last.x == minX ? minX + 1000 : spots.last.x;

    return LineChart(
      LineChartData(
        minX: minX,
        maxX: maxX,
        minY: minY - paddingY,
        maxY: maxY + paddingY,
        gridData: const FlGridData(show: true),
        borderData: FlBorderData(show: true),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 44,
              getTitlesWidget: (value, meta) => Text(
                value.toStringAsFixed(spanY < 10 ? 1 : 0),
                style: const TextStyle(fontSize: 10),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: (maxX - minX) / 3,
              getTitlesWidget: (value, meta) => Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  Formatters.formatShortTime(value.toInt()),
                  style: const TextStyle(fontSize: 10),
                ),
              ),
            ),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: false,
            color: Colors.blue,
            barWidth: 2,
            dotData: FlDotData(show: spots.length <= 20),
          ),
        ],
      ),
    );
  }
}
