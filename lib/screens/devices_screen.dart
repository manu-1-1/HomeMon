import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils/formatters.dart';
import '../providers/devices_provider.dart';
import 'device_details_screen.dart';

enum DeviceFilter { all, online, offline }

class DevicesScreen extends ConsumerStatefulWidget {
  const DevicesScreen({super.key});

  @override
  ConsumerState<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends ConsumerState<DevicesScreen> {
  final _searchController = TextEditingController();
  DeviceFilter _filter = DeviceFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(devicesProvider);
    final query = _searchController.text.trim().toLowerCase();

    final filtered = state.devices.where((item) {
      if (_filter == DeviceFilter.online && !item.isOnline) return false;
      if (_filter == DeviceFilter.offline && item.isOnline) return false;
      if (query.isNotEmpty) {
        final nameMatch = item.device.name.toLowerCase().contains(query);
        final typeMatch = item.device.displayType.toLowerCase().contains(query);
        return nameMatch || typeMatch;
      }
      return true;
    }).toList();

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('Devices'),
        actions: [
          IconButton(
            tooltip: 'Refresh devices',
            onPressed: state.isLoading
                ? null
                : () => ref.read(devicesProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search devices...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: query.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchController.clear();
                              setState(() {});
                            },
                            icon: const Icon(Icons.clear),
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    ChoiceChip(
                      label: Text('All (${state.totalCount})'),
                      selected: _filter == DeviceFilter.all,
                      onSelected: (_) =>
                          setState(() => _filter = DeviceFilter.all),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Online (${state.onlineCount})'),
                      selected: _filter == DeviceFilter.online,
                      onSelected: (_) =>
                          setState(() => _filter = DeviceFilter.online),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Offline (${state.offlineCount})'),
                      selected: _filter == DeviceFilter.offline,
                      onSelected: (_) =>
                          setState(() => _filter = DeviceFilter.offline),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => ref.read(devicesProvider.notifier).refresh(),
              child: state.isLoading && state.devices.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : filtered.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            SizedBox(height: 60),
                            Center(child: Text('No devices found')),
                          ],
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final item = filtered[index];
                            final pred = item.attackPrediction;
                            return Card(
                              child: ListTile(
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
                                leading: Icon(
                                  Icons.memory,
                                  color: item.isOnline
                                      ? Colors.green
                                      : Colors.grey,
                                ),
                                title: Text(
                                  item.device.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                subtitle: Text(
                                  '${item.device.displayType} • ${Formatters.formatRelativeTime(item.latestTelemetry.latestTimestamp ?? item.lastCommunicationMs)}\n'
                                  'Prediction: ${pred.hasData ? pred.label : 'N/A'}',
                                ),
                                isThreeLine: true,
                                trailing: Text(
                                  item.isOnline ? 'Online' : 'Offline',
                                  style: TextStyle(
                                    color: item.isOnline
                                        ? Colors.green
                                        : Colors.red,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}
