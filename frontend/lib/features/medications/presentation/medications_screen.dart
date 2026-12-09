import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/widgets/feedback_widgets.dart';
import '../data/medication.dart';
import '../data/medication_repository_exception.dart';
import '../providers.dart';

class MedicationsScreen extends ConsumerStatefulWidget {
  const MedicationsScreen({super.key});

  @override
  ConsumerState<MedicationsScreen> createState() => _MedicationsScreenState();
}

class _MedicationsScreenState extends ConsumerState<MedicationsScreen> {
  final _searchController = TextEditingController();
  String _statusFilter = 'all';
  String _search = '';

  static const _filters = [
    ('all', 'All'),
    ('active', 'Active'),
    ('paused', 'Paused'),
    ('completed', 'Completed'),
    ('discontinued', 'Discontinued'),
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final medications = ref.watch(medicationsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('My medicines'),
        actions: [
          IconButton(
            tooltip: 'Scan prescription',
            onPressed: () => context.push('/prescriptions/scan'),
            icon: const Icon(Icons.document_scanner_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add-medication'),
        onPressed: () => context.push('/medicines/new'),
        icon: const Icon(Icons.add),
        label: const Text('Add medicine'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _search = value),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Search medicines',
                    suffixIcon: _search.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _search = '');
                            },
                            icon: const Icon(Icons.close),
                          ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    for (final (value, label) in _filters)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: FilterChip(
                          key: Key('filter-$value'),
                          label: Text(label),
                          selected: _statusFilter == value,
                          onSelected: (_) =>
                              setState(() => _statusFilter = value),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: medications.when(
                  loading: () => const LoadingView(label: 'Loading medicines'),
                  error: (error, _) => ErrorView(
                    message: error is MedicationRepositoryException
                        ? error.message
                        : error is AppException
                        ? error.message
                        : 'Could not load medicines.',
                    onRetry: () => ref.invalidate(medicationsProvider),
                  ),
                  data: (items) => _buildList(items),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildList(List<Medication> items) {
    final normalizedSearch = _search.trim().toLowerCase();
    final filtered = items.where((medication) {
      final matchesStatus =
          _statusFilter == 'all' || medication.status == _statusFilter;
      final matchesSearch =
          normalizedSearch.isEmpty ||
          medication.name.toLowerCase().contains(normalizedSearch) ||
          (medication.genericName?.toLowerCase().contains(normalizedSearch) ??
              false);
      return matchesStatus && matchesSearch;
    }).toList();

    if (filtered.isEmpty) {
      final hasFilters = _statusFilter != 'all' || normalizedSearch.isNotEmpty;
      return EmptyState(
        icon: Icons.medication_outlined,
        title: hasFilters ? 'No matching medicines' : 'No medicines yet',
        message: hasFilters
            ? 'Try another search or status filter.'
            : 'Add a medicine manually or scan a prescription for review.',
        action: hasFilters
            ? null
            : OutlinedButton.icon(
                onPressed: () => context.push('/medicines/new'),
                icon: const Icon(Icons.add),
                label: const Text('Add medicine'),
              ),
      );
    }

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(medicationsProvider),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        itemCount: filtered.length,
        separatorBuilder: (context, index) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final medication = filtered[index];
          final details = <String>[
            if (medication.strength != null) medication.strength!,
            if (medication.dosage != null)
              '${medication.dosage} ${medication.dosageUnit ?? ''}'.trim(),
            if (medication.frequency != null) medication.frequency!,
            if (medication.route != null) medication.route!,
            if (medication.startDate != null)
              'Started ${_formatDate(medication.startDate!)}',
            if (medication.endDate != null)
              'Ends ${_formatDate(medication.endDate!)}',
          ];
          return Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: Key('medication-${medication.id}'),
              onTap: () => context.push('/medicines/${medication.id}'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 8,
              ),
              leading: CircleAvatar(
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                child: Icon(
                  Icons.medication_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              title: Text(
                medication.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(
                  [
                        if (medication.genericName != null)
                          medication.genericName!,
                        ...details,
                      ].isEmpty
                      ? 'Details not recorded'
                      : [
                          if (medication.genericName != null)
                            medication.genericName!,
                          ...details,
                        ].join(' · '),
                ),
              ),
              trailing: StatusPill(
                label: _statusLabel(medication.status),
                color: medication.status == 'active'
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          );
        },
      ),
    );
  }
}

String _statusLabel(String status) => switch (status) {
  'active' => 'Active',
  'paused' => 'Paused',
  'completed' => 'Completed',
  'discontinued' => 'Discontinued',
  _ => status,
};

String _formatDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
