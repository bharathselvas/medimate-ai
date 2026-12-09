import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/feedback_widgets.dart';
import '../data/prescription_errors.dart';
import '../providers.dart';

class PrescriptionHistoryScreen extends ConsumerStatefulWidget {
  const PrescriptionHistoryScreen({super.key});

  @override
  ConsumerState<PrescriptionHistoryScreen> createState() =>
      _PrescriptionHistoryScreenState();
}

class _PrescriptionHistoryScreenState
    extends ConsumerState<PrescriptionHistoryScreen> {
  final _searchController = TextEditingController();
  bool _showArchived = true;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(prescriptionHistoryProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Prescription history'),
        actions: [
          IconButton(
            tooltip: 'Refresh history',
            onPressed: () => ref.invalidate(prescriptionHistoryProvider),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: history.when(
        loading: () => const LoadingView(label: 'Loading prescription history'),
        error: (error, _) => ErrorView(
          message: prescriptionErrorMessage(error),
          onRetry: () => ref.invalidate(prescriptionHistoryProvider),
        ),
        data: (allRecords) {
          final query = _searchController.text.trim().toLowerCase();
          final records = allRecords
              .where((record) => _showArchived || record.archivedAt == null)
              .where(
                (record) =>
                    query.isEmpty ||
                    record.originalFilename.toLowerCase().contains(query),
              )
              .toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: TextField(
                  key: const Key('prescription-history-search'),
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Search prescriptions',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              SwitchListTile(
                title: const Text('Show archived prescriptions'),
                value: _showArchived,
                onChanged: (value) => setState(() => _showArchived = value),
              ),
              Expanded(
                child: records.isEmpty
                    ? const EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: 'No prescriptions yet',
                        message: 'Saved prescriptions will appear here for local review.',
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: records.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final record = records[index];
                          return Card(
                            child: ListTile(
                              key: Key('prescription-history-${record.id}'),
                              leading: const CircleAvatar(
                                child: Icon(Icons.description_outlined),
                              ),
                              title: Text(record.originalFilename),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  '${_dateTime(record.uploadedAt)}\n'
                                  '${_ocrStatusLabel(record.extractionStatus)} · '
                                  '${_label(record.status)} · '
                                  '${record.archivedAt == null ? 'Active' : 'Archived'} · '
                                  '${record.itemCount} '
                                  '${record.itemCount == 1 ? 'medicine' : 'medicines'}',
                                ),
                              ),
                              isThreeLine: true,
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => context.push(
                                '/prescriptions/${record.id}/review',
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

String _dateTime(DateTime value) {
  final local = value.toLocal();
  final date =
      '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
  final time =
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
  return '$date at $time';
}

String _label(String value) => value
    .split('_')
    .map(
      (word) =>
          word.isEmpty ? word : '${word[0].toUpperCase()}${word.substring(1)}',
    )
    .join(' ');

String _ocrStatusLabel(String status) => switch (status) {
  'completed' => 'AI-extracted · unverified',
  'pending' => 'OCR processing',
  'failed' => 'OCR failed',
  _ => 'OCR not run',
};
